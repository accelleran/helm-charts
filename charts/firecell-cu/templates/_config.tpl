{{/*
CU-CP Ocudu config (YAML).
*/}}
{{- define "firecell-cu.cuCpConfig" -}}
{{- $v := .Values -}}
{{- $slices := include "firecell-cu.slices" . | fromJsonArray -}}
{{- $amf := dict
  "addrs" $v.amf.addr
  "port" $v.amf.port
  "bind_addrs" "0.0.0.0"
  "procedure_timeout" $v.amf.procedureTimeoutMs
  "supported_tracking_areas" (list (dict
    "tac" $v.gnb.tac
    "plmn_list" (list (dict "plmn" (toString $v.gnb.plmn) "tai_slice_support_list" $slices)))) -}}
{{- /* cuCp.amfSctp.assocMaxRetx: N2 SCTP association max retransmissions (ocudu cu_cp.amf.sctp_assoc_max_retx,
       SCTP_ASSOCINFO). Unset: nothing rendered, ocudu's default (10) applies, about 4 s to abort with no answer.
       cuCp.extraConfig.cu_cp.amf.sctp_assoc_max_retx still wins over it (merged last). */ -}}
{{- $amfSctp := $v.cuCp.amfSctp | default dict -}}
{{- $retx := index $amfSctp "assocMaxRetx" -}}
{{- if and (hasKey $amfSctp "assocMaxRetx") (not (kindIs "invalid" $retx)) }}
{{- if not (regexMatch "^[0-9]+$" (toString $retx)) }}
{{- fail (printf "cuCp.amfSctp.assocMaxRetx must be a whole number 1-65535 (got %v)" $retx) }}
{{- end }}
{{- if or (lt ($retx | int) 1) (gt ($retx | int) 65535) }}
{{- fail (printf "cuCp.amfSctp.assocMaxRetx must be 1-65535 (got %v)" $retx) }}
{{- end }}
{{- $_ := set $amf "sctp_assoc_max_retx" ($retx | int) -}}
{{- end }}
{{- $base := dict
  "gnb_id" $v.gnb.gnbId
  "gnb_id_bit_length" $v.gnb.gnbIdBitLength
  "cu_cp" (dict
    "request_pdu_session_timeout" $v.cuCp.requestPduSessionTimeout
    "amf" $amf
    "e1ap" (dict "bind_addrs" "0.0.0.0")
    "f1ap" (dict "bind_addrs" "0.0.0.0")) -}}
{{- if $v.cuCp.o1.enabled }}
{{- $o1 := dict
  "enabled" true
  "yang_search_path" ($v.cuCp.o1.yangSearchPath | default "/usr/local/yang")
  "overlay_file_path" "/var/lib/ocudu/o1-overlay.yml"
  "restart_on_cold_commit" ($v.cuCp.o1.restartOnColdCommit | default false) -}}
{{- $ueCtx := $v.cuCp.o1.ueContext | default dict -}}
{{- if dig "enabled" false $ueCtx }}
{{- /* The CU-CP metrics report lists UEs only with RRC layer metrics on. */ -}}
{{- $maxUes := dig "maxUes" 256 $ueCtx | int -}}
{{- if or (lt $maxUes 1) (gt $maxUes 1024) }}
{{- fail (printf "cuCp.o1.ueContext.maxUes must be 1-1024 (got %v)" $maxUes) }}
{{- end }}
{{- $_ := set $o1 "ue_context" (dict "enabled" true "max_ues" $maxUes) -}}
{{- $_ := set $base "metrics" (dict "layers" (dict "enable_rrc" true)) -}}
{{- /* RSRP/RSRQ/SINR come only from UE measurement reports, which need a periodic report per serving cell. */ -}}
{{- $mr := dig "measReport" dict $ueCtx -}}
{{- $sectors := dig "sectorIds" list $mr -}}
{{- if $sectors }}
{{- if dig "cu_cp" "mobility" "" ($v.cuCp.extraConfig | default dict) }}
{{- fail "cuCp.o1.ueContext.measReport.sectorIds and cuCp.extraConfig.cu_cp.mobility are both set: lists do not merge, so one would silently replace the other. Put the periodic serving-cell report into extraConfig.cu_cp.mobility yourself, or drop that block" }}
{{- end }}
{{- $interval := dig "intervalMs" 1024 $mr | int -}}
{{- if not (has $interval (list 120 240 480 640 1024 2048)) }}
{{- fail (printf "cuCp.o1.ueContext.measReport.intervalMs must be one of 120, 240, 480, 640, 1024, 2048 (got %v)" $interval) }}
{{- end }}
{{- $bits := $v.gnb.gnbIdBitLength | int -}}
{{- $mult := 1 -}}
{{- range until (sub 36 $bits | int) }}{{ $mult = mul $mult 2 }}{{ end -}}
{{- $cells := list -}}
{{- $ncis := list -}}
{{- range $sectors }}
{{- $sid := . | int -}}
{{- if or (lt $sid 0) (ge $sid $mult) }}
{{- fail (printf "cuCp.o1.ueContext.measReport.sectorIds: %v does not fit the %v-bit cell id (gnbIdBitLength %v)" $sid (sub 36 $bits) $bits) }}
{{- end }}
{{- $nci := add (mul ($v.gnb.gnbId | int64) $mult) $sid -}}
{{- if has $nci $ncis }}
{{- fail (printf "cuCp.o1.ueContext.measReport.sectorIds: %v is listed twice" $sid) }}
{{- end }}
{{- $ncis = append $ncis $nci -}}
{{- $cells = append $cells (dict "nr_cell_id" $nci "periodic_report_cfg_id" 1) -}}
{{- end }}
{{- /* periodic_ho_rsrp_offset_db -1: this report only feeds ue-context, it never triggers a handover
       (ocudu's default, written out so the handover default below cannot turn it into one). */ -}}
{{- $_ := set $base.cu_cp "mobility" (dict
  "cells" $cells
  "report_configs" (list (dict "report_cfg_id" 1 "report_type" "periodical" "report_interval_ms" $interval "periodic_ho_rsrp_offset_db" -1))) -}}
{{- end }}
{{- end }}
{{- $_ := set $base "o1" $o1 -}}
{{- end }}
{{- /* cuCp.mobility.triggerHandoverFromMeasurements: handover on a measurement report naming a better neighbour.
       Unset or null keeps true; an explicit false renders false. An O1 write of the leaf lives in the overlay, which
       is applied over this file at boot, so a stored choice survives a chart upgrade. extraConfig still wins. */ -}}
{{- $mob := $v.cuCp.mobility | default dict -}}
{{- $trigger := true -}}
{{- if and (hasKey $mob "triggerHandoverFromMeasurements") (not (kindIs "invalid" (index $mob "triggerHandoverFromMeasurements"))) }}
{{- $trigger = index $mob "triggerHandoverFromMeasurements" -}}
{{- if not (kindIs "bool" $trigger) }}
{{- fail (printf "cuCp.mobility.triggerHandoverFromMeasurements must be true or false (got %v)" $trigger) }}
{{- end }}
{{- end }}
{{- if not (hasKey $base.cu_cp "mobility") }}
{{- $_ := set $base.cu_cp "mobility" dict -}}
{{- end }}
{{- $_ := set $base.cu_cp.mobility "trigger_handover_from_measurements" $trigger -}}
{{- include "firecell-cu.merge" (dict "dst" $base "src" $v.cuCp.extraConfig) | fromJson | toYaml -}}
{{- end }}

