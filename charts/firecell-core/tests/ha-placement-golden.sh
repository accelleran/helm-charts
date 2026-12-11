#!/usr/bin/env bash
# Golden check for the ha.placement / ha.nodeLoss keys (AD-547, N1-C1). Needs helm and git.
#   tests/ha-placement-golden.sh [BASE_REF]   (default origin/integration/v6.x-rc-03)
# 1. With the default values, every examples/*.yaml and ci/*.yaml: the render of this tree
#    equals the render of BASE_REF (generated secrets, keys and the render time masked).
# 2. With ha.placement.mode spread (and the 2 UDSF replicas it needs) and every ha.nodeLoss
#    class set: MySQL and the UDSF Redis (standalone and StatefulSet layouts) render
#    exactly as without them.
# 3. See the last block.
set -euo pipefail
chart="$(cd "$(dirname "$0")/.." && pwd)"
base_ref="${1:-origin/integration/v6.x-rc-03}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mask() { sed -E 's/[A-Za-z0-9+/=_-]{24,}/X/g; s/renderedAt[^,]*,/renderedAt,/'; }
render() { helm template t "$1" --namespace firecell-core "${@:2}" | mask; }
top="$(git -C "$chart" rev-parse --show-toplevel)"
rel="${chart#"$top"/}"
mkdir -p "$tmp/base"
git -C "$top" archive "$base_ref" "$rel" | tar -x -C "$tmp/base"
bchart="$tmp/base/$rel"
rc=0
for vf in "" "$chart"/examples/*.yaml "$chart"/ci/*.yaml; do
  args=(); name=default
  if [ -n "$vf" ]; then args=(-f "$vf"); name="$(basename "$vf")"; fi
  # An example added after BASE_REF has no base render to compare with.
  if [ -n "$vf" ] && [ ! -e "$bchart/${vf#"$chart"/}" ]; then echo "SKIP  $name (not in $base_ref)"; continue; fi
  if diff -q <(render "$bchart" "${args[@]}") <(render "$chart" "${args[@]}") >/dev/null; then
    echo "SAME  $name"
  else
    echo "DIFF  $name"; rc=1
  fi
done
spread=(--set ha.placement.mode=spread --set ha.nodeLoss.tolerationSeconds.fenced=30
        --set ha.nodeLoss.tolerationSeconds.stateless=10 --set ha.nodeLoss.tolerationSeconds.nodeBound=never
        --set udsf.replicas=2 --set udsf.cmInRedis=true)
for layout in "" "$chart/examples/values-redis-w4-u1.yaml"; do
  largs=(--set udsf.enabled=true); [ -n "$layout" ] && largs+=(-f "$layout")
  for t in templates/mysql/statefulset.yaml templates/udsf/redis-deployment.yaml templates/udsf/redis-statefulset.yaml; do
    a="$(render "$chart" "${largs[@]}" -s "$t" 2>/dev/null || true)"
    b="$(render "$chart" "${largs[@]}" "${spread[@]}" -s "$t" 2>/dev/null || true)"
    [ -z "$a" ] && continue
    if [ "$a" = "$b" ]; then echo "SAME  spread $t ${layout:+(statefulset layout)}"; else echo "DIFF  spread $t"; rc=1; fi
  done
done
# 3. examples/values-ha-spread.yaml (placement, node-loss classes and dnsConfig) leaves MySQL
#    and the UDSF Redis exactly as the default values render them.
for t in templates/mysql/statefulset.yaml templates/udsf/redis-deployment.yaml; do
  a="$(render "$chart" --set udsf.enabled=true -s "$t")"
  b="$(render "$chart" --set udsf.enabled=true -f "$chart/examples/values-ha-spread.yaml" -s "$t")"
  if [ "$a" = "$b" ]; then echo "SAME  values-ha-spread.yaml $t"; else echo "DIFF  values-ha-spread.yaml $t"; rc=1; fi
done
exit $rc
