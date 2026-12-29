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
#   3. waits until every online replica reports the primary's
#      master_repl_offset (aborts and unpauses after -w ms);
#   4. SENTINEL FAILOVER udsf: any replica Sentinel picks now has every
#      acknowledged write, and the old primary resyncs partially;
#   5. waits until another copy is role master and the old primary is a
#      replica (Sentinel reconfigures it), both within the pause;
#   6. CLIENT UNPAUSE on the old primary.
# The pause is the one the Valkey docs give for a manual failover: WRITE mode
# "allows reconfiguring the old primary without risking accepting writes
# after the failover" (valkey.io/commands/client-pause). The Valkey FAILOVER
# command is not used: its page describes it as similar to Sentinel's
# failover, not as something to run under Sentinel.
# The write gap is the pause until the UDSF sidecars' HAProxy sees the new
# primary (up to 2 x udsf.redis.sentinel.sidecar.checkInterval for the old one to go
# DOWN); udsf.redis.replDisklessSyncDelay 0 (LIM-153) keeps a full sync from
# adding the Valkey default 5 s. Measure it against the lease budgets (n2f
# role lease about 1.15 s worst phase, AMF seat 3.65 s, SMF 4 s).
#
# Not covered: an unplanned primary loss. Replication is asynchronous;
# min-replicas-max-lag 2 bounds what a promoted replica can miss (LIM-154,
# limitation).
#
# Usage: udsf-redis-switch.sh [-n NAMESPACE] [-p PAUSE_MS] [-w WAIT_MS] [-y]
#   -n  namespace (default firecell-core)
#   -p  CLIENT PAUSE length in ms (default 3000); it also bounds step 5
#   -w  how long step 3 waits for the replicas, in ms (default 1000)
#   -y  do it (without -y: steps 1 and the replica offsets only, no change)
# Needs kubectl access to the namespace (exec into udsf-redis-<n>).
set -euo pipefail

ns=firecell-core
pause_ms=3000
wait_ms=1000
doit=0
while getopts "n:p:w:yh" o; do
  case "$o" in
    n) ns="$OPTARG" ;;
    p) pause_ms="$OPTARG" ;;
    w) wait_ms="$OPTARG" ;;
    y) doit=1 ;;
    *) sed -n '2,35p' "$0"; exit 2 ;;
  esac
done
case "$pause_ms$wait_ms" in *[!0-9]*) echo "-p and -w take whole milliseconds" >&2; exit 2 ;; esac

log() { echo "$(date -u +%H:%M:%S.%3N) $*"; }
die() { log "FAIL: $*"; exit 1; }
# rc <ordinal> <args...>: valkey-cli on that copy's Redis
rc() { local i="$1"; shift; kubectl -n "$ns" exec "udsf-redis-$i" -c redis -- valkey-cli -p 6379 "$@"; }
# sc <ordinal> <args...>: valkey-cli on that copy's Sentinel
sc() { local i="$1"; shift; kubectl -n "$ns" exec "udsf-redis-$i" -c sentinel -- valkey-cli -p 26379 "$@"; }
now_ms() { date +%s%3N; }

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
log "udsf-redis-$p: master_repl_offset $m, $on online replica(s), $at at that offset"
[ "$on" -ge 1 ] || die "the primary has no online replica"
if [ "$doit" != 1 ]; then
  log "dry run (no -y): nothing changed"
  exit 0
fi

# 2. pause the primary's writes
r="$(rc "$p" CLIENT PAUSE "$pause_ms" WRITE | tr -d '\r')"
[ "$r" = OK ] || die "CLIENT PAUSE: $r"
t0="$(now_ms)"
unpause() { rc "$p" CLIENT UNPAUSE >/dev/null 2>&1 || true; }
trap 'unpause' EXIT
log "udsf-redis-$p: writes paused for up to ${pause_ms} ms"

# 3. every online replica at the primary's offset
while :; do
  read -r m on at <<<"$(offsets "$p")"
  [ "$on" -ge 1 ] && [ "$at" -eq "$on" ] && break
  [ $(( $(now_ms) - t0 )) -lt "$wait_ms" ] || die "replicas not at offset $m after ${wait_ms} ms ($at of $on): unpaused, no switch"
done
log "all $on online replica(s) at offset $m after $(( $(now_ms) - t0 )) ms"

# 4. the switch
r="$(sc "$o" SENTINEL FAILOVER udsf | tr -d '\r')"
[ "$r" = OK ] || die "SENTINEL FAILOVER: $r (unpaused)"
log "SENTINEL FAILOVER udsf sent"

# 5. another copy is the primary
newp=""
while [ -z "$newp" ]; do
  for i in $(seq 0 $((n - 1))); do
    [ "$i" = "$p" ] && continue
    [ "$(rc "$i" ROLE | head -n 1 | tr -d '\r')" = master ] && newp="$i" && break
  done
  [ -n "$newp" ] && break
  [ $(( $(now_ms) - t0 )) -lt "$pause_ms" ] || die "no new primary within the ${pause_ms} ms pause: writes resume on udsf-redis-$p; check Sentinel"
done
log "udsf-redis-$newp is role master after $(( $(now_ms) - t0 )) ms"
# the old primary is reconfigured while still paused, so it takes no write
# after the switch
while [ "$(rc "$p" ROLE | head -n 1 | tr -d '\r')" = master ]; do
  if [ $(( $(now_ms) - t0 )) -ge "$pause_ms" ]; then
    log "WARN: udsf-redis-$p still role master at the end of the pause; Sentinel reconfigures it later"
    break
  fi
done

# 6. unpause (trap) and report
unpause
trap - EXIT
log "udsf-redis-$p unpaused; old primary role: $(rc "$p" ROLE | head -n 1 | tr -d '\r')"
