#!/usr/bin/env bash
# CHART-BUMP-ROLL-F1: a chart version bump alone must not change any pod
# template checksum (it restarted every NF, both UPFs included), while a
# change of the configuration data still must.
# Renders the chart three times (helm template only, no cluster):
#   A  as is
#   B  Chart.yaml version and global.pkgVersion changed (nothing else)
#   C  a config data change (smf.hostNetwork=true adds a ConfigMap key)
# and, with two hostNetwork UPFs, a data change in the second UPF's ConfigMap,
# and compares every checksum/* pod annotation. checksum/eir-config is left
# out: the EIR Secret holds a token generated per render when no live Secret
# exists (lookup is empty in helm template), so it differs between any two
# renders, before this change too.
# Usage: tests/checksum_chart_bump.sh [chart dir] (default: the chart of this file)
set -euo pipefail
CHART=${1:-$(cd "$(dirname "$0")/.." && pwd)}
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
cp -r "$CHART" "$TMP/a"
cp -r "$CHART" "$TMP/b"
sed -i -E 's/^version: .*/version: 99.0.0-chart-bump-test/' "$TMP/b/Chart.yaml"
sums() { grep -oE 'checksum/[a-z-]+: [0-9a-f]{64}' | grep -v '^checksum/eir-config:' | sort | uniq -c; }
helm template t "$TMP/a" | sums > "$TMP/A"
helm template t "$TMP/b" --set global.pkgVersion=chart-bump-test | sums > "$TMP/B"
helm template t "$TMP/a" --set smf.hostNetwork=true | sums > "$TMP/C"
fail=0
if [ ! -s "$TMP/A" ]; then echo "FAIL: no checksum annotation rendered"; fail=1; fi
if diff "$TMP/A" "$TMP/B" > "$TMP/AB"; then
  echo "PASS: chart version + pkgVersion bump keeps all $(wc -l < "$TMP/A") checksum lines"
else
  echo "FAIL: a chart version bump changes checksums:"; cat "$TMP/AB"; fail=1
fi
if grep 'checksum/config:' "$TMP/A" | cmp -s - <(grep 'checksum/config:' "$TMP/C"); then
  echo "FAIL: a ConfigMap data change does not change checksum/config"; fail=1
else
  echo "PASS: a ConfigMap data change changes checksum/config"
fi
# A data change in the second of two hostNetwork UPF ConfigMaps (one YAML
# document each) must move checksum/oai-upf-hostnet: the hash covers every
# document, not only the first.
V2="$CHART/tests/values/upf-two-hostnet-nonha.yaml"
hn() { helm template t "$TMP/a" -f "$V2" "$@" -s templates/upf/deployment-oai.yaml | grep -oE 'checksum/oai-upf-hostnet: [0-9a-f]{64}' | sort -u; }
H1=$(hn)
H2=$(hn --set 'upf.instances[1].suffix=-b' --set 'upf.instances[1].enableSnat=false' --set 'upf.instances[0].suffix=-a' --set 'upf.instances[0].enableSnat=true')
if [ -z "$H1" ] || [ "$H1" = "$H2" ]; then
  echo "FAIL: a data change in the second UPF ConfigMap does not change checksum/oai-upf-hostnet"; fail=1
else
  echo "PASS: a data change in the second UPF ConfigMap changes checksum/oai-upf-hostnet"
fi
exit $fail
