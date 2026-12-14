{{/*
AD-556 O1, holder step-down (LLD-HOLDER-STEP-DOWN): one strategy key per NF,
<nf>.holderStepDown.mode:
  off       (default) the behaviour before this key: nothing rendered.
  probeAge  the healthz sidecar writes /run/nf-ready/probed on every probe; the
            NF (HA_HOLDER_STEPDOWN_MODE probe-age) steps down from its writer
            lease when its kubelet has not probed it for probeAgeSeconds and a
            standby advertises itself healthy in the UDSF; a standby whose
            kubelet is silent, or that cannot reach the K8s API, does not take
            the lease (W-13 guard). Needs <nf>.warmStandby.enabled (and so the
            ready marker). The NF refuses (logs, runs off) thresholds that break
            the CL-2 rule: advertProbeAgeSeconds + advertTtlSeconds + 5 and
            apiFreshSeconds + advertTtlSeconds + 5 below probeAgeSeconds
            (5 s: the UDSF lease grace 2 s and a 3 s timing slack).
A YAML 1.1 bare `off` reads as false and counts as off.

Usage: include "firecell-5gc.holderStepDownMode" (dict "nf" "amf" "cfg" .Values.amf.holderStepDown "warm" $amfWarm)
returns "off" or "probeAge".
*/}}
{{- define "firecell-5gc.holderStepDownMode" -}}
{{- $cfg := .cfg | default dict -}}
{{- $m := $cfg.mode -}}
{{- if or (kindIs "invalid" $m) (and (kindIs "bool" $m) (not $m)) (eq (toString $m) "") -}}
{{- $m = "off" -}}
{{- end -}}
{{- $m = toString $m -}}
{{- if not (has $m (list "off" "probeAge")) -}}
{{- fail (printf "%s.holderStepDown.mode must be off or probeAge, not %q" .nf $m) -}}
{{- end -}}
{{- if and (eq $m "probeAge") (not .warm) -}}
{{- fail (printf "%s.holderStepDown.mode probeAge needs %s.warmStandby.enabled: the step-down hands the writer lease to a warm standby" .nf .nf) -}}
{{- end -}}
{{- $m -}}
{{- end -}}

{{/*
NF environment of the probeAge strategy (container env list items).
Usage: include "firecell-5gc.holderStepDownEnv" (dict "nf" "amf" "cfg" .Values.amf.holderStepDown)
*/}}
{{- define "firecell-5gc.holderStepDownEnv" -}}
{{- $cfg := .cfg | default dict -}}
{{- $n := dict "probeAgeSeconds" 20 "confirmChecks" 2 "advertProbeAgeSeconds" 8 "advertTtlSeconds" 6 "apiFreshSeconds" 5 -}}
{{- range $k, $d := $n }}
{{- $v := dig $k $d $cfg -}}
{{- if or (not (or (kindIs "float64" $v) (kindIs "int" $v) (kindIs "int64" $v))) (lt (float64 $v) 0.0) (ne (float64 $v) (floor (float64 $v))) (and (ne $k "apiFreshSeconds") (eq (int64 $v) 0)) }}
{{- fail (printf "%s.holderStepDown.%s must be a whole number (1 or more; apiFreshSeconds 0 turns the API check off)" $.nf $k) }}
{{- end }}
{{- end }}
# AD-556 O1: holder step-down (LLD-HOLDER-STEP-DOWN); the sidecar writes the probe file.
- name: HA_HOLDER_STEPDOWN_MODE
  value: probe-age
- name: NF_PROBE_FILE
  value: /run/nf-ready/probed
- name: HA_HOLDER_STEPDOWN_PROBE_AGE_MS
  value: {{ mul (int64 (dig "probeAgeSeconds" 20 $cfg)) 1000 | quote }}
- name: HA_HOLDER_STEPDOWN_CONFIRM
  value: {{ int64 (dig "confirmChecks" 2 $cfg) | quote }}
- name: HA_STANDBY_ADVERT_PROBE_AGE_MS
  value: {{ mul (int64 (dig "advertProbeAgeSeconds" 8 $cfg)) 1000 | quote }}
- name: HA_STANDBY_ADVERT_TTL_S
  value: {{ int64 (dig "advertTtlSeconds" 6 $cfg) | quote }}
- name: HA_STANDBY_API_FRESH_MS
  value: {{ mul (int64 (dig "apiFreshSeconds" 5 $cfg)) 1000 | quote }}
{{- end -}}
