#!/usr/bin/env bash
# Container test of the udsf-redis agent revision 2 (stage 0 of the ha-agent on-mode,
# LLD-REDIS-HA §9.2 / §9.7) on a throw-away k3d cluster: 1 tainted server + 3 agents, so
# the three copies land on three nodes (required anti-affinity) and a node stop never
# takes the API server.
#
# Cases (each prints PASS/FAIL <id>; the exit code is the number of FAILs):
#   S0-1  U1-U4 with templateRevision 2: off-mode as revision 1 (ordinal 0 primary,
#         1 and 2 replicas of udsf-redis-0), announce addresses = Service ClusterIPs
#   S0-2  off-mode restarts: replica pod and primary pod deleted, roles unchanged
#   S0-3  U5 (failover true): the sentinel-on hook, 3 Sentinels monitor udsf, CKQUORUM
#   S0-4  primary pod kill: failover, the old primary never restarts as primary and
#         rejoins as replica, marker kept, write gap recorded
#   S0-5  primary container restart (redis only, Sentinel sidecar keeps running): HOLD,
#         failover, rejoin
#   S0-6  primary node stop (docker kill of the k3d node): failover with one replica
#         left, writes go on, the node returns and its copy rejoins
#   S0-7  full stop (scale 0 / 3): every copy HOLDs; coldStart.force on the newest copy
#         starts it as primary, the others join, marker kept
#   S0-8  D2 (failover false; first the runbook move to udsf-redis-0): the sentinel-off
#         hook, no Sentinel monitors, off-mode again
#
# Needs docker and network access (k3d, kubectl, helm and the images are fetched into
# WORK unless on PATH). Run it on a build host under the build lock, not on a dev host:
#   bash charts/firecell-core/tests/container/udsf-redis-stage0.sh
# Env: WORK (default mktemp), NAME (k3d cluster, default udsf-s0), K3S_IMAGE,
# K3S_FALLBACK_IMAGES, KEEP=1 keeps the cluster.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CHART_SRC="$(cd "$HERE/../.." && pwd)"
NAME="${NAME:-udsf-s0}"
NS=firecell-core
WORK="${WORK:-$(mktemp -d /tmp/udsf-s0.XXXXXX)}"
K3S_IMAGE="${K3S_IMAGE:-rancher/k3s:v1.35.8-k3s1}"
# Tried in turn when a cluster with K3S_IMAGE does not come up (the chart needs >= 1.32).
K3S_FALLBACK_IMAGES="${K3S_FALLBACK_IMAGES-rancher/k3s:v1.33.6-k3s1}"
K3D_VERSION="${K3D_VERSION:-v5.8.3}"
KUBECTL_VERSION="${KUBECTL_VERSION:-v1.35.0}"
HELM_VERSION="${HELM_VERSION:-v4.3.2}"
mkdir -p "$WORK/bin"
export PATH="$WORK/bin:$PATH"
export KUBECONFIG="$WORK/kubeconfig"
FAILS=0
RESULTS="$WORK/results.txt"
: > "$RESULTS"

log() { echo "$(date -u +%H:%M:%S) $*"; }
pass() { echo "PASS $1 ${2:-}" | tee -a "$RESULTS"; }
fail() { echo "FAIL $1 ${2:-}" | tee -a "$RESULTS"; FAILS=$((FAILS + 1)); }
check() { local cid="$1"; shift; if "$@"; then pass "$cid" "$*"; else fail "$cid" "$*"; fi; }
now_ms() { date +%s%3N; }
# redis_ms: the server clock of a live copy (the writer stamps its writes with Redis TIME).
redis_ms() { for i in 0 1 2; do t="$(rc "$i" TIME | tr '\n' ' ')"; set -- $t; [ -n "${2:-}" ] && { echo $(($1 * 1000 + $2 / 1000)); return; }; done; now_ms; }

