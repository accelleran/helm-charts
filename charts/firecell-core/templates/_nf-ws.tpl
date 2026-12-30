{{/*
Writer-lease warm standby of the SBI NFs with per-process state (UDR, PCF, NEF; AD-550
D-N4-1): <nf>.ha.mode warmStandby (templates/_nf-ha.tpl). Two replicas on two servers;
the one that holds the UDSF writer lease <nf>-control-plane serves. These helpers render
the warm-standby parts of the NF template; with any other mode every helper renders
nothing, so the default render stays as before.

  <nf>:
    ha:
      mode: warmStandby
      steering: holderLabel        # holderLabel (default) | readiness
      leaseTtlSeconds: 15          # optional, <PREFIX>_UDSF_LEASE_TTL_SECONDS, 3..15
      recoveryReadRetryMs: 8000    # optional, PCF only (PCF-START-READ-EXIT-F1), 0..60000
      readinessFailureThreshold: 2 # optional, 1 or more
      minReadySeconds: 40          # optional

How the Services follow the lease holder is one strategy, <nf>.ha.steering:
  - holderLabel (default; the AMF and SMF warm standby, W3H): the NF that holds the lease
    labels its own pod firecell.io/lease=holder (and pod-deletion-cost 1000) after its
    ready marker and strips the label from any other pod of the NF; the Services select
    the label. Traffic follows the lease also when the old holder's node is lost (its pod
    stays Ready in the EndpointSlice until the node goes NotReady). Both pods are Ready
    while alive (the healthz sidecar's leaseLabelsFile rule), so a rollout with
    maxUnavailable 1 goes on. Needs the NF image with the holder label (cn5g-udr,
    cn5g-pcf, cn5g-nef nf_lease_label_strategy.hpp), the lease ServiceAccount, Role and
    ValidatingAdmissionPolicy (templates/ha/nf-ws-lease-rbac.yaml, Kubernetes 1.30+);
  - readiness: only the holder is Ready (the ready marker), the Services select Ready
    pods. No Kubernetes API access. FIXME(limitation): after a node loss the dead holder
    stays an endpoint until the node goes NotReady; a rollout stalls on the old holder
    (the standby is never Ready; helm --wait times out) until that pod is deleted; and
    the PodDisruptionBudget (minAvailable 1, templates/ha/nf-ha-pdb.yaml) then counts
    only the holder, so a drain of the holder's node waits until that pod is deleted.
A new way (an external labeler) is a new steering value, not a template fork.

dict keys of every helper: root, nf (the values key: "udr"); some also app (oai-udr),
prefix (UDR, the NF's environment prefix) and podUidInTemplate (true when the NF template
sets POD_UID in every mode, as the PCF).
*/}}

{{- define "firecell-5gc.nfWsOn" -}}
{{- if eq (include "firecell-5gc.nfHaMode" (dict "root" .root "nf" .nf)) "warmStandby" -}}true{{- end -}}
{{- end -}}

{{- define "firecell-5gc.nfWsHa" -}}
{{- toJson ((index .root.Values .nf | default dict).ha | default dict) -}}
{{- end -}}

{{- define "firecell-5gc.nfWsSteering" -}}
{{- $ha := include "firecell-5gc.nfWsHa" . | fromJson -}}
{{- $s := get $ha "steering" | default "holderLabel" | toString -}}
{{- if not (has $s (list "holderLabel" "readiness")) -}}
{{- fail (printf "%s.ha.steering %q: use holderLabel (the lease holder labels its pod, the Services select the label) or readiness (the Services select Ready pods)" .nf $s) -}}
{{- end -}}
{{- $s -}}
{{- end -}}

{{/* "true" with warmStandby and steering holderLabel */}}
{{- define "firecell-5gc.nfWsHolderLabel" -}}
{{- if and (include "firecell-5gc.nfWsOn" .) (eq (include "firecell-5gc.nfWsSteering" .) "holderLabel") -}}true{{- end -}}
{{- end -}}

