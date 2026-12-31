{{- /*
AD-321 (R-2: a seat's pod stop drains it with no NMS): the AMF's SIGTERM stop against the
pod's grace period. Read at amf 7a84ab22 and its cs pin f3259619, the stop runs in this
order until the UDSF lease is released (src/oai-amf/main.cpp amf_signal_handler):
  0. with amf.warmStandby (W3H holder label on): leave_lease_holder_role (main.cpp :105,
     amf_app.cpp :673-682) joins the label thread and PATCHes the label away, at most
     kCallTimeoutMs 500 + kRemoveBudgetMs 1000 ms (src/common/amf_k8s_lease_label.hpp
     :81, :83); without the label it only removes the ready marker (lane12 #2015 M1);
  -  the HTTP/1 server shutdown (main.cpp :147-148) has no bound of its own and is not
     counted (lane12 #2015 n1);
  1. HTTP/2 stop: kGrace 3000 ms, then kForceWait 1500 ms (cs http/http2_server_stop.hpp);
  2. the UDSF write flush: kShutdownFlush 5000 ms (amf_udsf_async_writer.hpp :83), only
     with the UDSF; under A-A it is cut to the serve deadline, never longer
     (amf_seat_lease.hpp shutdown_drain_budget_ms);
  3. the NRF deregistration: kNrfDeregisterBound 1000 ms (amf_stop_order.hpp :44);
  4. the lease release: one UDSF call bounded by rpc_timeout_ms (cs udsf/udsf_lease_timing.hpp
     from_ttl), only with the UDSF. A-A off: http_request_timeout itself
     (coreConfig.httpRequestTimeoutMs). A-A on: min(http_request_timeout, max(500, TTL/6)),
     with the TTL from AMF_UDSF_LEASE_TTL_SECONDS (3-15 s, default 15; the chart sets none).
The MnS stop comes after the release; if it is cut by SIGKILL the lease is already gone.
A grace period below this sum lets the kubelet kill the AMF before the release, so the
front adopts only after lease expiry + G instead (slower, still no NMS dependency).
The bounds are AMF and cs code constants, not chart values. FIXME(owner: lane5): re-check
them on each AMF pin bump.

amf.terminationGracePeriodSeconds unset (null, "" or absent, as after helm upgrade
--reuse-values from a chart without the key): the grace is derived, the Kubernetes default 30
or the sum rounded up to whole seconds, whichever is larger, so a long
coreConfig.httpRequestTimeoutMs no longer blocks an upgrade. A value that is set is checked
against the sum and refused below it.

firecell-5gc.amfShutdown returns JSON {grace, needMs}.
*/ -}}
{{- define "firecell-5gc.amfShutdown" -}}
{{- $a := .Values.amf -}}
{{- $raw := $a.terminationGracePeriodSeconds -}}
{{- $derive := or (kindIs "invalid" $raw) (eq (toString $raw) "") -}}
{{- $grace := int64 30 -}}
{{- if not $derive -}}
{{- $g := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $g) (lt (int64 $g) 1) -}}
{{- fail (printf "amf.terminationGracePeriodSeconds %v: a whole number of seconds, 1 or more (AD-321)" $raw) -}}
{{- end -}}
{{- $grace = int64 $g -}}
{{- end -}}
{{- $aaOn := include "firecell-5gc.amfAaWorkload" . -}}
{{- $udsf := or .Values.udsf.enabled (eq (.Values.coreConfig.amf.enableUdsf | default "no" | toString | lower) "yes") -}}
{{- $http := int64 (.Values.coreConfig.httpRequestTimeoutMs | default 3000) -}}
{{- $rpc := 0 -}}
{{- if $udsf -}}
{{- if $aaOn -}}
{{- $floor := 2500 -}}{{- /* max(500, 15000 / 6): the default TTL 15 s */ -}}
{{- $rpc = ternary (min $http $floor) $floor (gt $http 0) -}}
{{- else -}}
{{- $rpc = max $http 0 -}}
{{- end -}}
{{- end -}}
{{- $flush := ternary 5000 0 $udsf -}}
{{- $label := ternary 1500 0 (eq (toString (dig "warmStandby" "enabled" false $a)) "true") -}}
{{- $need := add $label 4500 $flush 1000 $rpc -}}
{{- if $derive -}}
{{- $grace = max $grace (div (add $need 999) 1000) | int64 -}}
{{- else if lt (mul $grace 1000) $need -}}
{{- fail (printf "amf.terminationGracePeriodSeconds %d: the AMF's SIGTERM stop needs up to %d ms before the kubelet may kill it (holder label %d + HTTP/2 stop 4500 + UDSF flush %d + NRF deregistration 1000 + UDSF lease release %d, from coreConfig.httpRequestTimeoutMs %d%s; the label with amf.warmStandby only, the flush and the release with the UDSF only), so use at least %d (AD-321)" $grace $need $label $flush $rpc $http (ternary " capped by the A-A TTL/6" "" (and $udsf (eq $aaOn "true"))) (div (add $need 999) 1000)) -}}
{{- end -}}
{{- dict "grace" $grace "needMs" $need | toJson -}}
{{- end }}

