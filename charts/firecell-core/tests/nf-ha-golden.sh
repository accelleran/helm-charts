#!/usr/bin/env bash
# Golden check for <nf>.ha.mode (AD-547 / AD-550, templates/_nf-ha.tpl). Needs helm.
#   tests/nf-ha-golden.sh
# (The default render against integration/v6.x-rc-03: tests/ha-placement-golden.sh.)
# 1. Every NF with ha.mode none, off or unquoted off (false) renders exactly as the
#    default values (release.json valuesDigest and generated secrets masked).
# 2. The legacy keys render exactly as the new key: nssf.warmStandby.enabled =
#    nssf.ha.mode warmStandby; nrf.activeActive.enabled = nrf.ha.mode activeActive.
set -euo pipefail
chart="$(cd "$(dirname "$0")/.." && pwd)"
mask() { sed -E 's/[A-Za-z0-9+/=_-]{24,}/X/g; s/renderedAt[^,]*,/renderedAt,/'; }
render() { helm template t "$chart" --namespace firecell-core "$@" | mask; }
rc=0
same() { # name, then: args-a -- args-b
  local name=$1; shift; local a=() b=(); while [ "$1" != "--" ]; do a+=("$1"); shift; done; shift; b=("$@")
  if diff -q <(render "${a[@]}") <(render "${b[@]}") >/dev/null; then echo "SAME  $name"; else echo "DIFF  $name"; rc=1; fi
}
nfs="udm ausf eir nssf nrf udr pcf nef"
none=(--set nssf.enabled=true); off=(--set nssf.enabled=true); boff=(--set nssf.enabled=true)
for nf in $nfs; do none+=(--set "$nf.ha.mode=none"); off+=(--set-string "$nf.ha.mode=off"); boff+=(--set "$nf.ha.mode=false"); done
same "ha.mode none on every NF = default" --set nssf.enabled=true -- "${none[@]}"
same "ha.mode off (string) on every NF = default" --set nssf.enabled=true -- "${off[@]}"
same "ha.mode false (unquoted off) on every NF = default" --set nssf.enabled=true -- "${boff[@]}"
ws=(--set nssf.enabled=true --set udsf.enabled=true)
same "nssf.warmStandby.enabled = nssf.ha.mode warmStandby" "${ws[@]}" --set nssf.warmStandby.enabled=true -- "${ws[@]}" --set nssf.ha.mode=warmStandby
same "nssf.warmStandby.enabled + keys = nssf.ha.mode warmStandby + keys" "${ws[@]}" --set nssf.warmStandby.enabled=true --set nssf.warmStandby.leaseTtlSeconds=10 --set nssf.warmStandby.minReadySeconds=20 -- "${ws[@]}" --set nssf.ha.mode=warmStandby --set nssf.warmStandby.leaseTtlSeconds=10 --set nssf.warmStandby.minReadySeconds=20
aa=(--set udsf.enabled=true --set nrf.activeActive.preview=true --set udsf.casOnConfirmed=true)
same "nrf.activeActive.enabled = nrf.ha.mode activeActive" "${aa[@]}" --set nrf.activeActive.enabled=true -- "${aa[@]}" --set nrf.ha.mode=activeActive
same "nrf.activeActive.replicas 3 = nrf.ha.mode activeActive + nrf.ha.replicas 3" "${aa[@]}" --set nrf.activeActive.enabled=true --set nrf.activeActive.replicas=3 -- "${aa[@]}" --set nrf.ha.mode=activeActive --set nrf.ha.replicas=3
exit $rc
