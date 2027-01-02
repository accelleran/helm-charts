#!/usr/bin/env bash
# udsf-redis-switch.sh: planned switch of the UDSF Redis primary (layout
# statefulset, udsf.redis.failover true) without losing acknowledged writes
# (LIM-154).
#
# A bare SENTINEL FAILOVER promotes a replica while the old primary still
# accepts and acknowledges writes; a promoted replica that was behind drops
# them (D-71 RF-1: about 19 KB of replication stream, "can reply up to"). This
# script makes the switch write-safe:
#   1. finds the primary (ROLE) and checks that the Sentinels name it;
#   2. CLIENT PAUSE <pause> WRITE on it: clients' writes wait, reads go on;
#   3. waits until every replica with its link up reports (itself) the
#      primary's master_repl_offset (aborts and unpauses after -w ms);
#   4. SENTINEL FAILOVER udsf: any replica Sentinel picks now has every
#      acknowledged write, and the old primary resyncs partially;
#   5. waits until another copy is role master, then sends the old primary
#      REPLICAOF the new one (what Sentinel would do later), within the pause;
#   6. CLIENT UNPAUSE on the old primary.
# The pause is the one the Valkey docs give for a manual failover: WRITE mode
# "allows reconfiguring the old primary without risking accepting writes
# after the failover" (valkey.io/commands/client-pause). The Valkey FAILOVER
# command is not used: its page describes it as similar to Sentinel's
# failover, not as something to run under Sentinel.
# Steps 2-6 run as one sh loop inside the Sentinel container of a replica
# copy (valkey-cli -h on the copies' Services), so no kubectl round trip
# lands inside the pause; the timestamps are printed from inside the pod. If
# that exec dies, CLIENT PAUSE ends by itself after -p ms.
# The write gap is the pause until the UDSF sidecars' HAProxy sees the new
# primary (up to 2 x udsf.redis.sentinel.sidecar.checkInterval for the old one to go
# DOWN); udsf.redis.replDisklessSyncDelay 0 (LIM-153) keeps a full sync from
# adding the Valkey default 5 s. Measure it against the lease budgets (n2f
# role lease about 1.15 s worst phase, AMF seat 3.65 s, SMF 4 s).
#
# FIXME(LIM-154): with -d 0 (default) the pooled UDSF connections on the
# old primary get READONLY after the unpause until its second failed sidecar
# check (up to about 2 x checkInterval; retried by the clients, nothing
# acknowledged is lost); -d about 2 x checkInterval removes it at the cost
# of a longer write pause.
# FIXME(LIM-154): if Sentinel has not promoted a copy within -p after
# SENTINEL FAILOVER was sent, the script exits with FAIL and the pause ends,
# but the failover may still finish: writes taken by the old primary in
# between can be lost (in local runs the promotion took 140-250 ms against
# the 2000 ms default).
# Not covered: an unplanned primary loss. Replication is asynchronous;
# min-replicas-max-lag 2 bounds what a promoted replica can miss (LIM-154,
# limitation).
#
# Usage: udsf-redis-switch.sh [-n NAMESPACE] [-p PAUSE_MS] [-w WAIT_MS] [-d HOLD_MS] [-t N] [-y]
#   -n  namespace (default firecell-core)
#   -p  CLIENT PAUSE length in ms (default 2000); it also bounds step 5
#   -w  how long step 3 waits for the replicas, in ms (default 1000)
#   -d  after step 5, keep the pause this many ms more (default 0), so the
#       UDSF sidecars' HAProxy marks the old primary DOWN before the unpause
#       and no write fails READONLY on it. Needs about 2 x the sidecar
#       checkInterval: 200 at 100ms (each ms adds to the write pause)
#   -t  the copy to promote (udsf-redis-<N>; default: Sentinel's choice). For
#       the switch only, the other replicas get replica-priority 1000 and N
#       gets 1 (Sentinel promotes the lowest non-zero priority; on equal
#       priority and offset it is chance). The script waits until the
#       Sentinel that runs the failover reports them, and puts every copy's
#       own value back on exit, also after a failure or an interrupt.
#       Raised, not 0: a copy left at 1000 by a killed shell still serves
#       as a failover target. A copy at 0 is left at 0.
#   -y  do it (without -y: steps 1 and the replica offsets only, no change)
# Needs kubectl access to the namespace (exec into udsf-redis-<n>).
set -euo pipefail

