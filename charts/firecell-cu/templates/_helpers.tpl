{{/*
Namespace for every object.
*/}}
{{- define "firecell-cu.namespace" -}}
{{- .Values.global.namespace | default .Release.Namespace -}}
{{- end }}

{{/*
Common labels. Pass (dict "root" $ "component" "cu-cp").
*/}}
{{- define "firecell-cu.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ .root.Chart.Name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
app.kubernetes.io/part-of: firecell-ran
{{- with .component }}
app.kubernetes.io/component: {{ . }}
{{- end }}
{{- end }}

{{/*
Image for a component. Pass (dict "root" $ "image" <override>).
*/}}
{{- define "firecell-cu.image" -}}
{{- $img := .image | default .root.Values.global.image -}}
{{- if not $img }}
{{- fail "global.image (or a component image override) is required" }}
{{- end }}
{{- $img -}}
{{- end }}

{{/*
E1 target address for CU-UP.
*/}}
{{- define "firecell-cu.cuCpAddress" -}}
{{- .Values.cuUp.cuCpAddress | default (printf "%s.%s.svc.cluster.local" .Values.cuCpService.name (include "firecell-cu.namespace" .)) -}}
{{- end }}

{{/*
Pod scheduling block. Pass (dict "root" $ "nodeSelector" <map> "tolerations" <list>).
*/}}
{{- define "firecell-cu.scheduling" -}}
{{- $ns := .nodeSelector | default .root.Values.global.nodeSelector }}
{{- $tol := .tolerations | default .root.Values.global.tolerations }}
{{- with .root.Values.global.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $ns }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $tol }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Recursive map merge: src wins, nested maps merge, everything else (lists,
scalars, false, 0, "") replaces. Sprig mergeOverwrite skips zero values, so an
override could never turn a default true into false. Returns JSON.
Pass (dict "dst" <map> "src" <map>).
*/}}
{{- define "firecell-cu.merge" -}}
{{- $out := deepCopy (.dst | default dict) -}}
{{- range $k, $v := (.src | default dict) }}
{{- $cur := get $out $k }}
{{- if and (kindIs "map" $v) (kindIs "map" $cur) }}
{{- $_ := set $out $k (include "firecell-cu.merge" (dict "dst" $cur "src" $v) | fromJson) }}
{{- else }}
{{- $_ := set $out $k $v }}
{{- end }}
{{- end }}
{{- toJson $out -}}
{{- end }}

{{/*
IP part of an address/prefix.
*/}}
{{- define "firecell-cu.ip" -}}
{{- first (splitList "/" (toString .)) -}}
{{- end }}

{{/*
netopeer2 log level for NETCONF_VERBOSITY: error, warning, info, debug or 0-3. Pass the value.
*/}}
{{- define "firecell-cu.netconfVerbosity" -}}
{{- $v := toString . | lower -}}
{{- if not (has $v (list "error" "warning" "info" "debug" "0" "1" "2" "3")) -}}
{{- fail (printf "netconfVerbosity %q: use error, warning, info, debug or 0-3" $v) -}}
{{- end -}}
{{- $v -}}
{{- end }}

{{/*
O1 NETCONF settings. Every helper below takes (dict "netconf" <o1.netconf map>
"name" <element name> "path" <values path, e.g. o1.netconf> "root" $).
*/}}

