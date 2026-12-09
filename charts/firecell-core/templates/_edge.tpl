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

{{/*
AD-503 C-6: annotations block for a LoadBalancer Service (Cilium LB-IPAM or MetalLB, plus any
explicit extra annotations). Never emits an empty lbipam.cilium.io/ips (Cilium rejects it).
dict keys: ctx (root), ip (string), pool (MetalLB pool name, default firecell-cp-pool), extra (map).
*/}}
{{- define "firecell-5gc.lbAnnotations" -}}
{{- $ann := deepCopy (.extra | default dict) -}}
{{- $ip := toString (.ip | default "") -}}
{{- $cilium := eq (include "firecell-5gc.lbProvider" .ctx) "cilium" -}}
{{- if $cilium -}}
{{- if ne $ip "" -}}
{{- $_ := set $ann "lbipam.cilium.io/ips" $ip -}}
{{- end -}}
{{- else -}}
{{- $_ := set $ann "metallb.universe.tf/address-pool" (.pool | default "firecell-cp-pool") -}}
{{- if ne $ip "" -}}
{{- $_ := set $ann "metallb.universe.tf/loadBalancerIPs" $ip -}}
{{- end -}}
{{- end -}}
{{- if $ann -}}
annotations:
  {{- range $k, $v := $ann }}
  {{ $k }}: {{ $v | toString | quote }}
  {{- end }}
{{- end -}}
{{- end }}

{{/*
AD-503 C-6 (F24): extra DNS names and IP addresses for the UDSF SBI certificate.
Context: root. Returns YAML lists (empty list when unset).
*/}}
{{- define "firecell-5gc.udsfExtraDnsNames" -}}
{{- $tls := dig "tls" dict .Values.udsf | default dict -}}
{{- toYaml ($tls.extraDnsNames | default list) -}}
{{- end }}

{{- define "firecell-5gc.udsfExtraIps" -}}
{{- $tls := dig "tls" dict .Values.udsf | default dict -}}
{{- toYaml ($tls.extraIpAddresses | default list) -}}
{{- end }}