fetch() {
  command -v k3d >/dev/null || { curl -fsSL "https://github.com/k3d-io/k3d/releases/download/$K3D_VERSION/k3d-linux-amd64" -o "$WORK/bin/k3d" && chmod +x "$WORK/bin/k3d"; } || return 1
  command -v kubectl >/dev/null || { curl -fsSL "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/amd64/kubectl" -o "$WORK/bin/kubectl" && chmod +x "$WORK/bin/kubectl"; } || return 1
  command -v helm >/dev/null || { curl -fsSL "https://get.helm.sh/helm-$HELM_VERSION-linux-amd64.tar.gz" | tar -xz -C "$WORK" && install "$WORK/linux-amd64/helm" "$WORK/bin/helm"; } || return 1
}

cleanup() { [ "${KEEP:-0}" = 1 ] || k3d cluster delete "$NAME" >/dev/null 2>&1; }

kx() { kubectl --request-timeout=8s -n "$NS" "$@"; }
rc() { p="$1"; shift; kx exec "udsf-redis-$p" -c redis -- valkey-cli "$@" 2>/dev/null | tr -d '\r'; }
sc() { p="$1"; shift; kx exec "udsf-redis-$p" -c sentinel -- valkey-cli -p 26379 "$@" 2>/dev/null | tr -d '\r'; }
svcip() { kx get svc "udsf-redis-$1" -o jsonpath='{.spec.clusterIP}'; }
role() { rc "$1" ROLE | head -n 1; }
masters() { for i in 0 1 2; do [ "$(role "$i")" = master ] && printf '%s ' "$i"; done; }
one_master() { set -- $(masters); [ "$#" -eq 1 ] && echo "$1"; }
named() { sc "$1" SENTINEL GET-MASTER-ADDR-BY-NAME udsf | head -n 1; }
ord_of_ip() { for i in 0 1 2; do [ "$(svcip "$i")" = "$1" ] && echo "$i"; done; }
agent_log() { kx logs "udsf-redis-$1" -c ha-agent "${@:2}" 2>/dev/null; }
# until_ok <seconds> <cmd...>
until_ok() { t="$1"; shift; end=$(($(date +%s) + t)); while ! "$@" >/dev/null 2>&1; do [ "$(date +%s)" -lt "$end" ] || return 1; sleep 1; done; }
# Ready and not terminating (a deleted pod keeps ready=true until its containers stop).
ready() { [ "$(kx get pod "udsf-redis-$1" -o jsonpath='{.metadata.deletionTimestamp}/{.status.containerStatuses[?(@.name=="redis")].ready}' 2>/dev/null)" = /true ]; }
uid() { kx get pod "udsf-redis-$1" -o jsonpath='{.metadata.uid}' 2>/dev/null; }
new_pod_ready() { u="$(uid "$1")"; [ -n "$u" ] && [ "$u" != "$2" ] && ready "$1"; }
# restart_pod <ordinal>: delete the pod and wait for its replacement to be Ready, then all.
restart_pod() { u0="$(uid "$1")"; kx delete pod "udsf-redis-$1" --wait=false >/dev/null; until_ok 240 new_pod_ready "$1" "$u0" && until_ok 120 all_ready; }
all_ready() { ready 0 && ready 1 && ready 2; }
# Predicates for until_ok (functions, so the kubectl timeouts above apply).
is_master() { [ "$(role "$1")" = master ]; }
failed_over_from() { p="$(one_master)"; [ -n "$p" ] && [ "$p" != "$1" ]; }
named_is() { [ "$(named "$1")" = "$2" ]; }
replica_of_ip() { want="$2"; r="$(rc "$1" ROLE)"; set -- $r "" ""; [ "$1" = slave ] && [ "$2" = "$want" ]; }
replica_of_ord() { replica_of_ip "$1" "$(svcip "$2")"; }
others_replicas() { for i in 0 1 2; do [ "$i" = "$1" ] && continue; [ "$(role "$i")" = slave ] || return 1; done; }
no_pods() { [ -z "$(kx get pods -l app=udsf-redis -o name 2>/dev/null)" ]; }
masters_are() { [ "$(masters)" = "$1" ]; }
agent_up() { [ "$(kx get pod "udsf-redis-$1" -o jsonpath='{.status.initContainerStatuses[?(@.name=="ha-agent")].started}' 2>/dev/null)" = true ]; }
all_agents_up() { agent_up 0 && agent_up 1 && agent_up 2; }
held_cold() { agent_log "$1" | grep -q 'ALARM HOLD: cold start'; }
writer_ok() { kx logs udsf-writer 2>/dev/null | grep -q '^OK '; }
in_sync() { rc "$1" INFO replication | grep -q '^master_link_status:up' && rc "$1" INFO replication | grep -q '^master_sync_in_progress:0'; }
marker_set() { p="$(one_master)"; [ -n "$p" ] && [ "$(rc "$p" SET "$1" "$2")" = OK ]; }
marker_on() { [ "$(rc "$1" GET "$2")" = "$3" ]; }

