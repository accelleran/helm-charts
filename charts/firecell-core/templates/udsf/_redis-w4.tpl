{{- /*
W-4a: the UDSF Redis StatefulSet layout (udsf.redis.layout statefulset;
LLD-REDIS-HA v0.3.11 §9.7, W-4 design rev 5, AD-209, AD-222, AD-264).

firecell-5gc.udsfRedisW4 emits the W-4 state as YAML (fromYaml):
  layout, instances, durability, failover, appendfsync, templateRevision.
It is also the content of the udsf-redis-w4-state ConfigMap, which the next
release compares against (one change per release).
*/ -}}
{{- define "firecell-5gc.udsfRedisW4" -}}
{{- $r := .Values.udsf.redis -}}
layout: {{ $r.layout | default "standalone" | toString | quote }}
instances: {{ ternary "1" ($r.instances | toString) (kindIs "invalid" $r.instances) | quote }}
durability: {{ $r.durability | default "a" | toString | quote }}
failover: {{ $r.failover | default false | toString | quote }}
appendfsync: {{ $r.appendfsync | default "always" | toString | quote }}
templateRevision: {{ ternary "1" ($r.templateRevision | toString) (kindIs "invalid" $r.templateRevision) | quote }}
{{- end }}

{{- /*
The backends of the UDSF sidecar in layout statefulset: one per-instance
Service per copy, fully qualified (HAProxy's run-time resolver does not use
the search list). Emits a YAML list.
*/ -}}
{{- define "firecell-5gc.udsfRedisW4Instances" -}}
{{- $n := int (ternary 1 .Values.udsf.redis.instances (kindIs "invalid" .Values.udsf.redis.instances)) -}}
{{- $dom := (.Values.udsf.redis.statefulset | default dict).clusterDomain | default "cluster.local" -}}
{{- range $i := until $n }}
- {{ printf "udsf-redis-%d.%s.svc.%s:6379" $i $.Values.global.namespace $dom | quote }}
{{- end }}
{{- end }}

