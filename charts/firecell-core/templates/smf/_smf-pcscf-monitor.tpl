{{/*
SMF env for P-CSCF failure detection (coreConfig.ims.pcscfMonitor; cn5g-smf SMF_PCSCF_MONITOR,
TS 23.380 5.8.3). mode none (default): renders nothing, so the SMF Deployment is unchanged.
sipOptions: SMF_PCSCF_MONITOR plus the numbers that are set (ranges as the SMF checks them; the
SMF would fall back to its default on a bad value, the chart refuses it instead) and the port.
Output starts with a newline, for `{{- include ... }}` in the env list (12 spaces).
*/}}
{{- define "firecell-5gc.smfPcscfMonitorEnv" -}}
{{- $m := ((.Values.coreConfig.ims).pcscfMonitor) | default dict }}
{{- $mode := toString ($m.mode | default "none") }}
{{- if not (has $mode (list "none" "sipOptions")) }}
{{- fail (printf "coreConfig.ims.pcscfMonitor.mode must be none or sipOptions (got %s)" $mode) }}
{{- end }}
{{- if eq $mode "sipOptions" }}
{{- $port := $m.port | default .Values.ims.pcscf.bindPort | default 5060 }}
{{- $nums := list
      (list "intervalMs" "SMF_PCSCF_MONITOR_INTERVAL_MS" $m.intervalMs 1000 60000)
      (list "misses" "SMF_PCSCF_MONITOR_MISSES" $m.misses 1 10)
      (list "port" "SMF_PCSCF_MONITOR_PORT" $port 1 65535)
      (list "timeoutMs" "SMF_PCSCF_MONITOR_TIMEOUT_MS" $m.timeoutMs 100 60000)
      (list "restorePerS" "SMF_PCSCF_MONITOR_RESTORE_PER_S" $m.restorePerS 1 1000) }}
            # P-CSCF failure detection (TS 23.380 5.8.3): SIP OPTIONS to the P-CSCF address(es);
            # a failed P-CSCF makes the SMF send its IMS PDU sessions a P-CSCF update.
            - name: SMF_PCSCF_MONITOR
              value: "sipOptions"
{{- range $nums }}
{{- $v := index . 2 }}
{{- if and (not (kindIs "invalid" $v)) (ne (toString $v) "") }}
{{- if or (not (regexMatch "^[0-9]{1,5}$" (toString $v))) (lt (int $v) (index . 3)) (gt (int $v) (index . 4)) }}
{{- fail (printf "coreConfig.ims.pcscfMonitor.%s must be %d to %d (got %v)" (index . 0) (index . 3) (index . 4) $v) }}
{{- end }}
            - name: {{ index . 1 }}
              value: {{ $v | toString | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}