{{- /*
  amf.n2Stall (cn5g-amf#336, src/sctp/sctp_n2_stall.hpp): N2 receive stall detection.
  action off (default) renders nothing, as before the key existed; log or abort renders
  AMF_N2_STALL_ACTION and AMF_N2_STALL_TIMEOUT_S (whole seconds 5..600). An AMF image
  without #336 ignores both. YAML reads a bare off as false: that is off too. An absent key,
  null or "" (helm upgrade --reuse-values from a chart without amf.n2Stall, or amf.n2Stall:
  null) is off as well.
  Context: root. Returns the env items as YAML, or "".
*/ -}}
{{- define "firecell-5gc.amfN2StallEnv" -}}
{{- $c := .Values.amf.n2Stall | default dict -}}
{{- $a := get $c "action" -}}
{{- if or (kindIs "invalid" $a) (and (kindIs "bool" $a) (not $a)) (eq (toString $a) "") -}}{{- $a = "off" -}}{{- end -}}
{{- $a = toString $a -}}
{{- $ok := list "off" "log" "abort" -}}
{{- if not (has $a $ok) -}}
{{- fail (printf "amf.n2Stall.action must be one of %v (got %q)" $ok $a) -}}
{{- end -}}
{{- if ne $a "off" -}}
{{- /* Only an absent or null key takes the default; 0 or "" is refused below. A null
       override deletes the key, and get returns "" for a missing key, so the key is
       tested with hasKey. */ -}}
{{- $raw := 30 -}}
{{- if and (hasKey $c "timeoutS") (not (kindIs "invalid" (index $c "timeoutS"))) -}}
{{- $raw = index $c "timeoutS" -}}
{{- end -}}
{{- $t := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (eq $t "") (lt (int64 $t) 5) (gt (int64 $t) 600) -}}
{{- fail (printf "amf.n2Stall.timeoutS must be whole seconds 5..600 (got %v)" $raw) -}}
{{- end -}}
- name: AMF_N2_STALL_ACTION
  value: {{ $a | quote }}
- name: AMF_N2_STALL_TIMEOUT_S
  value: {{ $t | quote }}
{{- end -}}
{{- end -}}

{{- /*
  amf.srUpActivation (cn5g-amf#337, src/amf-app/amf_sr_lane.hpp): where the AMF runs a
  Service Request's UP activation. mode inline (default) renders nothing, as before the
  key existed (the Service Request runs on TASK_AMF_N1); lane renders
  AMF_SR_UP_ACTIVATION=lane and AMF_SR_LANE_WORKERS (whole number 1..64, default 8).
  AMF_SR_LANE_WORKERS is also rendered (without AMF_SR_UP_ACTIVATION) when
  amf.n1UeLanes.mode is uplink: the UE lanes are the same workers.
  An AMF image without #337 ignores both.
  Context: root. Returns the env items as YAML, or "".
*/ -}}
{{- define "firecell-5gc.amfSrUpActivationEnv" -}}
{{- $c := .Values.amf.srUpActivation | default dict -}}
{{- $m := get $c "mode" -}}
{{- if kindIs "invalid" $m -}}{{- $m = "inline" -}}{{- end -}}
{{- $m = toString $m -}}
{{- if eq $m "" -}}{{- $m = "inline" -}}{{- end -}}
{{- $ok := list "inline" "lane" -}}
{{- if not (has $m $ok) -}}
{{- fail (printf "amf.srUpActivation.mode must be one of %v (got %q)" $ok $m) -}}
{{- end -}}
{{- $ue := eq (include "firecell-5gc.amfN1UeLanesMode" .) "uplink" -}}
{{- if or (eq $m "lane") $ue -}}
{{- /* Only an absent or null key takes the default; 0 or "" is refused below (a null
       override deletes the key, so it is tested with hasKey). */ -}}
{{- $raw := 8 -}}
{{- if and (hasKey $c "workers") (not (kindIs "invalid" (index $c "workers"))) -}}
{{- $raw = index $c "workers" -}}
{{- end -}}
{{- $w := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (eq $w "") (lt (int64 $w) 1) (gt (int64 $w) 64) -}}
{{- fail (printf "amf.srUpActivation.workers must be a whole number 1..64 (got %v)" $raw) -}}
{{- end -}}
{{- if eq $m "lane" }}
- name: AMF_SR_UP_ACTIVATION
  value: "lane"
{{- end }}
- name: AMF_SR_LANE_WORKERS
  value: {{ $w | quote }}
{{- end -}}
{{- end -}}

