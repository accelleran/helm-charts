{{/*
Static routes for a Multus static-IPAM NAD (CNI "static" IPAM "routes").
Renders ,"routes": [...] after the addresses list, or nothing when the list is
empty, so a NAD without routes renders exactly as before.
Each entry: {dst: <IPv4 or IPv6 CIDR>, gw: <IP of the same family>}. A route to a
network behind a router on the same segment, e.g. an external gNB subnet behind
the host bridge address, so the route survives every pod restart instead of
being added by hand. Values that CNI would refuse at pod start (a bad address, a
family mismatch, a default route that clashes with eth0, a duplicate dst) fail
the render instead of leaving the pod in ContainerCreating.
Args: dict "routes" <list> "key" <values path, for the error message>.
*/}}
{{- define "firecell-5gc.nadIpamRoutes" -}}
{{- $routes := .routes | default list -}}
{{- if not (kindIs "slice" $routes) -}}
{{- fail (printf "%s must be a list of {dst, gw}" .key) -}}
{{- end -}}
{{- $v4 := `((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])` -}}
{{- $v6 := `[0-9a-fA-F]{0,4}(:[0-9a-fA-F]{0,4}){2,7}` -}}
{{- $seen := dict -}}
{{- if $routes -}}
,
        "routes": [
{{- range $i, $r := $routes }}
{{- if not (kindIs "map" $r) }}
{{- fail (printf "%s[%d] must be a map with dst and gw" $.key $i) }}
{{- end }}
{{- if not (and $r.dst $r.gw) }}
{{- fail (printf "%s[%d] needs both dst and gw" $.key $i) }}
{{- end }}
{{- $dst := toString $r.dst }}
{{- $gw := toString $r.gw }}
{{- $dstV4 := regexMatch (printf `^%s/([0-9]|[12][0-9]|3[0-2])$` $v4) $dst }}
{{- $dstV6 := regexMatch (printf `^%s/([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8])$` $v6) $dst }}
{{- if not (or $dstV4 $dstV6) }}
{{- fail (printf "%s[%d].dst %q is not an IPv4 or IPv6 CIDR" $.key $i $dst) }}
{{- end }}
{{- if regexMatch `/0$` $dst }}
{{- fail (printf "%s[%d].dst %q is a default route; it would clash with the pod's eth0 default route" $.key $i $dst) }}
{{- end }}
{{- if and $dstV4 (not (regexMatch (printf `^%s$` $v4) $gw)) }}
{{- fail (printf "%s[%d].gw %q is not an IPv4 address (dst %s is IPv4)" $.key $i $gw $dst) }}
{{- end }}
{{- if and $dstV6 (not (regexMatch (printf `^%s$` $v6) $gw)) }}
{{- fail (printf "%s[%d].gw %q is not an IPv6 address (dst %s is IPv6)" $.key $i $gw $dst) }}
{{- end }}
{{- if hasKey $seen $dst }}
{{- fail (printf "%s[%d].dst %s is listed twice" $.key $i $dst) }}
{{- end }}
{{- $_ := set $seen $dst true }}
{{- if $i }},{{ end }}
          { "dst": {{ $dst | quote }}, "gw": {{ $gw | quote }} }
{{- end }}
        ]
{{- end -}}
{{- end -}}