{{/*
Refuses O1 NETCONF values the element would not take, so that the mistake shows when the
chart renders and not later as NETCONF that stays off. The form of a password hash and the
length of a password are left to the element, which logs an ERROR.
*/}}
{{- define "firecell-cu.o1NetconfCheck" -}}
{{- $n := .netconf | default dict -}}
{{- $p := .path -}}
{{- $strings := list "existingSecret" "group" "listenAddress" "password" "username" -}}
{{- $bools := list "keepRsaHostKey" "nacm" "requireSecret" -}}
{{- $known := concat $strings $bools (list "authorizedKeys") | sortAlpha -}}
{{- range $k, $v := $n }}
{{- if not (has $k $known) }}
{{- fail (printf "%s.%s: unknown key (known: %s)" $p $k (join ", " $known)) }}
{{- end }}
{{- if and (has $k $strings) (not (kindIs "invalid" $v)) (not (kindIs "string" $v)) }}
{{- fail (printf "%s.%s must be a string; quote it (got %v)" $p $k $v) }}
{{- end }}
{{- if and (has $k $bools) (not (kindIs "invalid" $v)) (not (kindIs "bool" $v)) }}
{{- fail (printf "%s.%s must be true or false (got %v)" $p $k $v) }}
{{- end }}
{{- end }}
{{- with $n.authorizedKeys }}
{{- if not (or (kindIs "string" .) (kindIs "slice" .)) }}
{{- fail (printf "%s.authorizedKeys must be a string (one key per line) or a list of strings" $p) }}
{{- end }}
{{- $found := false }}
{{- range $l := splitList "\n" (include "firecell-cu.o1NetconfKeys" .) }}
{{- $t := trim $l }}
{{- if and $t (not (hasPrefix "#" $t)) }}
{{- $found = true }}
{{- if not (regexMatch "^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))[ \t]+[A-Za-z0-9+/]+=*([ \t].*)?$" $t) }}
{{- fail (printf "%s.authorizedKeys: %q is not \"<type> <base64 key> [comment]\" with type ssh-ed25519, ssh-rsa or ecdsa-sha2-nistp256/384/521; the element does not take options (from=, command=, ...)" $p (trunc 40 $t)) }}
{{- end }}
{{- end }}
{{- end }}
{{- if and (not $found) (not $n.password) }}
{{- fail (printf "%s.authorizedKeys has no key line, and there is no password" $p) }}
{{- end }}
{{- end }}
{{- with $n.username }}
{{- if or (not (regexMatch "^[A-Za-z0-9._-]{1,64}$" .)) (eq . "root") }}
{{- fail (printf "%s.username %q: letters, digits, . _ - only, at most 64 characters, not root" $p .) }}
{{- end }}
{{- end }}
{{- with $n.password }}
{{- $pw := include "firecell-cu.o1NetconfPassword" . }}
{{- if or (not (trim $pw)) (regexMatch "[\r\n]" $pw) }}
{{- fail (printf "%s.password must be one line that is not blank" $p) }}
{{- end }}
{{- end }}
{{- with $n.group }}
{{- if not (has . (list "admin" "operator" "read-only")) }}
{{- fail (printf "%s.group %q: use admin, operator or read-only" $p .) }}
{{- end }}
{{- end }}
{{- with $n.listenAddress }}
{{- $octet := "(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])" }}
{{- if not (or (regexMatch (printf "^(%s\\.){3}%s$" $octet $octet) .) (and (contains ":" .) (regexMatch "^[0-9A-Fa-f:.]{2,45}$" .) (regexMatch ":.*:" .) (not (contains ":::" .)))) }}
{{- fail (printf "%s.listenAddress %q is not an IPv4 or IPv6 address" $p .) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
The password without the newlines at its end, which --set-file and "password: |" leave there.
*/}}
{{- define "firecell-cu.o1NetconfPassword" -}}
{{- regexReplaceAll "[\r\n]+$" (. | default "") "" -}}
{{- end }}

{{/*
Content of authorized_keys: the string, or the list one key per line.
*/}}
{{- define "firecell-cu.o1NetconfKeys" -}}
{{- if kindIs "slice" . }}{{ join "\n" . }}{{ else }}{{ . | default "" }}{{ end -}}
{{- end }}

{{/*
Name of the Secret mounted at /etc/ocudu/o1-netconf: existingSecret, or <name>-o1-netconf
when the chart makes it (username, password or authorizedKeys set), or "". Runs the checks.
*/}}
{{- define "firecell-cu.o1NetconfSecret" -}}
{{- include "firecell-cu.o1NetconfCheck" . -}}
{{- $n := .netconf | default dict -}}
{{- $own := or $n.username $n.password $n.authorizedKeys -}}
{{- if and $n.existingSecret $own -}}
{{- fail (printf "%s: set existingSecret, or username/password/authorizedKeys for a chart-made Secret, not both" .path) -}}
{{- end -}}
{{- if and $own (not (or $n.password $n.authorizedKeys)) -}}
{{- fail (printf "%s: a chart-made Secret needs authorizedKeys or password" .path) -}}
{{- end -}}
{{- if and (or $n.existingSecret $own) (eq (toString $n.requireSecret) "false") -}}
{{- fail (printf "%s.requireSecret is false, but a Secret is set: set requireSecret to true (helm upgrade --reuse-values keeps an earlier false)" .path) -}}
{{- end -}}
{{- if $n.existingSecret }}{{ $n.existingSecret }}{{ else if $own }}{{ .name }}-o1-netconf{{ end -}}
{{- end }}

{{/*
Chart-made Secret, or nothing. The argument also carries "namespace" and "labels" (YAML).
data and not stringData: Helm then removes a key that is no longer set, such as the password
after a change to authorizedKeys.
*/}}
{{- define "firecell-cu.o1NetconfSecretObject" -}}
{{- $n := .netconf | default dict }}
{{- $name := include "firecell-cu.o1NetconfSecret" . }}
{{- if and $name (not $n.existingSecret) }}
apiVersion: v1
kind: Secret
metadata:
  name: {{ $name | quote }}
  namespace: {{ .namespace }}
  labels:
    {{- .labels | nindent 4 }}