ns=firecell-core
pause_ms=2000
wait_ms=1000
hold_ms=0
target=""
doit=0
while getopts "n:p:w:d:t:yh" o; do
  case "$o" in
    n) ns="$OPTARG" ;;
    p) pause_ms="$OPTARG" ;;
    w) wait_ms="$OPTARG" ;;
    d) hold_ms="$OPTARG" ;;
    t) target="$OPTARG" ;;
    y) doit=1 ;;
    *) sed -n '2,35p' "$0"; exit 2 ;;
  esac
done
case "$pause_ms$wait_ms$hold_ms" in *[!0-9]*) echo "-p, -w and -d take whole milliseconds" >&2; exit 2 ;; esac
case "$target" in *[!0-9]*) echo "-t takes a copy ordinal (udsf-redis-<n>)" >&2; exit 2 ;; esac
# Step 3 must end inside the pause (with room for step 4): a replica wait
# that outlasts the pause would let writes resume before the failover.
[ "$wait_ms" -lt "$pause_ms" ] || { echo "-w ($wait_ms) must be below -p ($pause_ms)" >&2; exit 2; }

log() { echo "$(date -u +%H:%M:%S.%3N) $*"; }
die() { log "FAIL: $*"; exit 1; }
# rc <ordinal> <args...>: valkey-cli on that copy's Redis
rc() { local i="$1"; shift; kubectl -n "$ns" exec "udsf-redis-$i" -c redis -- valkey-cli -p 6379 "$@"; }
# sc <ordinal> <args...>: valkey-cli on that copy's Sentinel
sc() { local i="$1"; shift; kubectl -n "$ns" exec "udsf-redis-$i" -c sentinel -- valkey-cli -p 26379 "$@"; }

n="$(kubectl -n "$ns" get statefulset udsf-redis -o jsonpath='{.spec.replicas}')"
[ -n "$n" ] && [ "$n" -ge 2 ] || die "statefulset udsf-redis has ${n:-no} replicas; a switch needs 2 or more"

# 1. the primary, and the Sentinels' view of it
p=""
for i in $(seq 0 $((n - 1))); do
  role="$(rc "$i" ROLE | head -n 1 | tr -d '\r')"
  log "udsf-redis-$i: $role"
  if [ "$role" = master ]; then
    [ -z "$p" ] || die "two copies are role master (udsf-redis-$p, udsf-redis-$i)"
    p="$i"
  fi
done
[ -n "$p" ] || die "no copy is role master"
o=$(( (p + 1) % n ))
named="$(sc "$o" SENTINEL get-master-addr-by-name udsf | head -n 1 | tr -d '\r')"
[ -n "$named" ] || die "the Sentinel on udsf-redis-$o does not monitor udsf (failover off?)"
# The Sentinels must name the copy that is paused below, by its announce
# address (RH-13): else the failover could promote a replica of another
# master.
pip="$(rc "$p" CONFIG GET replica-announce-ip | tr -d '\r' | sed -n 2p)"
[ -n "$pip" ] || die "udsf-redis-$p: no replica-announce-ip, cannot match the Sentinel's master"
[ "$named" = "$pip" ] || die "the Sentinel on udsf-redis-$o names $named, but the primary udsf-redis-$p announces $pip"
log "primary udsf-redis-$p; the Sentinel on udsf-redis-$o names $named"

