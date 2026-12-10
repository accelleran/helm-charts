{{- /*
Agent scripts, templateRevision 2: stage 0 of the ha-agent on-mode
(LLD-REDIS-HA §9.2, §9.7 (2a); AD-524 subset taken for 16 Dec, AD-549 U-2).
The content of the immutable ConfigMap udsf-redis-agent-r2; a change here
needs a new revision (the unittest pins the sha256 of this text).

Mode, at every decision (a container's new request, §9.7 (2a)):
- No Sentinel monitors udsf (W-4 steps U1-U4, D2 done): the off-mode of
  revision 1, unchanged. A majority of the rendered Sentinels answer "no
  such master": ordinal 0 is the primary, every other ordinal a replica of
  udsf-redis-0 (this is also rule 4, the fresh install); otherwise HOLD.
- A Sentinel monitors udsf (after U5, failover true): the stage-0 rules.
  Rule 1:  the address most Sentinels name is another copy and ROLE there
           answers master: start as its replica. Before this pod's
           Sentinel starts, its monitor line is set to that address.
  Rule 1a: the named copy answers ROLE slave of this pod: HOLD. LLD rule 1a
           (join it; its coordinated FAILOVER handshake aborts and it is
           primary again) needs the §8.5 FAILOVER moves, which stage 0 does
           not run, so a join would leave two replicas and no primary.
           Sentinel counts a master that reports a replica role as down and
           fails over; the next retry takes rule 1.
  HOLD:    the Sentinels name this pod. Stage 0 never restarts a primary
           from its own AOF: Redis stays down, Sentinel fails over after
           down-after-milliseconds and the next retry takes rule 1.
  Rule 8:  no Sentinel answers and sentinel.conf monitors udsf (a full
           stop): HOLD, alarm, retry every 2 s, until the operator sets
           udsf.redis.coldStart.force to the ordinal of the newest copy
           (§8.11). The forced copy starts as primary only while no other
           copy answers ROLE master; the others join it.
  Every other state (the Sentinels disagree, the named copy does not
  answer ROLE or is a replica of a third copy, the Service address does
  not resolve) is a HOLD with a retry every 2 s.
- Announce addresses (RH-13): replica-announce-ip and sentinel announce-ip
  are the ClusterIP of the pod's own Service udsf-redis-<n>, set at every
  start in both modes, so the primary lists a replica, and the Sentinels
  reach each other, at an address that survives a pod restart.

FIXME(limitation): not in stage 0 (stage 1 after 16 Dec):
- rules 2 and 2a (restart before failover from the own AOF): each restart
  of the primary's container is a failover (write gap about 1.5-6.6 s). With
  one node already down, the promoted last copy has no replica and answers
  NOREPLICAS until the restarted copy has full-synced;
- rules 3 and 5-7 (automatic cold start: facts and the freshness stamp on
  port 6390, the last master L, the winner W, agreement): a full stop needs
  udsf.redis.coldStart.force;
- §8.5 planned moves (preStop moves, failback off a copy, the coordinated
  FAILOVER): a roll with failover true restarts the primary like a crash;
- §9.7 (2a) re-add: the agent adds the monitor line only before its own
  Sentinel starts, when every peer Sentinel monitors udsf (no 60 s gate
  against a running D2; the D2 hook checks the end state and fails).
*/ -}}
{{- define "firecell-5gc.udsfRedisAgentFilesStage0" -}}
{{- $s := include "firecell-5gc.udsfRedisSentinelSettings" . | fromYaml -}}
common.sh: |
  # Shared helpers (sourced). Agent revision 2 (stage 0).
  ORD="${POD_NAME##*-}"
  SVC_DOMAIN="${POD_NAMESPACE}.svc.${CLUSTER_DOMAIN}"
  peer() { echo "udsf-redis-$1.${SVC_DOMAIN}"; }
  # Logs go to stderr: stdout of ask and decide_* is the answer.
  log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [$1] $2" >&2; }
  # svc_ip <ordinal>: ClusterIP of the Service udsf-redis-<n> (RH-13), empty
  # when the name does not resolve.
  svc_ip() {
    h="$(peer "$1")"
    ip="$(getent hosts "$h" 2>/dev/null | awk 'NR == 1 { print $1 }')"
    [ -n "$ip" ] || ip="$(nslookup "$h" 2>/dev/null | awk '/^Name:/ { n = 1 } n && /^Address/ { for (i = 2; i <= NF; i++) if ($i ~ /^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$/) { print $i; exit } }')"
    echo "$ip"
  }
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
  # Answers: "master <announce-ip>" or "replicaof <host> <announce-ip>".
  set -eu
  . /ha/common.sh
  a="$(ask redis)"
  [ -f /data/redis.conf ] || cp /seed/redis.conf /data/redis.conf
  # The role comes from the answer, never from an older rewrite.
  sed -i '/^replicaof /d;/^slaveof /d' /data/redis.conf
  set -- $a
  case "${1:-}" in
    master) log redis "starting as primary (ordinal $ORD, announce $2)"; exec valkey-server /data/redis.conf --replica-announce-ip "$2" ;;
    replicaof) log redis "starting as replica of $2 (announce $3)"; exec valkey-server /data/redis.conf --replicaof "$2" 6379 --replica-announce-ip "$3" ;;
    *) log redis "unknown answer '$a'"; exit 1 ;;
  esac
