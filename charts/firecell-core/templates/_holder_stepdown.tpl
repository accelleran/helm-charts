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
            ready marker). The CL-2 rule: advertProbeAgeSeconds (and
            apiFreshSeconds) + advertTtlSeconds + 3 (UDSF lease grace 2 s,
            probe skew 1 s) + the HTTP request timeout (coreConfig.
            httpRequestTimeoutMs: a standby's last advert renew can land that
            late) below probeAgeSeconds. Unset probeAgeSeconds is the larger
            of 20 and the smallest whole number that keeps the rule (26 with
            the 10 s timeout default); a set value that breaks it fails the
            render (the NF would log it and run off).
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
The UDSF lease grace G of the probeAge strategy (SMF-STEPDOWN-GRACE-ENV): the time a
released or expired lease key still answers "held", so a standby's advert can outlive
its last renew by G. <nf>.holderStepDown.adoptionGraceMs when set (2000-60000 ms, the
UDSF's UDSF_ADOPTION_GRACE_MS); else this chart's UDSF value on a Sentinel or
statefulset Redis layout (udsf.redis.sentinel.adoptionGraceMs); else "" (the cn5g-udsf
default 2000). Same rule as the seats' G (firecell-5gc.seatGraceMs): with udsf.host
naming another UDSF the key is required.
Usage: include "firecell-5gc.holderStepDownGraceMs" (dict "root" $ "nf" "smf" "cfg" .Values.smf.holderStepDown)
*/}}
{{- define "firecell-5gc.holderStepDownGraceMs" -}}
{{- $cfg := .cfg | default dict -}}
{{- $root := .root -}}
{{- $key := printf "%s.holderStepDown.adoptionGraceMs" .nf -}}
{{- $g := $cfg.adoptionGraceMs -}}
{{- if not (kindIs "invalid" $g) -}}
{{- $n := include "firecell-5gc.wholeNumber" $g -}}
{{- if or (not $n) (lt (int64 $n) 2000) (gt (int64 $n) 60000) -}}
{{- fail (printf "%s %v: a whole number of milliseconds 2000-60000, the UDSF's UDSF_ADOPTION_GRACE_MS" $key $g) -}}
{{- end -}}
{{- end -}}
{{- $nfCfg := (index $root.Values.coreConfig .nf) | default dict -}}
{{- $usesUdsf := or $root.Values.udsf.enabled (eq ($nfCfg.enableUdsf | default "no" | toString | lower) "yes") -}}
{{- $r := include "firecell-5gc.seatGraceMs" (dict "root" $root "nf" .nf "explicit" $g "usesUdsf" $usesUdsf "what" (printf "%s.holderStepDown.mode probeAge" .nf) "key" $key) -}}
{{- /* A G from this chart's UDSF (udsf.redis.sentinel.adoptionGraceMs) has a floor there but
       no cap: the SMF (and the UDSF) take 2000-60000 only. */ -}}
{{- if and $r (or (lt (int64 $r) 2000) (gt (int64 $r) 60000)) -}}
{{- fail (printf "%s.holderStepDown.mode probeAge: the UDSF lease grace G %s ms (udsf.redis.sentinel.adoptionGraceMs) is outside 2000-60000 ms, the range of UDSF_ADOPTION_GRACE_MS and SMF_UDSF_ADOPTION_GRACE_MS" .nf $r) -}}
{{- end -}}
{{- $r -}}
{{- end -}}

