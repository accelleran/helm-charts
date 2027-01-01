{{- /*
W-4a: the UDSF Redis StatefulSet layout (udsf.redis.layout statefulset;
LLD-REDIS-HA v0.3.11 §9.7, W-4 design rev 5, AD-209, AD-222, AD-264).

firecell-5gc.udsfRedisW4 emits the W-4 state as YAML (fromYaml):
  layout, instances, durability, failover, appendfsync, templateRevision,
  and replDisklessSyncDelay only when udsf.redis.replDisklessSyncDelay is set
  (LIM-153; unset: the key is absent and nothing changes), and
  latencyMonitorThresholdMs only when udsf.redis.latencyMonitorThresholdMs is
  set (LIM-265; the same rule), and replicaPriority only when
  udsf.redis.replicaPriority is set (LIM-265 placement, D-87 addendum 2; the
  same rule): the list as given, comma-joined, and only when the live state
  shows layout statefulset with the same instances (the hook then reaches
  every copy). It is not counted in the one change per release.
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
{{- if not (kindIs "invalid" $r.replDisklessSyncDelay) }}
{{- $d := include "firecell-5gc.wholeNumber" $r.replDisklessSyncDelay }}
{{- if or (eq $d "") (lt (int64 (default "-1" $d)) 0) }}
{{- fail (printf "udsf.redis.replDisklessSyncDelay is %v: use a whole number of seconds, 0 or more (Valkey repl-diskless-sync-delay)" $r.replDisklessSyncDelay) }}
{{- end }}
replDisklessSyncDelay: {{ $d | quote }}
{{- end }}
{{- if not (kindIs "invalid" $r.latencyMonitorThresholdMs) }}
{{- $l := include "firecell-5gc.wholeNumber" $r.latencyMonitorThresholdMs }}
{{- if or (eq $l "") (lt (int64 (default "-1" $l)) 0) }}
{{- fail (printf "udsf.redis.latencyMonitorThresholdMs is %v: use a whole number of milliseconds, 0 (off) or more (Valkey latency-monitor-threshold)" $r.latencyMonitorThresholdMs) }}
{{- end }}
latencyMonitorThresholdMs: {{ $l | quote }}
{{- end }}
{{- if not (kindIs "invalid" $r.replicaPriority) }}
{{- if not (kindIs "slice" $r.replicaPriority) }}
{{- fail (printf "udsf.redis.replicaPriority is %v: use a list of whole numbers 1..1000, one per copy by ordinal (udsf-redis-0 first)" $r.replicaPriority) }}
{{- end }}
{{- if eq (len $r.replicaPriority) 0 }}
{{- fail "udsf.redis.replicaPriority is an empty list: leave it unset, or give one whole number 1..1000 per copy" }}
{{- end }}
{{- $ps := list }}
{{- range $i, $v := $r.replicaPriority }}
{{- $p := include "firecell-5gc.wholeNumber" $v }}
{{- if or (eq $p "") (lt (int64 (default "0" $p)) 1) (gt (int64 (default "0" $p)) 1000) }}
{{- fail (printf "udsf.redis.replicaPriority[%d] is %v: use a whole number 1..1000 (0 would make the copy never promoted)" $i $v) }}
{{- end }}
{{- $ps = append $ps $p }}
{{- end }}
{{- /* Recorded only when the live state shows layout statefulset with the
       instances this release asks for: the converge hook (the only thing that
       applies it) then reaches every copy. Otherwise (a first StatefulSet
       release, an instances change) it is left out, and the first release
       after that applies it. Not a W-4 step: it is not counted in the one
       change per release (a CONFIG SET of replica-priority moves no data). */}}
{{- $lv := lookup "v1" "ConfigMap" .Values.global.namespace "udsf-redis-w4-state" }}
{{- $wantN := ternary "1" ($r.instances | toString) (kindIs "invalid" $r.instances) }}
{{- if and $lv $lv.data (eq (index $lv.data "layout" | default "") "statefulset") (eq (index $lv.data "instances" | default "" | toString) $wantN) }}
replicaPriority: {{ join "," $ps | quote }}
{{- end }}
{{- end }}
{{- end }}