{{/*
The refusals of warm standby (renders nothing): the UDSF must be on (the lease decides who
serves); coreConfig.httpRequestTimeoutMs below 30000 (the sidecar's /alive allows a 30 s
old standby file, so one blocking UDSF attempt must end before it); leaseTtlSeconds 3..15;
<nf>.fcaps.intentMode pvc (one ReadWriteOnce claim for two pods on two servers);
readinessFailureThreshold 1 or more; the steering value.
*/}}
{{- define "firecell-5gc.nfWsCheck" -}}
{{- if include "firecell-5gc.nfWsOn" . -}}
{{- $ha := include "firecell-5gc.nfWsHa" . | fromJson -}}
{{- $_ := include "firecell-5gc.nfWsSteering" . -}}
{{- if not .root.Values.udsf.enabled -}}
{{- fail (printf "%s.ha.mode warmStandby needs the UDSF (udsf.enabled): the writer lease %s-control-plane decides which replica serves" .nf .nf) -}}
{{- end -}}
{{- if ge (int64 (.root.Values.coreConfig.httpRequestTimeoutMs | default 3000)) 30000 -}}
{{- fail (printf "%s.ha.mode warmStandby needs coreConfig.httpRequestTimeoutMs below 30000 (a blocking UDSF attempt must end within the 30 s standby window of the healthz sidecar)" .nf) -}}
{{- end -}}
{{- if hasKey $ha "leaseTtlSeconds" -}}
{{- $t := include "firecell-5gc.wholeNumber" (get $ha "leaseTtlSeconds") -}}
{{- if or (not $t) (lt (int64 $t) 3) (gt (int64 $t) 15) -}}
{{- fail (printf "%s.ha.leaseTtlSeconds %v: a whole number 3-15" .nf (get $ha "leaseTtlSeconds")) -}}
{{- end -}}
{{- end -}}
{{- if hasKey $ha "recoveryReadRetryMs" -}}
{{- if ne .nf "pcf" -}}
{{- fail (printf "%s.ha.recoveryReadRetryMs: only the PCF reads it (PCF_UDSF_RECOVERY_READ_RETRY_MS, PCF-START-READ-EXIT-F1)" .nf) -}}
{{- end -}}
{{- $m := include "firecell-5gc.wholeNumber" (get $ha "recoveryReadRetryMs") -}}
{{- if or (not $m) (lt (int64 $m) 0) (gt (int64 $m) 60000) -}}
{{- fail (printf "pcf.ha.recoveryReadRetryMs %v: a whole number 0-60000 (ms)" (get $ha "recoveryReadRetryMs")) -}}
{{- end -}}
{{- end -}}
{{- $fc := (index .root.Values .nf | default dict).fcaps | default dict -}}
{{- if and (get $fc "enabled") (eq (toString (get $fc "intentMode")) "pvc") -}}
{{- fail (printf "%s.ha.mode warmStandby with %s.fcaps.intentMode pvc: the claim oai-%s-cm-state is ReadWriteOnce and holds one pod's CM, so the second replica (on the other server) cannot mount it; use intentMode configmap" .nf .nf .nf) -}}
{{- end -}}
{{- if hasKey $ha "readinessFailureThreshold" -}}
{{- $r := include "firecell-5gc.wholeNumber" (get $ha "readinessFailureThreshold") -}}
{{- if or (not $r) (lt (int64 $r) 1) -}}
{{- fail (printf "%s.ha.readinessFailureThreshold %v: a whole number, 1 or more (Kubernetes failureThreshold minimum)" .nf (get $ha "readinessFailureThreshold")) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Deployment spec lines after replicas (indent 2): minReadySeconds. A new pod counts as
available only after it has been Ready this long (as amf.warmStandby.minReadySeconds).
*/}}
{{- define "firecell-5gc.nfWsMinReady" -}}
{{- if include "firecell-5gc.nfWsOn" . -}}
{{- $ha := include "firecell-5gc.nfWsHa" . | fromJson -}}
minReadySeconds: {{ int (dig "minReadySeconds" 40 $ha) }}
{{- end -}}
{{- end -}}

{{/*
strategy.rollingUpdate (indent 4): replace one pod at a time, never a third pod (the
required anti-affinity leaves no node for it on a two-server core), as the AMF.
*/}}
{{- define "firecell-5gc.nfWsRollingUpdate" -}}
{{- if include "firecell-5gc.nfWsOn" . -}}
rollingUpdate:
  maxSurge: 0
  maxUnavailable: 1
{{- end -}}
{{- end -}}