# offsets <ordinal>: "<master offset> <online replicas> <online replicas at it>"
offsets() {
  rc "$1" INFO replication | tr -d '\r' | awk -F'[:,=]' '
    /^master_repl_offset:/ { m = $2 }
    /^slave[0-9]+:/ {
      st = ""; off = ""
      for (k = 2; k < NF; k += 2) { if ($k == "state") st = $(k+1); if ($k == "offset") off = $(k+1) }
      if (st == "online") { on++; ofs[on] = off }
    }
    END { at = 0; for (j = 1; j <= on; j++) if (ofs[j] == m) at++; printf "%s %d %d\n", m, on, at }'
}
read -r m on at <<<"$(offsets "$p")"
log "udsf-redis-$p: master_repl_offset $m, $on online replica(s), $at at that offset (replica ACKs, up to 1 s old)"
[ "$on" -ge 1 ] || die "the primary has no online replica"
# replica priorities as the Sentinel on udsf-redis-$o sees them: "<announce ip> <priority>" lines
sprio() {
  sc "$o" SENTINEL REPLICAS udsf | tr -d '\r' | awk '
    prev == "ip" { ip = $0 }
    prev == "slave-priority" || prev == "replica-priority" { print ip, $0 }
    { prev = $0 }'
}
if [ -n "$target" ]; then
  [ "$target" -lt "$n" ] || die "-t $target: there are $n copies (0-$((n - 1)))"
  [ "$target" != "$p" ] || die "-t $target: udsf-redis-$target is already the primary"
  tl="$(rc "$target" INFO replication | tr -d '\r' | sed -n 's/^master_link_status://p')"
  [ "$tl" = up ] || die "-t $target: udsf-redis-$target has master_link_status ${tl:-unknown}"
  declare -A orig want aip
  for i in $(seq 0 $((n - 1))); do
    [ "$i" = "$p" ] && continue
    orig[$i]="$(rc "$i" CONFIG GET replica-priority | tr -d '\r' | sed -n 2p)"
    aip[$i]="$(rc "$i" CONFIG GET replica-announce-ip | tr -d '\r' | sed -n 2p)"
    case "${orig[$i]}" in ''|*[!0-9]*) die "udsf-redis-$i: replica-priority unreadable (${orig[$i]})" ;; esac
    if [ "$i" = "$target" ]; then
      [ "${orig[$i]}" != 0 ] || die "-t $target: udsf-redis-$target has replica-priority 0 (never promoted)"
      want[$i]=1
    elif [ "${orig[$i]}" = 0 ]; then want[$i]=0; else want[$i]=1000; fi
    log "udsf-redis-$i: replica-priority ${orig[$i]} (announce ${aip[$i]:-none}), for the switch ${want[$i]}"
  done
  log "Sentinel on udsf-redis-$o sees: $(sprio | tr '\n' ';')"
fi
if [ "$doit" != 1 ]; then
  log "dry run (no -y): nothing changed"
  exit 0
fi

restore_prio() {
  local i out rc=0
  for i in "${!orig[@]}"; do
    out="$(rc "$i" CONFIG SET replica-priority "${orig[$i]}" 2>&1 | tr -d '\r')"
    if [ "$out" = OK ]; then log "udsf-redis-$i: replica-priority ${orig[$i]} again"
    else log "FAIL: udsf-redis-$i: replica-priority not restored to ${orig[$i]} ($out); set it by hand"; rc=1; fi
  done
  return $rc
}
if [ -n "$target" ]; then
  # A failed restore fails the run (exit 1 when it would have been 0).
  trap 'st=$?; restore_prio || { [ "$st" != 0 ] || st=1; }; exit "$st"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  for i in "${!want[@]}"; do
    out="$(rc "$i" CONFIG SET replica-priority "${want[$i]}" | tr -d '\r')"
    [ "$out" = OK ] || die "udsf-redis-$i: CONFIG SET replica-priority ${want[$i]}: $out"
  done
  # Sentinel reads a replica's priority from its INFO (every 10 s outside a
  # failover); the failover must not use an older value.
  t1=$(( $(date +%s) + 15 ))
  while :; do
    seen="$(sprio)"; ok=1
    for i in "${!want[@]}"; do
      [ -n "${aip[$i]}" ] || die "udsf-redis-$i: no replica-announce-ip, cannot match the Sentinel's view"
      echo "$seen" | grep -qx "${aip[$i]} ${want[$i]}" || ok=0
    done
    [ "$ok" = 1 ] && break
    [ "$(date +%s)" -lt "$t1" ] || die "the Sentinel on udsf-redis-$o does not report the new priorities after 15 s: $(echo "$seen" | tr '\n' ';')"
    sleep 0.5
  done
  log "Sentinel on udsf-redis-$o sees: $(echo "$seen" | tr '\n' ';')"
fi