{{/*
gnb.slices as the Ocudu slice list (sst, optional sd), JSON array. Shared by the CU-CP TAI slice support list and the
CU-UP supported PLMNs, so both interfaces advertise the same slices.
*/}}
{{- define "firecell-cu.slices" -}}
{{- $slices := list -}}
{{- range .Values.gnb.slices }}
{{- $s := dict "sst" .sst -}}
{{- if hasKey . "sd" }}{{ $_ := set $s "sd" .sd }}{{ end }}
{{- $slices = append $slices $s -}}
{{- end }}
{{- $slices | toJson -}}
{{- end }}

{{/*
CU-UP Ocudu config (YAML). __POD_IP__ is filled in at container start.
*/}}
{{- define "firecell-cu.cuUpConfig" -}}
{{- $v := .Values -}}
{{- $nguBind := "__POD_IP__" -}}
{{- if $v.cuUp.n3.enabled }}
{{- $nguBind = include "firecell-cu.ip" $v.cuUp.n3.cidr -}}
{{- end }}
{{- $f1uBind := "__POD_IP__" -}}
{{- if dig "network" "enabled" false ($v.cuUp.f1u | default dict) }}
{{- $f1uBind = include "firecell-cu.ip" $v.cuUp.f1u.network.cidr -}}
{{- end }}
{{- $base := dict
  "gnb_id" $v.gnb.gnbId
  "gnb_id_bit_length" $v.gnb.gnbIdBitLength
  "cu_up" (dict
    "e1ap" (dict "addrs" (include "firecell-cu.cuCpAddress" .) "bind_addrs" "0.0.0.0")
    "ngu" (dict "socket" (list (dict "bind_addr" $nguBind)))
    "f1u" (dict "socket" (list (dict "bind_addr" $f1uBind)))) -}}
{{- if $v.cuUp.supportedPlmns }}
{{- /* TS 37.483 9.2.1.4: the PLMNs (with their slices) the CU-UP serves, sent in the GNB-CU-UP E1 SETUP REQUEST. Same
     PLMN and slices as the CU-CP advertises at NG Setup. */ -}}
{{- $_ := set $base.cu_up "supported_plmns" (list (dict
  "plmn" (toString $v.gnb.plmn)
  "slices" (include "firecell-cu.slices" . | fromJsonArray))) -}}
{{- end }}
{{- $o1 := $v.cuUp.o1 | default dict -}}
{{- if $o1.enabled }}
{{- $_ := set $base "o1" (dict
  "enabled" true
  "yang_search_path" ($o1.yangSearchPath | default "/usr/local/yang")
  "overlay_file_path" "/var/lib/ocudu/o1-overlay.yml"
  "restart_on_cold_commit" ($o1.restartOnColdCommit | default false)) -}}
{{- end }}
{{- $exec := dict "threads" (dict "main_pool" (dict "nof_threads" $v.cuUp.nofThreads)) -}}
{{- if $v.cuUp.cpus }}
{{- $_ := set $exec "affinities" (dict "main_pool_cpus" (toString $v.cuUp.cpus) "main_pool_pinning" "mask") -}}
{{- end }}
{{- $_ := set $base "expert_execution" $exec -}}
{{- include "firecell-cu.merge" (dict "dst" $base "src" $v.cuUp.extraConfig) | fromJson | toYaml -}}
{{- end }}
