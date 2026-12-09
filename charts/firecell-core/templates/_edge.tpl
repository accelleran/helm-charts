{{/*
Edge-site and central-side island helpers (AD-503, plan/NOTE-EDGE-CHART.md).
Kept in its own partial template to avoid merge conflicts with other chart branches.
*/}}

{{/*
AD-503 C-7: "true" when an upf.instances[] entry renders its workload (Deployment, Service,
ConfigMap, HA checks, remote-node policy). Default true when `deploy` is unset; false keeps the
instance in the SMF's upf_pool and upfs without deploying it in this release (for example an edge
UPF listed by the central SMF). Context: an upf.instances[] map.
*/}}
{{- define "firecell-5gc.upfInstanceDeployed" -}}
{{- if or (not (hasKey . "deploy")) (eq (include "firecell-5gc.flag" (list .deploy true)) "true") -}}
true
{{- end -}}
{{- end }}
