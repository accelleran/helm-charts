{{- /*
The scripts of the udsf-redis StatefulSet (layout statefulset), the content of
the immutable ConfigMap udsf-redis-agent-r<templateRevision> (LLD-REDIS-HA
§9.7 item 3). A change here needs a udsf.redis.templateRevision bump: the
agent unittest pins the sha256 of this text.

One script set per templateRevision (the ConfigMap of a revision is
immutable, so a revision's text never changes):
  1  W-4a, the ha-agent off-mode only (LLD §9.7 (2a) rule 2): ordinal 0 is
     the primary, every other ordinal a replica of udsf-redis-0. It HOLDs
     (no answer, alarm in the log) whenever a Sentinel monitors udsf.
  2  stage 0 of the on-mode (_redis-agent-stage0.tpl): the same off-mode,
     plus the Sentinel rules for udsf.redis.failover true.

Request and answer (§9 Probes, review N28): each waiting container removes
its answer, writes /ha-run/<c>.request with a new nonce and starts only on an
answer that carries that nonce. The agent answers with a temp file and a
rename, after it re-read the request.
*/ -}}
{{- define "firecell-5gc.udsfRedisAgentFiles" -}}
{{- if eq (int .Values.udsf.redis.templateRevision) 1 -}}
{{ include "firecell-5gc.udsfRedisAgentFilesR1" . }}
{{- else -}}
{{ include "firecell-5gc.udsfRedisAgentFilesStage0" . }}
{{- end -}}
{{- end }}

{{- /* Revision 1 (W-4a, off-mode only). Frozen: the ConfigMap
       udsf-redis-agent-r1 is immutable on live sites, so this text never
       changes; a new script is a new revision. */ -}}
{{- define "firecell-5gc.udsfRedisAgentFilesR1" -}}
common.sh: |
  # Shared helpers (sourced).
  ORD="${POD_NAME##*-}"
  SVC_DOMAIN="${POD_NAMESPACE}.svc.${CLUSTER_DOMAIN}"
  peer() { echo "udsf-redis-$1.${SVC_DOMAIN}"; }
  # Logs go to stderr: stdout of ask and decide_* is the answer.
  log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [$1] $2" >&2; }
  # ask <container>: request an answer from the ha-agent, print it once it
  # carries our nonce (blocks; the liveness gate passes meanwhile).
  ask() {
    c="$1"
    rm -f "/ha-run/$c.answer"
    nonce="$(cat /proc/sys/kernel/random/uuid)"
    echo "$nonce" > "/ha-run/$c.request.tmp" && mv "/ha-run/$c.request.tmp" "/ha-run/$c.request"
    log "$c" "asked the ha-agent (nonce $nonce)"
    while :; do
      if [ -f "/ha-run/$c.answer" ]; then
        set -- $(cat "/ha-run/$c.answer")
        if [ "$1" = "$nonce" ]; then shift; echo "$*"; return 0; fi
      fi
      sleep 0.5
    done
  }
redis-start.sh: |
  #!/bin/sh
  # Main container: wait for the agent's answer, then start valkey-server
  # from the PVC copy of redis.conf (seeded from the ConfigMap at first boot).
  set -eu
  . /ha/common.sh
  a="$(ask redis)"
  [ -f /data/redis.conf ] || cp /seed/redis.conf /data/redis.conf
  # The role comes from the answer, never from an older rewrite.
  sed -i '/^replicaof /d;/^slaveof /d' /data/redis.conf
  case "$a" in
    master) log redis "starting as primary (ordinal $ORD)"; exec valkey-server /data/redis.conf ;;
    replicaof\ *) set -- $a; log redis "starting as replica of $2"; exec valkey-server /data/redis.conf --replicaof "$2" 6379 ;;
    *) log redis "unknown answer '$a'"; exit 1 ;;
  esac
sentinel-start.sh: |
  #!/bin/sh
  # Native sidecar: wait for the agent's answer, then start the Sentinel from
  # the PVC copy of sentinel.conf (seeded without a monitor line).
  set -eu
  . /ha/common.sh
  a="$(ask sentinel)"
  [ -f /data/sentinel.conf ] || cp /seed/sentinel.conf /data/sentinel.conf
  log sentinel "starting ($a)"
  exec valkey-server /data/sentinel.conf --sentinel
