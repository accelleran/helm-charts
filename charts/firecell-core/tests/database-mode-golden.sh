#!/usr/bin/env bash
# Golden check for database.mode (AD-548). Needs helm and git.
#   tests/database-mode-golden.sh [BASE_REF]   (default origin/integration/v6.x-rc-03)
# 1. With the default values, every examples/*.yaml and ci/*.yaml, and with mysql.enabled
#    false (a site database, the old way): the render of this tree equals the render of
#    BASE_REF (generated secrets, keys, digests and the render time masked); also with the
#    EIR on and a DB host and port override.
# 2. database.mode single renders exactly as the default; database.mode external with
#    mysql.enabled false exactly as mysql.enabled false alone.
# 3. examples/values-fc-ha-pxc.yaml (mode pxc) renders.
set -euo pipefail
chart="$(cd "$(dirname "$0")/.." && pwd)"
base_ref="${1:-origin/integration/v6.x-rc-03}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mask() { sed -E 's/[A-Za-z0-9+/=_-]{24,}/X/g; s/renderedAt[^,]*,/renderedAt,/'; }
# The operator API is offered so that mode pxc renders (an older base ignores it).
render() { helm template t "$1" --namespace firecell-core --api-versions pxc.percona.com/v1/PerconaXtraDBCluster "${@:2}" | mask; }
top="$(git -C "$chart" rev-parse --show-toplevel)"
rel="${chart#"$top"/}"
mkdir -p "$tmp/base"
git -C "$top" archive "$base_ref" "$rel" | tar -x -C "$tmp/base"
bchart="$tmp/base/$rel"
rc=0
same() { # name, then the two renders
  if [ "$2" = "$3" ]; then echo "SAME  $1"; else echo "DIFF  $1"; diff <(echo "$2") <(echo "$3") | head -20 || true; rc=1; fi
}
for vf in "" "$chart"/examples/*.yaml "$chart"/ci/*.yaml; do
  args=(); name=default
  if [ -n "$vf" ]; then args=(-f "$vf"); name="$(basename "$vf")"; fi
  if [ -n "$vf" ] && [ ! -e "$bchart/${vf#"$chart"/}" ]; then echo "SKIP  $name (not in $base_ref)"; continue; fi
  # A pxc example follows the pxc templates; it is checked to render (step 3), not to equal the base.
  if [ -n "$vf" ] && grep -qE '^[[:space:]]+mode:[[:space:]]*pxc' "$vf"; then echo "SKIP  $name (database.mode pxc)"; continue; fi
  same "$name" "$(render "$bchart" "${args[@]}")" "$(render "$chart" "${args[@]}")"
done
same "mysql.enabled false" "$(render "$bchart" --set mysql.enabled=false)" "$(render "$chart" --set mysql.enabled=false)"
# The DB host and port helpers (firecell-5gc.dbHost / dbPort) render the old values.
for sets in "eir.enabled=true" "eir.enabled=true,coreConfig.database.host=db.example,coreConfig.database.port=3307"; do
  same "$sets" "$(render "$bchart" --set "$sets")" "$(render "$chart" --set "$sets")"
done
# The values digest in the release-info ConfigMap differs with a key set; it is masked.
same "database.mode single = default" "$(render "$chart")" "$(render "$chart" --set database.mode=single)"
same "database.mode external = mysql.enabled false" \
  "$(render "$chart" --set mysql.enabled=false)" "$(render "$chart" --set mysql.enabled=false --set database.mode=external)"
if render "$chart" -f "$chart/examples/values-fc-ha-pxc.yaml" >/dev/null; then echo "OK    values-fc-ha-pxc.yaml renders"; else echo "FAIL  values-fc-ha-pxc.yaml"; rc=1; fi
exit $rc