{{- /*
Sentinel settings of the stage-0 on-mode (AD-549, LLD-REDIS-HA §8.5
values): quorum 2 of 3, down-after-milliseconds 2000, failover-timeout
10000, parallel-syncs 1. Used by the U5 hook and the agent's re-add.
*/ -}}
{{- define "firecell-5gc.udsfRedisSentinelSettings" -}}
quorum: 2
downAfterMs: 2000
failoverTimeoutMs: 10000
parallelSyncs: 1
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
{{- if not (has $w.templateRevision (list "1" "2")) -}}
{{- fail (printf "udsf.redis.templateRevision %s: this chart has agent revisions 1 (off-mode only) and 2 (stage 0 of the on-mode)" $w.templateRevision) -}}
{{- end -}}
{{- if eq $w.failover "true" -}}
{{- /* U5 (W-4 sentinel on) with the stage-0 agent (AD-549 U-2). */ -}}
{{- if ne $w.templateRevision "2" -}}
{{- fail "udsf.redis.failover true needs udsf.redis.templateRevision 2 (the stage-0 agent: Sentinel rules, announce addresses) on every copy: set it at U1, or as its own release (U4b, a planned Redis roll) before U5" -}}
{{- end -}}
{{- if ne $w.instances "3" -}}
{{- fail "udsf.redis.failover true needs udsf.redis.instances 3: quorum 2 of 3 Sentinels, and a promoted copy keeps one replica for min-replicas-to-write 1" -}}
{{- end -}}
{{- if ne $w.durability "b" -}}
{{- fail (printf "udsf.redis.failover true needs udsf.redis.durability b (min-replicas-to-write 1 and the UDSF WAIT fence, LLD-REDIS-HA §3, RH-7), not %s: U5 comes after U4, and on the way down D2 (failover false) comes before durability b-redis" $w.durability) -}}
{{- end -}}
{{- if and .Release.IsInstall (not (lookup "v1" "ConfigMap" .Values.global.namespace "udsf-redis-w4-state")) -}}
{{- fail "udsf.redis.failover true is the W-4 step U5: it needs a running layout statefulset at U4 (the pre-upgrade hook adds the Sentinel monitors). A new install starts at U1 (failover false)" -}}
{{- end -}}
{{- end -}}
{{- $force := ($r.coldStart | default dict).force -}}
{{- if not (kindIs "invalid" $force) -}}
{{- if ne $w.templateRevision "2" -}}
{{- fail "udsf.redis.coldStart.force is read by the agent of templateRevision 2 only" -}}
{{- end -}}
{{- if not (regexMatch "^[0-9]+$" (toString $force)) -}}
{{- fail (printf "udsf.redis.coldStart.force %v: the ordinal (0, 1 or 2) of the copy that starts as primary, or unset" $force) -}}
{{- end -}}
{{- if ge (int $force) (int $w.instances) -}}
{{- fail (printf "udsf.redis.coldStart.force %v: no such copy (udsf.redis.instances %s)" $force $w.instances) -}}
{{- end -}}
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
{{- range $k := list "layout" "instances" "durability" "failover" "appendfsync" "templateRevision" "replDisklessSyncDelay" "latencyMonitorThresholdMs" -}}
{{- if ne (index $prev $k | default "" | toString) (index $w $k | default "" | toString) -}}
{{- $changed = append $changed $k -}}
{{- end -}}
{{- end -}}
{{- if gt (len $changed) 1 -}}
{{- fail (printf "udsf.redis: this release changes %s; W-4 allows one of layout, instances, durability, failover, appendfsync, templateRevision, replDisklessSyncDelay and latencyMonitorThresholdMs per release (LLD-REDIS-HA §9.7, W-4 §3). Split it into one release per step" (join ", " $changed)) -}}
{{- end -}}
{{- $steps := dict "a" 0 "b-redis" 1 "b" 2 -}}
{{- $pd := index $prev "durability" | default "a" -}}
{{- if and (hasKey $steps $pd) (hasKey $steps $w.durability) -}}
{{- $d := sub (int (index $steps $w.durability)) (int (index $steps $pd)) -}}
{{- if or (gt $d 1) (lt $d -1) -}}
{{- fail (printf "udsf.redis.durability %s -> %s skips a step: go through b-redis (W-4 R2-L1)" $pd $w.durability) -}}
{{- end -}}
{{- end -}}
{{- if and (eq $w.layout "statefulset") (eq (len $changed) 1) (has (first $changed) (list "instances" "durability" "failover" "appendfsync")) -}}
{{- include "firecell-5gc.udsfRedisW4StepGuards" (dict "root" . "step" (first $changed) "prev" $prev "w" $w) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{- /*
Checks of a W-4 step release (instances, durability, failover or appendfsync
changes) against the live cluster; nothing without a live object (helm
template, a new install). Param: dict root, step, prev (live state), w (new).
1. No pod-template roll inside a step (LLD-REDIS-HA §9.7 item 2): the step
   is refused while the live StatefulSet's firecell.io/pod-template-sha256
   differs from this release's pod template (placement, priority, image,
   resources, pull secrets, or another chart's template). The template change
   goes first as its own release, with the W-4 keys as live.
2. With a live StatefulSet, an instances raise needs as many nodes the copies can be scheduled on
   (required one copy per node): nodes not cordoned, carrying every label of
   the pod's nodeSelector, with every NoSchedule/NoExecute taint tolerated by
   the pod's tolerations. affinity.nodeAffinity is not evaluated (it can only
   remove nodes, so the count never refuses a release that would schedule).
*/ -}}
{{- define "firecell-5gc.udsfRedisW4StepGuards" -}}
{{- $root := .root -}}
{{- $ns := $root.Values.global.namespace -}}
{{- $ptText := include "firecell-5gc.udsfRedisPodTemplate" $root -}}
{{- $sts := lookup "apps/v1" "StatefulSet" $ns "udsf-redis" | default dict -}}
{{- $liveSha := dig "metadata" "annotations" "firecell.io/pod-template-sha256" "" $sts -}}
{{- if and $liveSha (ne $liveSha ($ptText | sha256sum)) -}}
{{- fail (printf "udsf.redis: this release is the W-4 step %s and also changes the udsf-redis pod template (placement, priority, image, resources, pull secrets or this chart's template: a roll of every copy). Release the pod-template change on its own first, with layout, instances, durability, failover, appendfsync and templateRevision as live, then the step (LLD-REDIS-HA §9.7)" .step) -}}
{{- end -}}
{{- if and $sts (eq .step "instances") (gt (int .w.instances) (int (index .prev "instances" | default "1"))) -}}
{{- $items := (lookup "v1" "Node" "" "" | default dict).items | default list -}}
{{- if $items -}}
{{- $spec := (fromYaml $ptText).spec | default dict -}}
{{- $tols := $spec.tolerations | default list -}}
{{- $sel := $spec.nodeSelector | default dict -}}
{{- $fit := 0 -}}
{{- $out := list -}}
{{- range $n := $items -}}
{{- $md := $n.metadata | default dict -}}
{{- $nspec := $n.spec | default dict -}}
{{- $labels := $md.labels | default dict -}}
{{- $why := "" -}}
{{- if $nspec.unschedulable -}}
{{- $why = "cordoned" -}}
{{- end -}}
{{- range $k, $v := $sel -}}
{{- if and (not $why) (or (not (hasKey $labels $k)) (ne (get $labels $k | toString) ($v | toString))) -}}
{{- $why = printf "no label %s=%v (nodeSelector)" $k $v -}}
{{- end -}}
{{- end -}}
{{- range $t := $nspec.taints | default list -}}
{{- if and (not $why) (has ($t.effect | default "") (list "NoSchedule" "NoExecute")) -}}
{{- $ok := false -}}
{{- range $tol := $tols -}}
{{- $op := $tol.operator | default "Equal" -}}
{{- $keyOk := or (eq ($tol.key | default "") ($t.key | default "")) (and (not $tol.key) (eq $op "Exists")) -}}
{{- $valOk := or (eq $op "Exists") (eq ($tol.value | default "" | toString) ($t.value | default "" | toString)) -}}
{{- $effOk := or (not $tol.effect) (eq ($tol.effect | default "") $t.effect) -}}
{{- if and $keyOk $valOk $effOk -}}
{{- $ok = true -}}
{{- end -}}
{{- end -}}
{{- if not $ok -}}
{{- $why = printf "taint %s=%s:%s not tolerated (udsf.redis.tolerations)" $t.key ($t.value | default "") $t.effect -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $why -}}
{{- $out = append $out (printf "%s: %s" ($md.name | default "?") $why) -}}
{{- else -}}
{{- $fit = add1 $fit -}}
{{- end -}}
{{- end -}}
{{- if lt (int $fit) (int .w.instances) -}}
{{- fail (printf "udsf.redis.instances %s needs %s nodes the copies can run on (one copy per node), this cluster has %d; left out: %s. Fix the placement in its own release first (examples/fc-ha-store/u1-statefulset.yaml), then scale" .w.instances .w.instances $fit (join "; " $out)) -}}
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