ha-agent.sh: |
  #!/bin/sh
  # Native sidecar: answers the redis and sentinel requests (W-4a: off-mode).
  set -u
  . /ha/common.sh
  # sentinel_state <ordinal>: monitors | nosuch | none (no answer).
  sentinel_state() {
    r="$(timeout 2 valkey-cli -h "$(peer "$1")" -p 26379 SENTINEL MASTER udsf 2>&1)" || { echo none; return; }
    case "$r" in
      *"No such master"*) echo nosuch ;;
      *name*udsf*) echo monitors ;;
      *) echo none ;;
    esac
  }
  # decide_redis: prints the answer, or nothing (HOLD).
  decide_redis() {
    n="$(cat /knobs/instances 2>/dev/null || echo 1)"
    nosuch=0; i=0
    while [ "$i" -lt "$n" ]; do
      s="$(sentinel_state "$i")"
      if [ "$s" = monitors ]; then
        log ha-agent "ALARM HOLD: the Sentinel of ordinal $i monitors udsf; the on-mode is not in this chart yet (W-4b, LLD-REDIS-HA §9.2)"
        return 0
      fi
      [ "$s" = nosuch ] && nosuch=$((nosuch + 1))
      i=$((i + 1))
    done
    if [ $((nosuch * 2)) -gt "$n" ]; then
      if [ "$ORD" = 0 ]; then echo master; else echo "replicaof $(peer 0)"; fi
    else
      log ha-agent "HOLD: $nosuch of $n Sentinels answer no-such-master, a majority is needed (LLD-REDIS-HA §9.7 (2a)); retrying"
    fi
  }
  decide_sentinel() {
    if grep -q '^sentinel monitor ' /data/sentinel.conf 2>/dev/null; then
      log ha-agent "ALARM HOLD: /data/sentinel.conf has a monitor line; the on-mode is not in this chart yet (W-4b)"
      return 0
    fi
    echo start
  }
  answer() {
    c="$1"; a="$2"; req="$(cat "/ha-run/$c.request" 2>/dev/null || true)"
    [ -n "$req" ] || return 0
    echo "$req $a" > "/ha-run/$c.answer.tmp"
    # Drop the answer if the container asked again meanwhile.
    [ "$(cat "/ha-run/$c.request" 2>/dev/null || true)" = "$req" ] || { rm -f "/ha-run/$c.answer.tmp"; return 0; }
    mv "/ha-run/$c.answer.tmp" "/ha-run/$c.answer"
    log ha-agent "answered $c: $a"
  }
  pending() {
    c="$1"; [ -f "/ha-run/$c.request" ] || return 1
    req="$(cat "/ha-run/$c.request")"
    [ -f "/ha-run/$c.answer" ] && [ "$(cut -d' ' -f1 "/ha-run/$c.answer")" = "$req" ] && return 1
    return 0
  }
  log ha-agent "started (ordinal $ORD, off-mode only)"
  while :; do
    if pending sentinel; then a="$(decide_sentinel)"; [ -n "$a" ] && answer sentinel "$a"; fi
    if pending redis; then a="$(decide_redis)"; [ -n "$a" ] && answer redis "$a"; fi
    sleep 2
  done
ha-gate.sh: |
  #!/bin/sh
  # ha-gate <container> -- <check>: liveness gate (LLD §9 Probes, N23/N28).
  # Passes while the container has no answer for its current request.
  c="$1"; shift; [ "$1" = "--" ] && shift
  req="$(cat "/ha-run/$c.request" 2>/dev/null || true)"
  ans="$(cut -d' ' -f1 "/ha-run/$c.answer" 2>/dev/null || true)"
  [ -n "$req" ] && [ "$ans" = "$req" ] || exit 0
  exec "$@"
redis-ready.sh: |
  #!/bin/sh
  # Readiness: primary = PONG; replica = in sync (LLD §9 Probes).
  info="$(valkey-cli -p 6379 info replication 2>/dev/null)" || exit 1
  case "$info" in
    *role:master*) [ "$(valkey-cli -p 6379 ping 2>/dev/null)" = PONG ] ;;
    *role:slave*) echo "$info" | grep -q '^master_link_status:up' && echo "$info" | grep -q '^master_sync_in_progress:0' ;;
    *) exit 1 ;;
  esac
{{- end }}

{{- /* Seed redis.conf / sentinel.conf (first boot of a PVC only; later
       changes go through the converge hook). Param: root.
       FIXME(LIM-275): udsf.redis.replicaPriority is not in the seed (one
       seed for every copy): a copy whose PVC is re-created, or one added
       by an instances raise, starts at the Valkey default 100 until a
       release changes replicaPriority again, so
       the preferred primary can quietly lose its lower value. */ -}}
{{- define "firecell-5gc.udsfRedisSeedFiles" -}}
{{- $r := .Values.udsf.redis -}}
redis.conf: |
  # Seed of /data/redis.conf (udsf-redis, layout statefulset). Read only at
  # the first boot of a PVC; later W-4 changes: CONFIG SET + CONFIG REWRITE
  # (udsf-redis-converge hook).
  port 6379
  protected-mode no
  dir /data
  save ""
  appendonly yes
  appendfsync {{ $r.appendfsync | default "always" }}
  min-replicas-max-lag 2
  min-replicas-to-write {{ ternary 0 1 (eq ($r.durability | default "a") "a") }}
  replica-read-only yes
  {{- with (include "firecell-5gc.udsfRedisW4" . | fromYaml).replDisklessSyncDelay }}
  # LIM-153: udsf.redis.replDisklessSyncDelay (Valkey default 5 s otherwise)
  repl-diskless-sync-delay {{ . }}
  {{- end }}
  {{- with (include "firecell-5gc.udsfRedisW4" . | fromYaml).latencyMonitorThresholdMs }}
  # LIM-265: udsf.redis.latencyMonitorThresholdMs (Valkey default 0, off, otherwise)
  latency-monitor-threshold {{ . }}
  {{- end }}
sentinel.conf: |
  # Seed of /data/sentinel.conf: no monitor line (failover off). The
  # Sentinel rewrites this file itself.
  port 26379
  dir /data
{{- end }}