{{/*
NF environment of the probeAge strategy (container env list items).
Usage: include "firecell-5gc.holderStepDownEnv" (dict "root" $ "nf" "amf" "cfg" .Values.amf.holderStepDown "timeoutMs" .Values.coreConfig.httpRequestTimeoutMs)
*/}}
{{- define "firecell-5gc.holderStepDownEnv" -}}
{{- $cfg := .cfg | default dict -}}
{{- $n := dict "probeAgeSeconds" 20 "confirmChecks" 2 "advertProbeAgeSeconds" 6 "advertTtlSeconds" 6 "apiFreshSeconds" 5 -}}
{{- range $k, $d := $n }}
{{- $v := dig $k $d $cfg -}}
{{- if or (not (or (kindIs "float64" $v) (kindIs "int" $v) (kindIs "int64" $v))) (lt (float64 $v) 0.0) (ne (float64 $v) (floor (float64 $v))) (and (ne $k "apiFreshSeconds") (eq (int64 $v) 0)) }}
{{- fail (printf "%s.holderStepDown.%s must be a whole number (1 or more; apiFreshSeconds 0 turns the API check off)" $.nf $k) }}
{{- end }}
{{- end }}
{{- $tRaw := .timeoutMs -}}
{{- if kindIs "invalid" $tRaw }}{{ $tRaw = 3000 }}{{ end -}}
{{- if or (not (or (kindIs "float64" $tRaw) (kindIs "int" $tRaw) (kindIs "int64" $tRaw))) (le (float64 $tRaw) 0.0) }}
{{- fail (printf "%s.holderStepDown.mode probeAge needs coreConfig.httpRequestTimeoutMs above 0 (0 is no timeout: an advert renew in flight would have no bound)" $.nf) }}
{{- end }}
{{- $tMs := int64 $tRaw -}}
{{- $adv := int64 (dig "advertProbeAgeSeconds" 6 $cfg) -}}
{{- $api := int64 (dig "apiFreshSeconds" 5 $cfg) -}}
{{- /* The UDSF lease grace G (holderStepDownGraceMs; "" = 2000, the cn5g-udsf default)
       + 1 s probe skew. The SMF gets G as SMF_UDSF_ADOPTION_GRACE_MS (below) for its own
       check of the same rule. */ -}}
{{- $gRaw := include "firecell-5gc.holderStepDownGraceMs" (dict "root" .root "nf" .nf "cfg" $cfg) -}}
{{- $gMs := int64 ($gRaw | default "2000") -}}
{{- $needMs := add (mul (max $adv $api) 1000) (mul (int64 (dig "advertTtlSeconds" 6 $cfg)) 1000) $gMs 1000 $tMs -}}
{{- $age := int64 (dig "probeAgeSeconds" (max 20 (add (div $needMs 1000) 1)) $cfg) -}}
{{- if le (mul $age 1000) $needMs }}
{{- fail (printf "%s.holderStepDown.probeAgeSeconds %d breaks the CL-2 rule: it must be above max(advertProbeAgeSeconds, apiFreshSeconds) + advertTtlSeconds + the UDSF grace G (%d ms) + 1 s + coreConfig.httpRequestTimeoutMs (%d ms in all); unset it to get the smallest that fits" $.nf $age $gMs $needMs) }}
{{- end }}
# AD-556 O1: holder step-down (LLD-HOLDER-STEP-DOWN); the sidecar writes the probe file.
- name: HA_HOLDER_STEPDOWN_MODE
  value: probe-age
- name: NF_PROBE_FILE
  value: /run/nf-ready/probed
- name: HA_HOLDER_STEPDOWN_PROBE_AGE_MS
  value: {{ mul $age 1000 | quote }}
- name: HA_HOLDER_STEPDOWN_CONFIRM
  value: {{ int64 (dig "confirmChecks" 2 $cfg) | quote }}
- name: HA_STANDBY_ADVERT_PROBE_AGE_MS
  value: {{ mul $adv 1000 | quote }}
- name: HA_STANDBY_ADVERT_TTL_S
  value: {{ int64 (dig "advertTtlSeconds" 6 $cfg) | quote }}
- name: HA_STANDBY_API_FRESH_MS
  value: {{ mul (int64 (dig "apiFreshSeconds" 5 $cfg)) 1000 | quote }}
{{- if and (eq .nf "smf") $gRaw }}
# The UDSF lease grace G in the SMF's own CL-2 check (cn5g-smf#311; unset = 2000).
- name: SMF_UDSF_ADOPTION_GRACE_MS
  value: {{ $gRaw | quote }}
{{- end }}
{{- /* FIXME(AMF-STEPDOWN-GRACE): the AMF's own CL-2 check (cn5g-amf amf_holder_stepdown.hpp
       config_safe, kAdvertGraceMs) still uses G = 2 s and reads no G env, so it accepts an
       age this chart refuses with a larger G; the age the chart derives above counts the
       real G. */ -}}
{{- end -}}