{{- /*
Fails the render on an invalid W-4 state, or on more than one W-4 change
against the live udsf-redis-w4-state ConfigMap (W-4 §3 validation).
*/ -}}
{{- define "firecell-5gc.udsfRedisW4Validate" -}}
{{- $r := .Values.udsf.redis -}}
{{- $w := include "firecell-5gc.udsfRedisW4" . | fromYaml -}}
{{- if not (has $w.layout (list "standalone" "statefulset")) -}}
{{- fail (printf "udsf.redis.layout %q is unknown: use standalone or statefulset" $w.layout) -}}
{{- end -}}
{{- if eq $w.layout "statefulset" -}}
{{- $mode := $r.mode | default "standalone" -}}
{{- if ne $mode "standalone" -}}
{{- fail (printf "udsf.redis.layout statefulset sets the UDSF client path itself (127.0.0.1 through the sidecar to udsf-redis-<n>); leave udsf.redis.mode at standalone, not %s" $mode) -}}
{{- end -}}
{{- if ($r.persistence | default dict).enabled -}}
{{- fail "udsf.redis.persistence applies to layout standalone only; layout statefulset always keeps an AOF on its own volumes (data-udsf-redis-<n>)" -}}
{{- end -}}
{{- if ($r.auth | default dict).existingSecret -}}
{{- fail "udsf.redis.auth with layout statefulset is not supported yet: the StatefulSet runs without requirepass and ACL users (LLD-REDIS-HA RH-15 comes with W-4b)" -}}
{{- end -}}
{{- if not (semverCompare ">=1.32-0" .Capabilities.KubeVersion.Version) -}}
{{- fail (printf "udsf.redis.layout statefulset needs Kubernetes >= 1.32 (persistentVolumeClaimRetentionPolicy, native sidecars); this cluster is %s" .Capabilities.KubeVersion.Version) -}}
{{- end -}}
{{- if not (has $w.instances (list "1" "3")) -}}
{{- fail (printf "udsf.redis.instances %s: use 1 or 3 (2 copies cannot keep a quorum, LLD-REDIS-HA §3)" $w.instances) -}}
{{- end -}}
{{- if not (has $w.durability (list "a" "b-redis" "b")) -}}
{{- fail (printf "udsf.redis.durability %q is unknown: use a, b-redis or b" $w.durability) -}}
{{- end -}}
{{- if not (has $w.failover (list "true" "false")) -}}
{{- fail (printf "udsf.redis.failover %q: use true or false" $w.failover) -}}
{{- end -}}
{{- if not (has $w.appendfsync (list "always" "everysec")) -}}
{{- fail (printf "udsf.redis.appendfsync %q is unknown: use always or everysec" $w.appendfsync) -}}
{{- end -}}
{{- if not (regexMatch "^[1-9][0-9]{0,5}$" $w.templateRevision) -}}
{{- fail (printf "udsf.redis.templateRevision %s: must be a positive integer" $w.templateRevision) -}}
{{- end -}}
{{- if and (ne $w.durability "a") (ne $w.instances "3") -}}
{{- fail (printf "udsf.redis.durability %s needs udsf.redis.instances 3: min-replicas-to-write 1 refuses every write without a replica" $w.durability) -}}
{{- end -}}
{{- if eq $w.failover "true" -}}
{{- fail "udsf.redis.failover true needs the ha-agent on-mode, which is not in this chart yet (W-4b: LLD-REDIS-HA §9.2 boot and cold-start rules, §8.5 planned moves, RH-T5 tests, risk R-9). Keep failover false; the Sentinel sidecars already run without a monitor line" -}}
{{- end -}}
{{- if and (eq $w.appendfsync "everysec") (ne $w.failover "true") -}}
{{- fail "udsf.redis.appendfsync everysec needs udsf.redis.failover true: without Sentinel failover the primary's AOF is the only durable copy (D-a, LLD-11; RH-6)" -}}
{{- end -}}
{{- if and (eq $w.durability "b") (ne (($r.sentinel | default dict).writeFenceAcknowledged | toString) "true") -}}
{{- fail "udsf.redis.durability b needs udsf.redis.sentinel.writeFenceAcknowledged: true: set it only when the UDSF build runs WAIT after the lease scripts (LLD-REDIS-HA RH-7). The chart sets min-replicas-to-write itself in this layout (RH-2)" -}}
{{- end -}}
{{- range $k, $c := (dict "redis" 1 "sentinel" 1 "haAgent" 1) -}}
{{- $res := index (($r.statefulset | default dict).resources | default dict) $k | default dict -}}
{{- $cpu := $res.cpu | default "" | toString -}}
{{- if not (regexMatch "^[1-9][0-9]*m$" $cpu) -}}
{{- fail (printf "udsf.redis.statefulset.resources.%s.cpu %q: give millicores, such as 500m" $k $cpu) -}}
{{- end -}}
{{- if eq (mod (int (trimSuffix "m" $cpu)) 1000) 0 -}}
{{- fail (printf "udsf.redis.statefulset.resources.%s.cpu %s is a whole number of CPUs: keep it fractional, so the static CPU manager leaves the store in the shared pool (LLD-REDIS-HA §9.6, RH-33)" $k $cpu) -}}
{{- end -}}
{{- if not $res.memory -}}
{{- fail (printf "udsf.redis.statefulset.resources.%s.memory is empty" $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* One change per release (W-4 §3), against the state the last release left. */ -}}
{{- $live := lookup "v1" "ConfigMap" .Values.global.namespace "udsf-redis-w4-state" -}}
{{- if and (not (and $live $live.data)) (eq $w.layout "statefulset") (lookup "apps/v1" "Deployment" .Values.global.namespace "udsf-redis") (ne $w.instances "1") -}}
{{- fail "udsf.redis: the cut-over from the standalone Redis to layout statefulset is its own release with instances 1 and durability a (LLD-REDIS-HA §8.9); scale up in the next release" -}}
{{- end -}}
{{- if and $live $live.data -}}
{{- $prev := $live.data -}}
{{- if and (eq (index $prev "layout" | default "") "statefulset") (eq $w.layout "standalone") -}}
{{- fail "udsf.redis.layout statefulset -> standalone is not a W-4 step: the standalone Redis would start empty and every UDSF record and lease would be lost. Stay on layout statefulset (instances 1, durability a is the non-HA state)" -}}
{{- end -}}
{{- $changed := list -}}
{{- range $k := list "layout" "instances" "durability" "failover" "appendfsync" "templateRevision" -}}
{{- if ne (index $prev $k | default "" | toString) (index $w $k | toString) -}}
{{- $changed = append $changed $k -}}
{{- end -}}
{{- end -}}
{{- if gt (len $changed) 1 -}}
{{- fail (printf "udsf.redis: this release changes %s; W-4 allows one of layout, instances, durability, failover, appendfsync and templateRevision per release (LLD-REDIS-HA §9.7, W-4 §3). Split it into one release per step" (join ", " $changed)) -}}
{{- end -}}
{{- $steps := dict "a" 0 "b-redis" 1 "b" 2 -}}
{{- $pd := index $prev "durability" | default "a" -}}
{{- if and (hasKey $steps $pd) (hasKey $steps $w.durability) -}}
{{- $d := sub (int (index $steps $w.durability)) (int (index $steps $pd)) -}}
{{- if or (gt $d 1) (lt $d -1) -}}
{{- fail (printf "udsf.redis.durability %s -> %s skips a step: go through b-redis (W-4 R2-L1)" $pd $w.durability) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end }}

{{- /* Guaranteed container resources from one value (request = limit). Param: dict cpu memory. */ -}}
{{- define "firecell-5gc.udsfRedisW4Res" -}}
requests:
  cpu: {{ .cpu }}
  memory: {{ .memory }}
limits:
  cpu: {{ .cpu }}
  memory: {{ .memory }}
{{- end }}

{{- /* Env of the udsf-redis containers. Param: udsf.redis.statefulset. */ -}}
{{- define "firecell-5gc.udsfRedisStsEnv" -}}
- name: POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: POD_NAMESPACE
  valueFrom:
    fieldRef:
      fieldPath: metadata.namespace
- name: CLUSTER_DOMAIN
  value: {{ .clusterDomain | default "cluster.local" | quote }}
{{- end }}

{{- /* Mounts of the udsf-redis containers. */ -}}
{{- define "firecell-5gc.udsfRedisStsMounts" -}}
- name: data
  mountPath: /data
- name: ha-run
  mountPath: /ha-run
- name: agent
  mountPath: /ha
- name: seed
  mountPath: /seed
- name: knobs
  mountPath: /knobs
{{- end }}