base_values() {
  cat > "$WORK/values-base.yaml" <<EOF
udsf:
  redis:
    layout: statefulset
    templateRevision: 2
    # No toleration for the server's CriticalAddonsOnly taint: the three copies must land
    # on the three agents (a copy on the server breaks local-path provisioning there and
    # would put the API server into the node-stop case).
    statefulset:
      resources:
        redis: {cpu: 300m, memory: 256Mi}
        sentinel: {cpu: 100m, memory: 64Mi}
        haAgent: {cpu: 100m, memory: 96Mi}
EOF
}

# A small chart from this chart: every helper (.tpl) plus the udsf-redis
# StatefulSet manifests only (no NF, so the test needs no NF image).
mini_chart() {
  rm -rf "$WORK/chart"; mkdir -p "$WORK/chart"
  cp -r "$CHART_SRC/Chart.yaml" "$CHART_SRC/values.yaml" "$CHART_SRC/templates" "$WORK/chart/"
  find "$WORK/chart/templates" -type f ! -name '*.tpl' ! -name 'redis-statefulset.yaml' ! -name 'redis-sts-*.yaml' -delete
}

# diag <id>: pods, events and every udsf-redis container log, for a failed step.
diag() {
  {
    echo "=== $1 $(date -u +%T)"
    kubectl get nodes -o wide; kx get pods -o wide; kx get pvc; kx get events --sort-by=.lastTimestamp | tail -40
    for i in 0 1 2; do
      for c in ha-agent sentinel redis; do
        echo "--- udsf-redis-$i $c"; kx logs "udsf-redis-$i" -c "$c" --tail 40 2>&1
      done
    done
    kubectl -n kube-system get pods -o wide
  } >> "$WORK/diag-$1.txt" 2>&1
}

up() { # up <case id> <helm args...>
  id="$1"; shift
  log "helm upgrade --install ($id): $*"
  if helm upgrade --install s0 "$WORK/chart" -n "$NS" --create-namespace -f "$WORK/values-base.yaml" "$@" --wait --timeout 6m > "$WORK/helm-$id.log" 2>&1; then
    return 0
  fi
  diag "$id"
  return 1
}