# 2-6, timed, run as ONE exec in the Sentinel container of a non-primary copy
# (no API server round trip inside the pause). Clock: /proc/uptime (10 ms;
# printf %.0f: busybox awk %d is 32-bit).
# Args: primary ordinal, copies, pause ms, replica wait ms, host prefix,
# host suffix (copy i is <prefix><i><suffix>).
INNER='
set -u
P=$1; N=$2; PAUSE=$3; WAIT=$4; PRE=$5; SUF=$6; HOLD=$7
ms() { awk "{printf \"%.0f\", \$1 * 1000}" /proc/uptime; }
t0=$(ms)
log() { echo "+$(( $(ms) - t0 )) ms $*"; }
r() { i=$1; shift; valkey-cli -h "$PRE$i$SUF" -p 6379 "$@" 2>&1 | tr -d "\r"; }
paused=0
# The EXIT trap unpauses; INT and TERM exit (130) through it, so an
# interrupted run never goes on to SENTINEL FAILOVER with writes unpaused.
trap "[ \$paused = 1 ] && r $P CLIENT UNPAUSE >/dev/null" EXIT
trap "exit 130" INT TERM
out=$(r "$P" CLIENT PAUSE "$PAUSE" WRITE)
[ "$out" = OK ] || { log "FAIL: CLIENT PAUSE: $out"; exit 1; }
paused=1
log "udsf-redis-$P: writes paused (bound $PAUSE ms)"
# Each replica is asked itself: the per-replica offset on the primary only
# moves with each replica ACK, once a second.
m=$(r "$P" INFO replication | sed -n "s/^master_repl_offset://p")
while :; do
  on=0; at=0; i=0
  while [ "$i" -lt "$N" ]; do
    if [ "$i" != "$P" ]; then
      info=$(r "$i" INFO replication)
      if echo "$info" | grep -q "^master_link_status:up"; then
        on=$((on + 1))
        [ "$(echo "$info" | sed -n "s/^master_repl_offset://p")" = "$m" ] && at=$((at + 1))
      fi
    fi
    i=$((i + 1))
  done
  [ "$on" -ge 1 ] && [ "$at" -eq "$on" ] && break
  [ $(( $(ms) - t0 )) -lt "$WAIT" ] || { log "FAIL: replicas not at offset $m ($at of $on); no switch"; exit 1; }
done
log "all $on online replica(s) at offset $m"
[ $(( $(ms) - t0 )) -lt "$PAUSE" ] || { log "FAIL: the pause ended during the replica wait; no switch"; exit 1; }
out=$(valkey-cli -p 26379 SENTINEL FAILOVER udsf 2>&1 | tr -d "\r")
[ "$out" = OK ] || { log "FAIL: SENTINEL FAILOVER: $out; no switch"; exit 1; }
log "SENTINEL FAILOVER udsf sent"
new=""
while [ -z "$new" ]; do
  i=0
  while [ "$i" -lt "$N" ]; do
    if [ "$i" != "$P" ] && [ "$(r "$i" ROLE | head -n 1)" = master ]; then new=$i; fi
    i=$((i + 1))
  done
  [ -n "$new" ] && break
  [ $(( $(ms) - t0 )) -lt "$PAUSE" ] || { log "FAIL: no new primary within the pause; writes resume on udsf-redis-$P"; exit 1; }
done
log "udsf-redis-$new is role master"
# Demote the old primary while it is still paused (Sentinel would do the same
# later), so no write reaches it after the switch. Address: the new primary
# announce address (the ClusterIP of its Service, as the Sentinels know it).
addr=$(r "$new" CONFIG GET replica-announce-ip | sed -n 2p)
[ -n "$addr" ] || addr="$PRE$new$SUF"
out=$(r "$P" REPLICAOF "$addr" 6379)
[ "$out" = OK ] || log "WARN: udsf-redis-$P REPLICAOF: $out"
while [ "$(r "$P" ROLE | head -n 1)" = master ]; do
  [ $(( $(ms) - t0 )) -lt "$PAUSE" ] || { log "FAIL: udsf-redis-$P still role master at the end of the pause; it takes writes again when unpaused and Sentinel demotes it later: not a clean switch"; exit 1; }
done
log "udsf-redis-$P role: $(r "$P" ROLE | head -n 1)"
# -d: keep the writes paused a little longer, so the UDSF sidecars mark the
# old primary DOWN (on-marked-down shutdown-sessions) before any write runs:
# the paused writes on it are dropped unrun and re-sent to the new primary,
# instead of failing READONLY. Bounded by the pause.
if [ "$HOLD" -gt 0 ]; then
  end=$(( $(ms) - t0 + HOLD ))
  [ "$end" -lt "$PAUSE" ] || end=$((PAUSE - 20))
  while [ $(( $(ms) - t0 )) -lt "$end" ]; do :; done
  log "held until +$end ms"
fi
r "$P" CLIENT UNPAUSE >/dev/null
paused=0
log "udsf-redis-$P unpaused"
'
log "timed part in udsf-redis-$o (sentinel): pause $pause_ms ms, replica wait $wait_ms ms, hold $hold_ms ms"
set +e
kubectl -n "$ns" exec "udsf-redis-$o" -c sentinel -- sh -c "$INNER" sh "$p" "$n" "$pause_ms" "$wait_ms" udsf-redis- ".$ns.svc" "$hold_ms"
xrc=$?
set -e
if [ -n "$target" ] && [ "$xrc" = 0 ]; then
  [ "$(rc "$target" ROLE | head -n 1 | tr -d '\r')" = master ] && log "udsf-redis-$target is the primary (-t)" || log "WARN: udsf-redis-$target is not the primary after the switch"
fi
exit $xrc