{{- /*
  amf.n1UeLanes (cn5g-amf#339, AMF_N1_UE_LANES): the registration legs on the per-UE
  lanes. mode off (default) renders nothing, as before the key existed; uplink renders
  AMF_N1_UE_LANES=uplink (the workers: amf.srUpActivation.workers). The AMF refuses
  uplink, with a warning, when it computes the authentication vectors itself. An AMF
  image without #339 ignores it. YAML reads a bare off as false: that is off too.
  amfN1UeLanesMode returns the checked mode; amfN1UeLanesEnv the env items, or "".
  Context: root.
*/ -}}
{{- define "firecell-5gc.amfN1UeLanesMode" -}}
{{- $c := .Values.amf.n1UeLanes | default dict -}}
{{- $m := get $c "mode" -}}
{{- if or (kindIs "invalid" $m) (and (kindIs "bool" $m) (not $m)) -}}{{- $m = "off" -}}{{- end -}}
{{- $m = toString $m -}}
{{- if eq $m "" -}}{{- $m = "off" -}}{{- end -}}
{{- $ok := list "off" "uplink" -}}
{{- if not (has $m $ok) -}}
{{- fail (printf "amf.n1UeLanes.mode must be one of %v (got %q)" $ok $m) -}}
{{- end -}}
{{- $m -}}
{{- end -}}

{{- define "firecell-5gc.amfN1UeLanesEnv" -}}
{{- if eq (include "firecell-5gc.amfN1UeLanesMode" .) "uplink" -}}
- name: AMF_N1_UE_LANES
  value: "uplink"
{{- end -}}
{{- end -}}

{{- /*
  amf.upActivationRetry (cn5g-amf AD-556, src/amf-app/amf_up_activation_retry.hpp,
  AMF_UP_ACTIVATION_RETRY): what the AMF does when a UP activation request to the SMF
  fails in transport (no connection, no answer). mode none (default) renders nothing,
  as before the key existed (one attempt, then the session is reported as not
  re-activated); transport renders AMF_UP_ACTIVATION_RETRY=transport (the AMF retries
  within the Service Request wait, which grows by the retry budget); takeover renders
  AMF_UP_ACTIVATION_RETRY=takeover (LIM-162: only a request the SMF provably did not
  process is sent again - never reached it, 503, or 403/504 PEER_NOT_RESPONDING - within
  the Service Request wait, which does not grow). An AMF image without the strategy
  ignores it. Context: root. Returns the env items as YAML, or "".
*/ -}}
{{- define "firecell-5gc.amfUpActivationRetryEnv" -}}
{{- $c := .Values.amf.upActivationRetry | default dict -}}
{{- $m := get $c "mode" -}}
{{- if kindIs "invalid" $m -}}{{- $m = "none" -}}{{- end -}}
{{- $m = toString $m -}}
{{- if eq $m "" -}}{{- $m = "none" -}}{{- end -}}
{{- $ok := list "none" "transport" "takeover" -}}
{{- if not (has $m $ok) -}}
{{- fail (printf "amf.upActivationRetry.mode must be one of %v (got %q)" $ok $m) -}}
{{- end -}}
{{- if ne $m "none" }}
- name: AMF_UP_ACTIVATION_RETRY
  value: {{ $m | quote }}
{{- end -}}
{{- end -}}