{{/*
Pod spec lines (indent 6) for the holder label: the lease ServiceAccount and its token.
WS-F2: a switch away from warm standby (or a rollback) leaves the deprecated
spec.serviceAccount on the Deployment, and the API server fills serviceAccountName back
from it; the lease ServiceAccount is therefore kept on such a switch
(helm.sh/resource-policy keep, nf-ws-lease-rbac.yaml), so the pods still start (without
a token: the account does not automount, and its Role is gone).
*/}}
{{- define "firecell-5gc.nfWsServiceAccount" -}}
{{- if include "firecell-5gc.nfWsHolderLabel" . -}}
# The NF patches the holder label on its pods (templates/ha/nf-ws-lease-rbac.yaml)
serviceAccountName: {{ .app }}-lease
serviceAccount: {{ .app }}-lease
automountServiceAccountToken: true
{{- end -}}
{{- end -}}

{{/* initContainers entry (indent 8): wait for the UDSF before the lease acquire */}}
{{- define "firecell-5gc.nfWsInit" -}}
{{- if include "firecell-5gc.nfWsOn" . -}}
{{- include "firecell-5gc.waitForUdsf" .root -}}
{{- end -}}
{{- end -}}

{{/* NF container env entries (indent 12) */}}
{{- define "firecell-5gc.nfWsEnv" -}}
{{- if include "firecell-5gc.nfWsOn" . -}}
{{- $root := .root -}}
{{- $ha := include "firecell-5gc.nfWsHa" . | fromJson -}}
# Writer-lease warm standby (<nf>.ha.mode): the UDSF URI root
- name: {{ .prefix }}_UDSF_ENDPOINT
  value: {{ printf "%s://%s:%v" (ternary "https" "http" $root.Values.global.sbi.tls.enabled) $root.Values.udsf.host $root.Values.udsf.sbiPort | quote }}
{{- with include "firecell-5gc.udsfFallbackUri" $root }}
# LIM-160 (LIM-146): the UDSF lease client's fallback (cn5g-common-src#233), asked only when
# the node-local UDSF gives no usable answer, so a UDSF roll on this node does not end the
# writer lease. An image without that client ignores it.
- name: UDSF_LEASE_FALLBACK_URI
  value: {{ . | quote }}
{{- end }}
{{- with get $ha "leaseTtlSeconds" }}
- name: {{ $.prefix }}_UDSF_LEASE_TTL_SECONDS
  value: {{ . | quote }}
{{- end }}
{{- if hasKey $ha "recoveryReadRetryMs" }}
# PCF-START-READ-EXIT-F1: the startup UDSF read is retried this long while the lease is held
- name: PCF_UDSF_RECOVERY_READ_RETRY_MS
  value: {{ include "firecell-5gc.wholeNumber" (get $ha "recoveryReadRetryMs") | quote }}
{{- end }}
# Both replicas register the same NF instance ID (name-based UUID of this name)
- name: {{ .prefix }}_INSTANCE_NAME
  value: {{ printf "%s/%s" $root.Values.global.namespace .app | quote }}
{{- if not .podUidInTemplate }}
# Lease owner = the pod UID: a restart in the same pod keeps the lease
- name: POD_UID
  valueFrom:
    fieldRef:
      fieldPath: metadata.uid
{{- end }}
# Ready marker: written only while the NF holds the lease and serves
- name: NF_READY_FILE
  value: /run/nf-ready/ready
# Liveness while waiting for the lease (the sidecar's /alive)
- name: NF_STANDBY_FILE
  value: /run/nf-ready/standby
- name: NF_STANDBY_ANSWERED_FILE
  value: /run/nf-ready/standby-answered
{{- if include "firecell-5gc.nfWsHolderLabel" . }}
{{ include "firecell-5gc.leaseLabelEnv" (dict "app" .app "root" .root) }}
{{- end }}
{{- end -}}
{{- end -}}

{{/* NF container volumeMounts entry (indent 12) */}}
{{- define "firecell-5gc.nfWsMounts" -}}
{{- if include "firecell-5gc.nfWsOn" . -}}
- name: nf-ready
  mountPath: /run/nf-ready
{{- end -}}
{{- end -}}