writer_start() {
  ips="$(svcip 0) $(svcip 1) $(svcip 2)"
  kx delete pod udsf-writer --ignore-not-found --wait >/dev/null 2>&1
  kx run udsf-writer --image="$VALKEY" --restart=Never --overrides='{"spec":{"nodeSelector":{"node-role.kubernetes.io/control-plane":"true"},"tolerations":[{"key":"CriticalAddonsOnly","operator":"Exists"}]}}' --command -- sh -c "
    i=0
    while :; do
      i=\$((i + 1))
      for h in $ips; do
        r=\$(timeout 1 valkey-cli -h \$h EVAL \"redis.call('SET','w:last',ARGV[1]) local t = redis.call('TIME') return t[1] .. ' ' .. t[2]\" 0 \$i 2>&1)
        case \"\$r\" in [0-9]*' '[0-9]*) set -- \$r; echo \"OK \$((\$1 * 1000 + \$2 / 1000)) \$h\"; break ;; esac
      done
      sleep 0.1
    done" >/dev/null
  until_ok 60 writer_ok
}
# gap_ms <from ms> <to ms>: the longest gap between two successful writes in the window.
# The last write before the window counts as the start of the first gap.
gap_ms() { kx logs udsf-writer 2>/dev/null | awk -v a="$1" -v b="$2" '$1 != "OK" { next } $2 < a { p = $2; next } $2 <= b { if (p) { g = $2 - p; if (g > m) m = g } p = $2 } END { print m + 0 }'; }

failover_case() { # failover_case <id> <fault cmd...>: fault on the primary, then checks
  id="$1"; shift
  P1="$(one_master)"
  [ -n "$P1" ] || { fail "$id" "no single primary before the fault ($(masters))"; return; }
  restarts0="$(kx get pod "udsf-redis-$P1" -o jsonpath='{.status.containerStatuses[?(@.name=="redis")].restartCount}')"
  m="m-$id-$RANDOM"; marker_set "$m" v || { fail "$id" "marker write on udsf-redis-$P1"; return; }
  t0="$(redis_ms)"
  log "$id: fault on udsf-redis-$P1: $*"
  "$@" "$P1"
  if ! until_ok 60 failed_over_from "$P1"; then
    fail "$id" "no failover away from udsf-redis-$P1 within 60 s"; return
  fi
  P2="$(one_master)"
  [ -n "$P2" ] && [ "$P2" != "$P1" ] && pass "$id-failover" "udsf-redis-$P1 -> udsf-redis-$P2" || fail "$id-failover" "masters: $(masters)"
  check "$id-named" until_ok 30 named_is "$P2" "$(svcip "$P2")"
  check "$id-marker" marker_on "$P2" "$m" v
  echo "$id: waiting for udsf-redis-$P1 to rejoin"
  check "$id-rejoin" until_ok 240 replica_of_ord "$P1" "$P2"
  check "$id-in-sync" until_ok 120 in_sync "$P1"
  check "$id-one-master" masters_are "$P2 "
  if agent_log "$P1" --since="$((($(now_ms) - t0) / 1000 + 2))s" | grep -q 'answered redis: master'; then fail "$id-never-master" "udsf-redis-$P1 answered master after the fault"; else pass "$id-never-master"; fi
  t1="$(redis_ms)"
  echo "$id: write gap $(gap_ms "$t0" "$t1") ms (udsf-redis-$P1 restarts before: $restarts0)" | tee -a "$RESULTS"
}
fault_pod_delete() { kx delete pod "udsf-redis-$1" --wait=false >/dev/null; }
fault_container() { kx exec "udsf-redis-$1" -c redis -- valkey-cli SHUTDOWN NOSAVE >/dev/null 2>&1 || true; }
fault_node() {
  NODE="$(kx get pod "udsf-redis-$1" -o jsonpath='{.spec.nodeName}')"
  docker kill "$NODE" >/dev/null
  STOPPED_NODE="$NODE"
  # Bring the node back after the failover checks have started.
  ( sleep 45; docker start "$NODE" >/dev/null ) &
}

main() {
  trap cleanup EXIT
  fetch || { echo "FATAL: cannot fetch k3d/kubectl/helm"; exit 99; }
  created=""
  for img in $K3S_IMAGE $K3S_FALLBACK_IMAGES; do
    k3d cluster delete "$NAME" >/dev/null 2>&1
    log "k3d cluster create with $img"
    if k3d cluster create "$NAME" --servers 1 --agents 3 --image "$img" --no-rollback \
      --k3s-arg "--disable=traefik@server:0" --k3s-arg "--node-taint=CriticalAddonsOnly=true:NoExecute@server:0" \
      --kubeconfig-update-default=false --wait --timeout 420s >> "$WORK/k3d.log" 2>&1; then
      created="$img"; break
    fi
    # Keep what the nodes said before the next image (no rollback above).
    for n in $(docker ps -a --format '{{.Names}}' | grep "^k3d-$NAME-"); do
      { echo "=== $img $n"; docker logs --tail 60 "$n" 2>&1; } >> "$WORK/k3d-nodes.log"
    done
  done
  [ -n "$created" ] || { tail -20 "$WORK/k3d.log"; echo "FATAL: k3d cluster create (node logs: $WORK/k3d-nodes.log)"; exit 99; }
  echo "k3s image: $created" | tee -a "$RESULTS"
  k3d kubeconfig get "$NAME" > "$KUBECONFIG"
  until_ok 120 kubectl get nodes || { echo "FATAL: API"; exit 99; }
  # CoreDNS on the server: a node stop (S0-6) must not take the cluster DNS with it.
  kubectl -n kube-system patch deploy coredns --type merge -p '{"spec":{"template":{"spec":{"nodeSelector":{"node-role.kubernetes.io/control-plane":"true"}}}}}' >/dev/null
  kubectl -n kube-system rollout status deploy coredns --timeout 180s >/dev/null || { echo "FATAL: coredns"; exit 99; }
  mini_chart; base_values
  VALKEY="$(awk '/^ *image: valkey\/valkey/ { print $2; exit }' "$CHART_SRC/values.yaml")"

  # S0-1 / S0-2: U1-U4, revision 2 in off-mode.
  up U1 --set udsf.redis.instances=1 || fail S0-1 "U1 helm (see helm-U1.log)"
  up U2 --set udsf.redis.instances=3 || fail S0-1 "U2 helm"
  until_ok 180 all_ready || diag S0-1-ready
  check S0-1-roles masters_are "0 "
  for i in 1 2; do
    r="$(rc "$i" ROLE)"; set -- $r "" ""
    [ "$1" = slave ] && [ "$2" = "udsf-redis-0.$NS.svc.cluster.local" ] && pass "S0-1-replica-$i" "$2" || fail "S0-1-replica-$i" "$r"
  done
  for i in 0 1 2; do
    check "S0-1-announce-$i" sh -c "[ \"$(rc "$i" CONFIG GET replica-announce-ip | sed -n 2p)\" = $(svcip "$i") ] && [ \"$(sc "$i" SENTINEL CONFIG GET announce-ip | sed -n 2p)\" = $(svcip "$i") ]"
  done
  up U3 --set udsf.redis.instances=3 --set udsf.redis.durability=b-redis || fail S0-1 "U3 helm"
  up U4 --set udsf.redis.instances=3 --set udsf.redis.durability=b --set udsf.redis.sentinel.writeFenceAcknowledged=true || fail S0-1 "U4 helm"
  U4="--set udsf.redis.instances=3 --set udsf.redis.durability=b --set udsf.redis.sentinel.writeFenceAcknowledged=true"
  restart_pod 1 || fail S0-2 "udsf-redis-1 not back"
  check S0-2-replica-restart masters_are "0 "
  check S0-2-replica-role replica_of_ip 1 "udsf-redis-0.$NS.svc.cluster.local"
  marker_set m-s02 v
  restart_pod 0 || fail S0-2 "udsf-redis-0 not back"
  check S0-2-primary-restart masters_are "0 "
  check S0-2-marker marker_on 0 m-s02 v

  # S0-3: U5 (after both replicas are in sync again).
  until_ok 120 sh -c "[ \"\$(kubectl -n $NS exec udsf-redis-0 -c redis -- valkey-cli INFO replication | grep -c 'state=online')\" = 2 ]"
  if up U5 $U4 --set udsf.redis.failover=true; then pass S0-3-hook; else fail S0-3-hook "$(tail -3 "$WORK/helm-U5.log")"; fi
  kx logs job/udsf-redis-sentinel-on > "$WORK/hook-on.log" 2>&1 || true
  for i in 0 1 2; do check "S0-3-monitor-$i" named_is "$i" "$(svcip 0)"; done
  check S0-3-ckquorum sh -c "[ \"$(sc 0 SENTINEL CKQUORUM udsf | cut -c1-12)\" = 'OK 3 usable ' ]"
  writer_start || fail S0-W "writer did not start"

  failover_case S0-4 fault_pod_delete
  until_ok 120 all_ready
  failover_case S0-5 fault_container
  until_ok 120 all_ready
  if agent_log "$P1" | grep -q 'HOLD: .* name this pod'; then pass S0-5-hold; else fail S0-5-hold "no HOLD line in udsf-redis-$P1 ha-agent log"; fi
  until_ok 120 all_ready
  failover_case S0-6 fault_node
  wait
  until_ok 240 all_ready || fail S0-6 "not all copies Ready after the node returned"

  # S0-7: full stop, HOLD, coldStart.force.
  P="$(one_master)"; marker_set m-s07 v
  log "S0-7: full stop (newest copy udsf-redis-$P)"
  kx scale sts udsf-redis --replicas=0 >/dev/null
  until_ok 180 no_pods
  kx scale sts udsf-redis --replicas=3 >/dev/null
  until_ok 240 all_agents_up || diag S0-7-start
  for i in 0 1 2; do check "S0-7-hold-$i" until_ok 90 held_cold "$i"; done
  check S0-7-no-primary masters_are ""
  up S0-7 $U4 --set udsf.redis.failover=true --set udsf.redis.coldStart.force="$P" || true
  check S0-7-forced until_ok 240 is_master "$P"
  check S0-7-join until_ok 240 others_replicas "$P"
  check S0-7-marker marker_on "$P" m-s07 v
  until_ok 240 all_ready
  up S0-7b $U4 --set udsf.redis.failover=true || fail S0-7b "helm without force"

  # S0-8: runbook move to udsf-redis-0, then D2.
  P="$(one_master)"
  if [ "$P" != 0 ]; then
    for i in 1 2; do [ "$i" = "$P" ] || rc "$i" CONFIG SET replica-priority 0 >/dev/null; done
    sc 0 SENTINEL FAILOVER udsf >/dev/null
    until_ok 60 is_master 0 || fail S0-8 "runbook move to udsf-redis-0"
    for i in 1 2; do rc "$i" CONFIG SET replica-priority 100 >/dev/null; done
  fi
  until_ok 120 all_ready
  if up D2 $U4 --set udsf.redis.failover=false; then pass S0-8-hook; else fail S0-8-hook "$(tail -3 "$WORK/helm-D2.log")"; fi
  for i in 0 1 2; do
    if sc "$i" SENTINEL MASTER udsf | grep -q 'No such master'; then pass "S0-8-removed-$i"; else fail "S0-8-removed-$i"; fi
  done
  restart_pod 0 || fail S0-8 "udsf-redis-0 not back"
  if until_ok 60 masters_are "0 "; then pass S0-8-off-mode; else fail S0-8-off-mode "masters: $(masters)"; diag S0-8; fi

  for i in 0 1 2; do agent_log "$i" > "$WORK/agent-$i.log"; agent_log "$i" --previous >> "$WORK/agent-$i.log"; done
  kx logs udsf-writer > "$WORK/writer.log" 2>&1
  echo "results: $RESULTS (logs in $WORK)"
  grep -c '^PASS' "$RESULTS" | sed 's/^/PASS count: /'
  echo "FAIL count: $FAILS"
  exit "$FAILS"
}
main "$@"
