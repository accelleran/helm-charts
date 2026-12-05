{{- /*
W-3: the SMF side of the witness SMF API (UP-7w-smf; LLD-UPF-SEAMLESS-FAILOVER §15.16,
cn5g-upf#167 ddaf4792 for the witness side). Emits JSON (fromJson) with "enabled" and,
when enabled, the validated upf.ha.witnessApi values. Fails the render on an invalid
block. Context: root.
Decisions (lane4, LLD §15.16 "Chart and galaxy (W-3)", md5 b0fd21e3): one client
identity per SMF set (per seat follows C-3); the SMF key is a site Secret in the §7.3
member layout (key.pem, key_id, optional next_key.pem, next_key_id); the witness public
keys are a site ConfigMap with witness.<key_id>.pub (PEM SPKI), current and next; a
dedicated witness CA; galaxy copies the server Secret to the witness host.
*/ -}}
{{- define "firecell-5gc.upfWitnessApi" -}}
{{- $w := dig "ha" "witnessApi" dict .Values.upf -}}
{{- if not (eq (toString ($w.enabled | default false)) "true") -}}
{{- dict "enabled" false | toJson -}}
{{- else -}}
{{- $dns := "^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$" -}}
{{- range $k := list "serverName" "clientIdentity" -}}
{{- $v := index $w $k | default "" | toString -}}
{{- if not (regexMatch $dns $v) -}}
{{- fail (printf "upf.ha.witnessApi.%s %q: a lowercase DNS name with at least one dot and no '*' (LLD-UPF-SEAMLESS-FAILOVER §15.16: no wildcards)" $k $v) -}}
{{- end -}}
{{- end -}}
{{- if eq (toString $w.serverName) (toString $w.clientIdentity) -}}
{{- fail "upf.ha.witnessApi.serverName and clientIdentity must differ: the witness and the SMF are separate TLS identities" -}}
{{- end -}}
{{- $scope := $w.identityScope | default "set" | toString -}}
{{- if ne $scope "set" -}}
{{- fail (printf "upf.ha.witnessApi.identityScope %q: only set is supported (one client identity for every SMF pod); per-seat identities follow the C-3 SMF seat design, not decided yet" $scope) -}}
{{- end -}}
{{- $to := $w.requestTimeoutMs -}}
{{- if or (kindIs "string" $to) (kindIs "invalid" $to) (kindIs "bool" $to) (lt (int64 $to) 1) (gt (int64 $to) 1000) -}}
{{- fail (printf "upf.ha.witnessApi.requestTimeoutMs %v: must be 1-1000 ms (LLD-UPF-SEAMLESS-FAILOVER §15.16: at most 1 s, the §5.7 U1 no-holder rule)" $to) -}}
{{- end -}}
{{- $port := $w.port | default 0 | int -}}
{{- if or (lt $port 1) (gt $port 65535) -}}
{{- fail (printf "upf.ha.witnessApi.port %v: must be a TCP port" $w.port) -}}
{{- end -}}
{{- range $k := list "keySecret" "witnessPublicKeysConfigMap" -}}
{{- if not (index $w $k) -}}
{{- fail (printf "upf.ha.witnessApi.%s is required with witnessApi.enabled (the site delivers the key material; the chart never generates keys)" $k) -}}
{{- end -}}
{{- end -}}
{{- $c := $w.certificates | default dict -}}
{{- $iss := $c.issuerRef | default dict -}}
{{- if not (has ($iss.kind | default "Issuer") (list "Issuer" "ClusterIssuer")) -}}
{{- fail (printf "upf.ha.witnessApi.certificates.issuerRef.kind %q: Issuer or ClusterIssuer" $iss.kind) -}}
{{- end -}}
{{- dict "enabled" true "port" $port "serverName" $w.serverName "clientIdentity" $w.clientIdentity "requestTimeoutMs" (int64 $to) "keySecret" $w.keySecret "publicKeysConfigMap" $w.witnessPublicKeysConfigMap "ownCa" (not $iss.name) "issuerName" ($iss.name | default "upf-witness-ca") "issuerKind" (ternary ($iss.kind | default "Issuer") "Issuer" (not (empty $iss.name))) "caDuration" ($c.caDuration | default "87600h") "caRenewBefore" ($c.caRenewBefore | default "720h") "tlsReader" (ne (toString (dig "tlsReader" "enabled" true $w)) "false") "duration" ($c.duration | default "24h") "renewBefore" ($c.renewBefore | default "12h") | toJson -}}
{{- end -}}
{{- end }}