{{/*
NF container probes (indent 10). Startup and liveness read the sidecar's /alive (the SBI
checks pass, OR the standby file is at most 30 s old); readiness reads /ready: with
holderLabel the holder needs its ready marker and a standby is Ready while alive (both
Services select the label); with readiness only the holder (ready marker) is Ready.
*/}}
{{- define "firecell-5gc.nfWsProbes" -}}
{{- $ha := include "firecell-5gc.nfWsHa" . | fromJson -}}
{{- include "firecell-5gc.nfStartupProbe" (dict "path" "/alive" "root" .root "nf" .nf) }}
readinessProbe:
  httpGet:
    path: /ready
    port: 9090
  initialDelaySeconds: 0
  periodSeconds: 1
  failureThreshold: {{ int (get $ha "readinessFailureThreshold" | default 2) }}
  timeoutSeconds: 1
{{ include "firecell-5gc.nfLivenessProbe" (dict "path" "/alive" "initialDelaySeconds" 0 "periodSeconds" 10 "failureThreshold" 5 "timeoutSeconds" 5) }}
{{- end -}}

{{/* healthz sidecar (indent 8) of a warm-standby NF; healthPath: the NF's health route */}}
{{- define "firecell-5gc.nfWsSidecar" -}}
{{- $label := include "firecell-5gc.nfWsHolderLabel" . -}}
{{- include "firecell-5gc.healthzSidecar" (dict "Values" .root.Values "nfName" .nf "healthPath" .healthPath "readyFile" "/run/nf-ready/ready" "standbyFile" "/run/nf-ready/standby" "standbyAnsweredFile" (ternary "/run/nf-ready/standby-answered" "" (not (empty $label))) "leaseLabelsFile" (ternary "/etc/podinfo/labels" "" (not (empty $label)))) -}}
{{- end -}}

{{/* pod volumes (indent 8) */}}
{{- define "firecell-5gc.nfWsVolumes" -}}
{{- if include "firecell-5gc.nfWsOn" . -}}
{{- include "firecell-5gc.nfReadyVolume" .root }}
{{- if include "firecell-5gc.nfWsHolderLabel" . }}
{{ include "firecell-5gc.podLabelsVolume" .root }}
{{- end }}
{{- end -}}
{{- end -}}

{{/* Service selector entry (indent 4): only the lease holder with holderLabel */}}
{{- define "firecell-5gc.nfWsSelector" -}}
{{- if include "firecell-5gc.nfWsHolderLabel" . -}}
firecell.io/lease: holder
{{- end -}}
{{- end -}}

{{/*
WS-F2 follow-up: the lease ServiceAccount "<app>-lease" kept (helm.sh/resource-policy keep)
after the NF left holderLabel warm standby. Rendered (the same object as in
firecell-5gc.leaseLabelRbac), also for a disabled NF, only while the live account exists and belongs to this
release (meta.helm.sh/release-name and -namespace), so it stays in the manifest: Helm's
rollback updates only objects of the current release and fails on a live one outside it.
lookup gives nothing in helm template, lint and dry runs, so the default render is unchanged.
Input: dict root, app. Renders nothing otherwise.
*/}}
{{- define "firecell-5gc.nfWsKeptServiceAccount" -}}
{{- $root := .root -}}
{{- $ns := $root.Values.global.namespace -}}
{{- $sa := printf "%s-lease" .app -}}
{{- $live := lookup "v1" "ServiceAccount" $ns $sa -}}
{{- $ann := (($live | default dict).metadata | default dict).annotations | default dict -}}
{{- if and $live (eq (get $ann "meta.helm.sh/release-name" | toString) $root.Release.Name) (eq (get $ann "meta.helm.sh/release-namespace" | toString) $root.Release.Namespace) -}}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ $sa }}
  namespace: {{ $ns }}
  labels:
    {{- include "firecell-5gc.labels" $root | nindent 4 }}
    app: {{ .app }}
  annotations:
    # WS-F2: kept when the NF leaves warm standby, so a Deployment that still names
    # it (the deprecated spec.serviceAccount) can start pods; no Role is bound then
    helm.sh/resource-policy: keep
automountServiceAccountToken: false
{{- end -}}
{{- end -}}