{{- /*
  amf.sbiUePool (LIM-163, cn5g-amf#441, src/amf-app/amf_sbi_ue_pool.hpp,
  AMF_SBI_UE_POOL): where the AMF sends its registration-path SBI calls (AUSF
  authentication and confirmation, UDM UECM registration, SDM am-data and slice
  selection, NSSF, NRF AMF set discovery). mode off (default, unset) renders nothing:
  every call on TASK_AMF_SBI, as before the key existed; on renders AMF_SBI_UE_POOL=on
  (a pool of 8 threads sends them, so a slow AUSF or UDM no longer holds the SMF
  requests queued behind it). A YAML boolean is read as on/off. An AMF image without
  the key ignores it. Context: root. Returns the env items as YAML, or "".
*/ -}}
{{- define "firecell-5gc.amfSbiUePoolEnv" -}}
{{- $c := .Values.amf.sbiUePool | default dict -}}
{{- $m := get $c "mode" -}}
{{- if kindIs "invalid" $m -}}{{- $m = "off" -}}{{- end -}}
{{- if kindIs "bool" $m -}}{{- $m = ternary "on" "off" $m -}}{{- end -}}
{{- $m = toString $m -}}
{{- if eq $m "" -}}{{- $m = "off" -}}{{- end -}}
{{- $ok := list "off" "on" -}}
{{- if not (has $m $ok) -}}
{{- fail (printf "amf.sbiUePool.mode must be one of %v (got %q)" $ok $m) -}}
{{- end -}}
{{- if eq $m "on" }}
- name: AMF_SBI_UE_POOL
  value: "on"
{{- end -}}
{{- end -}}

{{- /*
  amf.smfCreateRetry (cn5g-amf src/amf-app/amf_smf_reselect.hpp,
  AMF_SMF_CREATE_RETRY): what the AMF does when a Create SM Context fails. mode none
  (default) renders nothing, as before the key existed (one request; the UE retries
  after T3580); other-seat renders AMF_SMF_CREATE_RETRY=other-seat (after a connect
  failure, 503 or 500 NF_FAILOVER the AMF sends the Create once more to another SMF
  seat, never after no answer; the failed seat is skipped for 30 s; with
  global.sbi.clientRetry once it only skips the seat). An AMF image without the strategy ignores it. Context: root.
  Returns the env items as YAML, or "".
*/ -}}
{{- define "firecell-5gc.amfSmfCreateRetryEnv" -}}
{{- $c := .Values.amf.smfCreateRetry | default dict -}}
{{- $m := get $c "mode" -}}
{{- if kindIs "invalid" $m -}}{{- $m = "none" -}}{{- end -}}
{{- $m = toString $m -}}
{{- if eq $m "" -}}{{- $m = "none" -}}{{- end -}}
{{- $ok := list "none" "other-seat" -}}
{{- if not (has $m $ok) -}}
{{- fail (printf "amf.smfCreateRetry.mode must be one of %v (got %q)" $ok $m) -}}
{{- end -}}
{{- if eq $m "other-seat" }}
- name: AMF_SMF_CREATE_RETRY
  value: "other-seat"
{{- end -}}
{{- /* LIM-260 (cn5g-amf amf_create_503_retry.hpp): after503BudgetMs renders
       AMF_SMF_CREATE_503_BUDGET_MS (0 or 1000-12000), after503MaxRetries
       AMF_SMF_CREATE_503_MAX_RETRIES (1-8); each only when set. */ -}}
{{- $b := index $c "after503BudgetMs" -}}
{{- if and (hasKey $c "after503BudgetMs") (not (kindIs "invalid" $b)) -}}
{{- $bv := include "firecell-5gc.wholeNumber" $b -}}
{{- if or (not $bv) (and (ne $bv "0") (or (lt (int64 $bv) 1000) (gt (int64 $bv) 12000))) -}}
{{- fail (printf "amf.smfCreateRetry.after503BudgetMs %v: 0 or a whole number 1000-12000 (AMF_SMF_CREATE_503_BUDGET_MS)" $b) -}}
{{- end }}
- name: AMF_SMF_CREATE_503_BUDGET_MS
  value: {{ $bv | quote }}
{{- end -}}
{{- $r := index $c "after503MaxRetries" -}}
{{- if and (hasKey $c "after503MaxRetries") (not (kindIs "invalid" $r)) -}}
{{- $rv := include "firecell-5gc.wholeNumber" $r -}}
{{- if or (not $rv) (lt (int64 $rv) 1) (gt (int64 $rv) 8) -}}
{{- fail (printf "amf.smfCreateRetry.after503MaxRetries %v: a whole number 1-8 (AMF_SMF_CREATE_503_MAX_RETRIES)" $r) -}}
{{- end }}
- name: AMF_SMF_CREATE_503_MAX_RETRIES
  value: {{ $rv | quote }}
{{- end -}}
{{- end -}}
