{{/*
When holderLabeler.enabled, warm-standby Services select firecell.io/lease=holder
so the standby can be Ready without taking traffic (NOTE-WL-LBL / AD-511).
*/}}
{{- define "firecell-5gc.holderLabelSelector" -}}
{{- $hl := .root.Values.holderLabeler | default dict -}}
{{- if ($hl.enabled | default false) }}
firecell.io/lease: holder
{{- end -}}
{{- end -}}
