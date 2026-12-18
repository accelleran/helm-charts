{{- /*
udsf.store.mode: the UE/session store strategy as one profile name (AD-547 design
rule; LLD-REDIS-HA §9.5 keys). The profile maps onto the existing low-level keys
and does not replace them: it names the values those keys must have, and the
render fails on any key that disagrees, naming both. The W-4 keys stay the
per-release step machinery, so a profile never jumps a step: set the profile at
the release where the low-level keys reach it (sentinel: U5), and leave it unset
during the climb.

  (unset)    the low-level keys alone decide (default, today's render).
  single     one data copy: layout standalone with mode standalone (today), or
             layout statefulset with instances 1, durability a, failover false
             (the one-node site class, D-a).
  sentinel   three copies with Sentinel failover: layout statefulset,
             instances 3, durability b, failover true, templateRevision 2,
             udsf.replicas 2 or more (and so cmInRedis true).
  external   Redis outside this chart: layout standalone with mode external
             (one master-only host; no WAIT env, so not lease-safe on a
             replicated set) or mode sentinel-sidecar (an external Sentinel set).
  cluster    reserved (Redis/Valkey Cluster needs hash tags on every multi-key
             script and a cluster client in the UDSF); refused.
*/ -}}
{{- define "firecell-5gc.udsfStoreModeValidate" -}}
{{- $mode := (.Values.udsf.store | default dict).mode | default "" | toString -}}
{{- if $mode -}}
{{- $r := .Values.udsf.redis -}}
{{- $w := include "firecell-5gc.udsfRedisW4" . | fromYaml -}}
{{- $cm := $r.mode | default "standalone" | toString -}}
{{- $reps := ternary "1" (toString .Values.udsf.replicas) (kindIs "invalid" .Values.udsf.replicas) -}}
{{- $bad := list -}}
{{- if eq $mode "single" -}}
{{- if eq $w.layout "standalone" -}}
{{- if ne $cm "standalone" -}}
{{- $bad = append $bad (printf "udsf.redis.mode %s (needs standalone)" $cm) -}}
{{- end -}}
{{- else -}}
{{- range $k, $v := dict "instances" "1" "durability" "a" "failover" "false" -}}
{{- if ne (index $w $k) $v -}}
{{- $bad = append $bad (printf "udsf.redis.%s %s (needs %s)" $k (index $w $k) $v) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- else if eq $mode "sentinel" -}}
{{- range $k, $v := dict "layout" "statefulset" "instances" "3" "durability" "b" "failover" "true" "templateRevision" "2" -}}
{{- if ne (index $w $k) $v -}}
{{- $bad = append $bad (printf "udsf.redis.%s %s (needs %s)" $k (index $w $k) $v) -}}
{{- end -}}
{{- end -}}
{{- if not (regexMatch "^[2-8]$" $reps) -}}
{{- $bad = append $bad (printf "udsf.replicas %s (needs 2 or more: one UDSF per core node)" $reps) -}}
{{- end -}}
{{- if not .Values.udsf.cmInRedis -}}
{{- $bad = append $bad "udsf.cmInRedis false (needs true: the UDSF replicas share the CM overlay)" -}}
{{- end -}}
{{- else if eq $mode "external" -}}
{{- if ne $w.layout "standalone" -}}
{{- $bad = append $bad (printf "udsf.redis.layout %s (needs standalone: the Redis is outside this chart)" $w.layout) -}}
{{- end -}}
{{- if not (has $cm (list "external" "sentinel-sidecar")) -}}
{{- $bad = append $bad (printf "udsf.redis.mode %s (needs external or sentinel-sidecar)" $cm) -}}
{{- end -}}
{{- else if eq $mode "cluster" -}}
{{- fail "udsf.store.mode cluster is reserved and not built: Redis/Valkey Cluster needs hash tags on every multi-key UDSF script and a cluster client in the UDSF; use single, sentinel or external" -}}
{{- else -}}
{{- fail (printf "udsf.store.mode %q is unknown: use single, sentinel or external (or leave it unset)" $mode) -}}
{{- end -}}
{{- if $bad -}}
{{- fail (printf "udsf.store.mode %s conflicts with %s. The profile does not set these keys; set them (or unset udsf.store.mode while a W-4 step climb is in progress)" $mode (join ", " $bad)) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{- /* "true" when the udsf-redis NetworkPolicy renders: network policies on, the UDSF on,
       an in-chart Redis (mode standalone or layout statefulset) and
       udsf.redis.networkPolicy.enabled. */ -}}
{{- define "firecell-5gc.udsfRedisPolicyOn" -}}
{{- $r := .Values.udsf.redis -}}
{{- $inChart := or (eq ($r.mode | default "standalone") "standalone") (eq ($r.layout | default "standalone") "statefulset") -}}
{{- if and .Values.networkPolicies.enabled .Values.udsf.enabled $inChart ($r.networkPolicy | default dict).enabled -}}
true
{{- end -}}
{{- end }}