sentinel-start.sh: |
  #!/bin/sh
  # Native sidecar: wait for the agent's answer ("start <announce-ip>"), then
  # start the Sentinel from the PVC copy of sentinel.conf (seeded without a
  # monitor line; the agent sets or drops the udsf lines before it answers).
  set -eu
  . /ha/common.sh
  a="$(ask sentinel)"
  set -- $a
  [ -f /data/sentinel.conf ] || cp /seed/sentinel.conf /data/sentinel.conf
  sed -i '/^sentinel announce-ip /d;/^sentinel announce-port /d' /data/sentinel.conf
  printf 'sentinel announce-ip %s\nsentinel announce-port 26379\n' "$2" >> /data/sentinel.conf
  log sentinel "starting ($1, announce $2)"
  exec valkey-server /data/sentinel.conf --sentinel
ha-agent.sh: |
  #!/bin/sh
  # Native sidecar: answers the redis and sentinel requests (revision 2:
  # off-mode, and the stage-0 on-mode rules 1, 1a (as HOLD), HOLD and 8).
  set -u
  . /ha/common.sh
  CONF=/data/sentinel.conf
  instances() { cat /knobs/instances 2>/dev/null || echo 1; }
  # force: the ordinal of udsf.redis.coldStart.force, or nothing.
  force() {
    f="$(cat /knobs/coldStartForce 2>/dev/null || true)"
    case "$f" in ''|*[!0-9]*) return 0 ;; esac
    [ "$f" -lt "$N" ] && echo "$f"
    return 0
  }
  # sentinel_view <ordinal>: "monitors <ip>" | nosuch | none (no answer).
  sentinel_view() {
    r="$(timeout 2 valkey-cli -h "$(peer "$1")" -p 26379 SENTINEL MASTER udsf 2>&1)" || { echo none; return; }
    case "$r" in
      *"No such master"*) echo nosuch ;;
      *name*udsf*) ip="$(echo "$r" | awk 'p { print; exit } $0 == "ip" { p = 1 }')"; echo "monitors ${ip:-?}" ;;
      *) echo none ;;
    esac
  }
  # role_of <host>: master | "slave <master host>" | none.
  role_of() {
    r="$(timeout 2 valkey-cli -h "$1" -p 6379 ROLE 2>/dev/null)" || { echo none; return; }
    set -- $r
    case "${1:-}" in
      master|primary) echo master ;;
      slave|replica) echo "slave ${2:-?}" ;;
      *) echo none ;;
    esac
  }
  # gather <ordinal to skip, or -1>: MON, NOSUCH and VOTES (the addresses
  # the monitoring Sentinels name).
  gather() {
    skip="$1"; MON=0; NOSUCH=0; VOTES=""; i=0
    while [ "$i" -lt "$N" ]; do
      if [ "$i" != "$skip" ]; then
        v="$(sentinel_view "$i")"
        case "$v" in
          monitors\ *) MON=$((MON + 1)); VOTES="$VOTES ${v#monitors }" ;;
          nosuch) NOSUCH=$((NOSUCH + 1)) ;;
        esac
      fi
      i=$((i + 1))
    done
  }
  # top_vote: the address most monitoring Sentinels name; nothing on a tie.
  top_vote() {
    for v in $VOTES; do echo "$v"; done | sort | uniq -c | sort -rn | awk 'NR == 1 { c = $1; a = $2 } NR == 2 && $1 == c { a = "" } END { if (a != "?") print a }'
  }
  monitors_udsf() { grep -q '^sentinel monitor ' "$CONF" 2>/dev/null; }
  # set_monitor <ip>: point (or add) the udsf monitor line of this pod's
  # sentinel.conf at <ip>; only while this pod's Sentinel is not running.
  set_monitor() {
    if grep -q '^sentinel monitor udsf ' "$CONF"; then
      sed -i "s/^sentinel monitor udsf [^ ]* [0-9]*/sentinel monitor udsf $1 6379/;/^sentinel known-replica udsf $1 6379\$/d" "$CONF"
    else
      printf 'sentinel monitor udsf %s 6379 {{ $s.quorum }}\nsentinel down-after-milliseconds udsf {{ $s.downAfterMs }}\nsentinel failover-timeout udsf {{ $s.failoverTimeoutMs }}\nsentinel parallel-syncs udsf {{ $s.parallelSyncs }}\n' "$1" >> "$CONF"
    fi
  }
  # forced <own ip>: rule 8, the operator override (LLD-REDIS-HA §8.11).
  forced() {
    f="$(force)"
    if [ -z "$f" ]; then
      log ha-agent "ALARM HOLD: cold start (no Sentinel answers, $CONF monitors udsf). Stage 0 has no automatic cold start (FIXME(limitation): LLD-REDIS-HA §9.2 rules 3, 5-7): compare the copies (runbook) and set udsf.redis.coldStart.force to the ordinal of the newest one; retrying"
      return 0
    fi
    if [ "$f" = "$ORD" ]; then
      i=0
      while [ "$i" -lt "$N" ]; do
        if [ "$i" != "$ORD" ] && [ "$(role_of "$(peer "$i")")" = master ]; then
          log ha-agent "HOLD: udsf.redis.coldStart.force names this pod, but udsf-redis-$i answers ROLE master; retrying"
          return 0
        fi
        i=$((i + 1))
      done
      log ha-agent "ALARM udsf.redis.coldStart.force $f: this pod starts as the primary from its own AOF"
      echo "master $1"
      return 0
    fi
    fip="$(svc_ip "$f")"
    if [ -n "$fip" ] && [ "$(role_of "$fip")" = master ]; then
      log ha-agent "udsf.redis.coldStart.force $f: joining udsf-redis-$f ($fip)"
      echo "replicaof $fip $1"
      return 0
    fi
    log ha-agent "HOLD: udsf.redis.coldStart.force $f, waiting until udsf-redis-$f answers ROLE master; retrying"
  }
  # decide_redis: prints the answer, or nothing (HOLD).
  decide_redis() {
    N="$(instances)"
    me="$(svc_ip "$ORD")"
    if [ -z "$me" ]; then
      log ha-agent "HOLD: $(peer "$ORD") does not resolve, no address to announce (RH-13); retrying"
      return 0
    fi
    gather -1
    if [ "$MON" -eq 0 ]; then
      # Off-mode (revision 1, LLD-REDIS-HA §9.7 (2a)) and the fresh install (rule 4).
      if [ $((NOSUCH * 2)) -gt "$N" ]; then
        if [ "$ORD" = 0 ]; then echo "master $me"; else echo "replicaof $(peer 0) $me"; fi
        return 0
      fi
      if monitors_udsf; then forced "$me"; return 0; fi
      log ha-agent "HOLD: $NOSUCH of $N Sentinels answer no-such-master, a majority is needed (LLD-REDIS-HA §9.7 (2a)); retrying"
      return 0
    fi
    a="$(top_vote)"
    if [ -z "$a" ]; then
      log ha-agent "HOLD: the Sentinels disagree on the udsf primary (${VOTES# }); retrying"
      return 0
    fi
    if [ "$a" = "$me" ]; then
      if [ "$(force)" = "$ORD" ]; then forced "$me"; return 0; fi
      log ha-agent "HOLD: $MON Sentinel(s) name this pod ($me) as the udsf primary. Stage 0 never restarts a primary from its own AOF: Sentinel fails over after {{ $s.downAfterMs }} ms, then this pod joins the new primary (FIXME(limitation): LLD-REDIS-HA §9.2 rule 2 is stage 1); retrying"
      return 0
    fi
    set -- $(role_of "$a")
    case "${1:-}" in
      master) log ha-agent "rule 1: the Sentinels name $a, ROLE master there"; echo "replicaof $a $me" ;;
      slave)
        if [ "${2:-}" = "$me" ] || [ "${2:-}" = "$(peer "$ORD")" ]; then
          # Rule 1a as HOLD: joining it would leave two replicas and no primary (nothing
          # in stage 0 promotes it). Sentinel counts a master that reports a replica role
          # as down (Valkey 9.1.4 sentinel.c:4483-4487) and fails over; the next retry
          # takes rule 1.
          log ha-agent "HOLD (rule 1a): the named primary $a reports itself a replica of this pod; waiting for the Sentinel failover; retrying"
        else
          log ha-agent "HOLD: the named primary $a is a replica of ${2:-?}; retrying"
        fi ;;
      *) log ha-agent "HOLD: the named primary $a does not answer ROLE (failover running?); retrying" ;;
    esac
  }
  # decide_sentinel: prints "start <ip>", or nothing (HOLD). Runs while this
  # pod's Sentinel waits, so it may edit $CONF.
  decide_sentinel() {
    N="$(instances)"
    me="$(svc_ip "$ORD")"
    if [ -z "$me" ]; then
      log ha-agent "HOLD: $(peer "$ORD") does not resolve, no address to announce (RH-13); retrying"
      return 0
    fi
    [ -f "$CONF" ] || cp /seed/sentinel.conf "$CONF"
    gather "$ORD"
    a="$(top_vote)"
    if monitors_udsf; then
      if [ "$MON" -gt 0 ]; then
        if [ -z "$a" ]; then
          log ha-agent "HOLD: the peer Sentinels disagree on the udsf primary (${VOTES# }); retrying"
          return 0
        fi
        set_monitor "$a"
        log ha-agent "rule 1: monitor line set to $a, the primary the peer Sentinels name"
        echo "start $me"
        return 0
      fi
      if [ $((NOSUCH * 2)) -gt "$N" ]; then
        sed -i '/^sentinel [a-z-]* udsf /d' "$CONF"
        log ha-agent "a majority of the Sentinels monitor nothing (D2 ran while this pod was away): dropped the udsf lines of $CONF"
        echo "start $me"
        return 0
      fi
      f="$(force)"
      fip=""
      [ -n "$f" ] && fip="$(svc_ip "$f")"
      if [ -n "$fip" ]; then
        set_monitor "$fip"
        log ha-agent "ALARM udsf.redis.coldStart.force $f: monitor line set to udsf-redis-$f ($fip)"
        echo "start $me"
        return 0
      fi
      log ha-agent "ALARM HOLD: cold start (no peer Sentinel answers, $CONF monitors udsf). Stage 0 has no automatic cold start (FIXME(limitation): LLD-REDIS-HA §9.2 rules 3, 5-7): compare the copies (runbook) and set udsf.redis.coldStart.force; retrying"
      return 0
    fi
    if [ "$MON" -gt 0 ] && [ "$MON" -eq $((N - 1)) ] && [ -n "$a" ]; then
      set_monitor "$a"
      log ha-agent "every peer Sentinel monitors udsf at $a and $CONF had no monitor line (new or replaced PVC): added it (LLD-REDIS-HA §9.7 (2a) re-add)"
    fi
    echo "start $me"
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
  log ha-agent "started (ordinal $ORD, revision 2: off-mode and the stage-0 on-mode)"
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