type: Opaque
data:
  {{- with $n.username }}
  username: {{ . | b64enc | quote }}
  {{- end }}
  {{- with include "firecell-cu.o1NetconfPassword" $n.password }}
  password: {{ . | b64enc | quote }}
  checksum-salt: {{ include "firecell-cu.o1NetconfSalt" $ | b64enc | quote }}
  {{- end }}
  {{- with include "firecell-cu.o1NetconfKeys" $n.authorizedKeys }}
  authorized_keys: {{ . | b64enc | quote }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Salt of the pod annotation below, for a chart-made Secret with a password. Random when the Secret
is made, kept in it (key checksum-salt, not mounted) and read back on every later render, so that
the annotation changes only with the login. lookup finds nothing under helm template or a
client-side dry run: those render a new salt. Kept on the root context, so that the Secret and the
pod of one render have the same salt.
*/}}
{{- define "firecell-cu.o1NetconfSalt" -}}
{{- $k := printf "o1NetconfSalt/%s" .name }}
{{- if not (hasKey .root $k) }}
{{- $live := lookup "v1" "Secret" (include "firecell-cu.namespace" .root) (printf "%s-o1-netconf" .name) }}
{{- $salt := index ($live.data | default dict) "checksum-salt" | default "" | b64dec }}
{{- $_ := set .root $k ($salt | default (randAlphaNum 32)) }}
{{- end }}
{{- get .root $k -}}
{{- end }}

{{/*
Pod annotation that rolls the pod when a chart-made Secret changes: the element reads it at
start only. Nothing for an existingSecret.
*/}}
{{- define "firecell-cu.o1NetconfChecksum" -}}
{{- $n := .netconf | default dict }}
{{- if and (include "firecell-cu.o1NetconfSecret" .) (not $n.existingSecret) }}
{{- $pw := include "firecell-cu.o1NetconfPassword" $n.password }}
{{- $text := list ($n.username | default "") (include "firecell-cu.o1NetconfKeys" $n.authorizedKeys) $pw | toJson }}
{{- if $pw }}{{ $text = printf "%s/%s" (include "firecell-cu.o1NetconfSalt" .) $text }}{{ end }}
checksum/o1-netconf-secret: {{ sha256sum $text }}
{{- end }}
{{- end }}

{{/*
Environment of the O1 container; needs POD_IP earlier in the same list. O1_REQUIRE_SECRET is
true with a Secret, so that a deleted Secret keeps NETCONF off. NETCONF listens on the pod IP
and not on the image's 0.0.0.0, which includes the Multus interfaces.
*/}}
{{- define "firecell-cu.o1NetconfEnv" -}}
{{- $n := .netconf | default dict -}}
{{- if include "firecell-cu.o1NetconfSecret" . }}
- name: O1_REQUIRE_SECRET
  value: "true"
{{- else if not (kindIs "invalid" $n.requireSecret) }}
- name: O1_REQUIRE_SECRET
  value: {{ $n.requireSecret | quote }}
{{- end }}
{{- with $n.group }}
- name: O1_NETCONF_GROUP
  value: {{ . | quote }}
{{- end }}
{{- if not (kindIs "invalid" $n.nacm) }}
- name: O1_NACM_ENABLED
  value: {{ $n.nacm | quote }}
{{- end }}
{{- if not (kindIs "invalid" $n.keepRsaHostKey) }}
- name: O1_HOSTKEY_KEEP_RSA
  value: {{ $n.keepRsaHostKey | quote }}
{{- end }}
- name: NETCONF_LISTEN_ADDRESS
  value: {{ $n.listenAddress | default "$(POD_IP)" | quote }}
{{- end }}

{{/*
Secret volume mount, or nothing.
*/}}
{{- define "firecell-cu.o1NetconfMount" -}}
{{- if include "firecell-cu.o1NetconfSecret" . }}
- name: o1-netconf
  mountPath: /etc/ocudu/o1-netconf
  readOnly: true
{{- end }}
{{- end }}

{{/*
Secret volume, or nothing. optional: without the Secret the pod and the radio still start, and
only NETCONF stays off. Of a chart-made Secret only the login is mounted, not the salt.
*/}}
{{- define "firecell-cu.o1NetconfVolume" -}}
{{- $n := .netconf | default dict }}
{{- with include "firecell-cu.o1NetconfSecret" . }}
- name: o1-netconf
  secret:
    secretName: {{ . | quote }}
    optional: true
    defaultMode: 0400
    {{- if not $n.existingSecret }}
    items:
      {{- range $key, $v := dict "authorized_keys" $n.authorizedKeys "password" $n.password "username" $n.username }}
      {{- if $v }}
      - {key: {{ $key }}, path: {{ $key }}}
      {{- end }}
      {{- end }}
    {{- end }}
{{- end }}
{{- end }}

{{/*
O1 state PersistentVolumeClaim name (a string), checked. Pass (dict "v" <stateClaim> "key" <values path>).
*/}}
{{- define "firecell-cu.o1StateClaim" -}}
{{- if not (kindIs "string" .v) -}}
{{- fail (printf "%s must be a string; quote it (got %v)" .key .v) -}}
{{- end -}}
{{- .v -}}
{{- end }}
