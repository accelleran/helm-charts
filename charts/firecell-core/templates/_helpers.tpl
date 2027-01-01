{{/*
Expand the name of the chart.
*/}}
{{- define "firecell-5gc.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "firecell-5gc.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "firecell-5gc.labels" -}}
helm.sh/chart: {{ include "firecell-5gc.name" . }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Values.global.pkgVersion | quote }}
app.kubernetes.io/part-of: firecell-5gc
{{- end }}

{{/*
NF-specific labels
*/}}
{{- define "firecell-5gc.nfLabels" -}}
{{ include "firecell-5gc.labels" . }}
app: {{ .nfName }}
tier: core-network
{{- end }}

{{/*
NF selector labels (used in service selectors and deployment matchLabels)
*/}}
{{- define "firecell-5gc.nfSelectorLabels" -}}
app: {{ .nfName }}
{{- end }}

{{/*
Build a full image reference: registry/image:tag
*/}}
{{- define "firecell-5gc.image" -}}
{{- printf "%s/%s:%s" .registry .image .tag }}
{{- end }}

{{/*
Image reference for a cn5g NF: registry/image:imageTag, used as-is. Empty
imageTag falls back to registry/image:<pkgVersion>.
dict: registry, image, imageTag, pkgVersion
*/}}
{{- define "firecell-5gc.nfImage" -}}
{{- if .imageTag -}}
{{- printf "%s/%s:%s" .registry .image .imageTag }}
{{- else -}}
{{- include "firecell-5gc.image" (dict "registry" .registry "image" .image "tag" .pkgVersion) }}
{{- end -}}
{{- end }}

{{/*
OAI nfs.*.host for SBI peers. hostNetwork SMF/UPF must use cluster DNS (not /etc/hosts pod IPs).
dict: ctx (root), name (service short name e.g. oai-udm), clusterDNS (bool)
*/}}
{{/*
A boolean value with a default that an explicit false keeps. Sprig's "default" treats false
as empty, so "x | default true" turned an explicit false into true (helm-charts #1912 review:
ims.pcscf.hostNetwork=false rendered hostNetwork: true).
list: value, default. Unset (nil) or "": the default. Strings false/no/0 (any case): false.
Renders "true" or "false".
*/}}
{{- define "firecell-5gc.flag" -}}
{{- $v := index . 0 -}}
{{- $d := index . 1 -}}
{{- if or (kindIs "invalid" $v) (eq (toString $v) "") -}}{{ ternary "true" "false" (eq (toString $d) "true") }}
{{- else if kindIs "bool" $v -}}{{ ternary "true" "false" $v }}
{{- else if has (lower (toString $v)) (list "false" "no" "0") -}}false
{{- else -}}true
{{- end -}}
{{- end }}

{{/*
Pod dnsConfig of a workload (global.dnsConfig, <nf>.dnsConfig; fast-recovery review R12).
dict keys:
  root   - root context
  nf     - the workload's values block; its dnsConfig wins
  parent - optional (ims for the Kamailio CSCFs, the Cx gateway and the Rx-N5 IWF)
  base   - optional dnsConfig the chart renders anyway (the hostNetwork UPF's upf.dnsServers,
           upf.dnsSearchDomains and ndots:2); the configured one is merged over it
  indent - spaces before "dnsConfig:"
The first of nf, parent, global that has a dnsConfig key that is not null is used; an empty map
there (dnsConfig: {}) turns the global one off for that workload. Allowed keys: nameservers,
searches, options (the PodDNSConfig fields). Merge with base as the kubelet merges dnsConfig into
the resolv.conf of the dnsPolicy: nameservers and searches appended without duplicates, options
by name with the configured entry winning. Option values are rendered as strings (the API type).
Nothing configured and no base: renders nothing, so the pod spec is unchanged.
*/}}
{{- define "firecell-5gc.podDnsConfig" -}}
{{- $sel := dict -}}
{{- $found := false -}}
{{- range $src := list (.nf | default dict) (.parent | default dict) (.root.Values.global | default dict) -}}
{{- if and (not $found) (kindIs "map" $src) (hasKey $src "dnsConfig") (not (kindIs "invalid" (index $src "dnsConfig"))) -}}
{{- $found = true -}}
{{- $sel = index $src "dnsConfig" -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "map" $sel) -}}
{{- fail "dnsConfig must be a map (keys nameservers, searches, options)" -}}
{{- end -}}
{{- range $k, $_ := $sel -}}
{{- if not (has $k (list "nameservers" "searches" "options")) -}}
{{- fail (printf "dnsConfig: unknown key %q (allowed: nameservers, searches, options)" $k) -}}
{{- end -}}
{{- end -}}
{{- $base := .base | default dict -}}
{{- $ns := list -}}
{{- range concat ($base.nameservers | default list) ($sel.nameservers | default list) -}}
{{- if not (has (toString .) $ns) }}{{ $ns = append $ns (toString .) }}{{ end -}}
{{- end -}}
{{- if gt (len $ns) 3 -}}
{{- fail (printf "dnsConfig.nameservers: at most 3 addresses (Kubernetes PodDNSConfig), got %d" (len $ns)) -}}
{{- end -}}
{{- $srch := list -}}
{{- range concat ($base.searches | default list) ($sel.searches | default list) -}}
{{- if not (has (toString .) $srch) }}{{ $srch = append $srch (toString .) }}{{ end -}}
{{- end -}}
{{- $opts := list -}}
{{- range $o := concat ($base.options | default list) ($sel.options | default list) -}}
{{- if not (and (kindIs "map" $o) (hasKey $o "name") $o.name) -}}
{{- fail "dnsConfig.options: every entry needs a name (and an optional value)" -}}
{{- end -}}
{{- $e := dict "name" (toString $o.name) -}}
{{- if and (hasKey $o "value") (not (kindIs "invalid" $o.value)) }}{{ $_ := set $e "value" (toString $o.value) }}{{ end -}}
{{- $next := list -}}
{{- $replaced := false -}}
{{- range $p := $opts -}}
{{- if eq $p.name $e.name }}{{ $next = append $next $e }}{{ $replaced = true }}{{ else }}{{ $next = append $next $p }}{{ end -}}
{{- end -}}
{{- if not $replaced }}{{ $next = append $next $e }}{{ end -}}
{{- $opts = $next -}}
{{- end -}}
{{- if or $ns $srch $opts -}}
{{- $i := int .indent -}}
{{- "dnsConfig:" | nindent $i -}}
{{- if $ns }}{{ "nameservers:" | nindent (int (add $i 2)) }}{{ toYaml $ns | nindent (int (add $i 4)) }}{{ end -}}
{{- if $srch }}{{ "searches:" | nindent (int (add $i 2)) }}{{ toYaml $srch | nindent (int (add $i 4)) }}{{ end -}}
{{- if $opts }}{{ "options:" | nindent (int (add $i 2)) }}{{ toYaml $opts | nindent (int (add $i 4)) }}{{ end -}}
{{- end -}}
{{- end }}

{{/*
The P-CSCF IPv4 address for the SMF (and the hostNetwork UPF config): coreConfig.ims.pcscfIpv4,
else ims.pcscf.ip when the IMS is on, else 0.0.0.0 ("no IPv4 P-CSCF"). Never "": the SMF
refuses an empty value at start.
*/}}
{{- define "firecell-5gc.pcscfIpv4" -}}
{{- $v := .Values -}}
{{- $ip := ($v.coreConfig.ims).pcscfIpv4 | default "" -}}
{{- if and (not $ip) $v.ims.enabled -}}{{- $ip = $v.ims.pcscf.ip | default "" -}}{{- end -}}
{{- $ip | default "0.0.0.0" -}}
{{- end }}

{{- define "firecell-5gc.oaiSbiHost" -}}
{{- $ctx := .ctx -}}
{{- $name := .name -}}
{{- if .clusterDNS -}}
{{- printf "%s.%s.svc.cluster.local" $name $ctx.Values.global.namespace -}}
{{- else -}}
{{- $name -}}
{{- end -}}
{{- end -}}

{{/*
ConfigMap checksum annotation — triggers pod restart on config change.
Usage: include "firecell-5gc.configChecksum" .
*/}}
{{- define "firecell-5gc.configChecksum" -}}
checksum/config: {{ include "firecell-5gc.manifestChecksum" (dict "ctx" . "text" (include (print $.Template.BasePath "/configmap.yaml") .)) }}
checksum/healthz: {{ include "firecell-5gc.manifestChecksum" (dict "ctx" . "text" (include (print $.Template.BasePath "/healthz-configmap.yaml") .)) }}
{{- end }}

{{/*
CHART-BUMP-ROLL-F1: the checksum of a rendered ConfigMap / Secret for a pod
template annotation. global.configChecksumScope:
  data (default)  sha256 of the data, binaryData and stringData of every
                  document of the render, in order (as JSON, keys sorted): a chart version bump or a label change
                  (helm.sh/chart carries .Chart.Version, app.kubernetes.io/version
                  global.pkgVersion) no longer restarts every NF; a change of the
                  configuration itself still does.
  manifest        sha256 of the whole rendered manifest, labels included (the
                  behaviour before; every chart bump rolls every NF).
Switching the scope changes every checksum once (one restart of each NF).
Usage: include "firecell-5gc.manifestChecksum" (dict "ctx" $ "text" <rendered manifest>)
*/}}
{{- define "firecell-5gc.manifestChecksum" -}}
{{- $scope := dig "configChecksumScope" "data" (.ctx.Values.global | default dict) | toString -}}
{{- if eq $scope "manifest" -}}
{{- .text | sha256sum -}}
{{- else if eq $scope "data" -}}
{{- /* Every YAML document of the render, in order (fromYaml alone keeps only the
       first: a multi-document template such as upf/configmap-oai-hostnet.yaml,
       one ConfigMap per UPF instance, would hide a change in a later one). */ -}}
{{- $docs := list -}}
{{- range $doc := regexSplit "(?m)^---[ \t]*$" .text -1 -}}
{{- $m := $doc | fromYaml -}}
{{- if and $m (not (hasKey $m "Error")) -}}
{{- $docs = append $docs (pick $m "data" "binaryData" "stringData") -}}
{{- end -}}
{{- end -}}
{{- $docs | toJson | sha256sum -}}
{{- else -}}
{{- fail (printf "global.configChecksumScope must be data or manifest (got %q)" $scope) -}}
{{- end -}}
{{- end }}

{{/*
Resolve MySQL root password: explicit non-empty .Values first, then live mysql-secrets via lookup, then "linux".
*/}}
{{- define "firecell-5gc.mysqlRootPassword" -}}
{{- $explicit := coalesce .Values.mysql.rootPassword .Values.coreConfig.database.password -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- $existing := lookup "v1" "Secret" .Values.global.namespace "mysql-secrets" -}}
{{- if and $existing $existing.data (hasKey $existing.data "root-password") -}}
{{- index $existing.data "root-password" | b64dec -}}
{{- else -}}
{{- "linux" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Resolve MySQL user: explicit non-empty .Values.mysql.user first, then live mysql-secrets via lookup, then .Values.coreConfig.database.user or "root".
*/}}
{{- define "firecell-5gc.mysqlUser" -}}
{{- if .Values.mysql.user -}}
{{- .Values.mysql.user -}}
{{- else -}}
{{- $existing := lookup "v1" "Secret" .Values.global.namespace "mysql-secrets" -}}
{{- if and $existing $existing.data (hasKey $existing.data "user") -}}
{{- index $existing.data "user" | b64dec -}}
{{- else -}}
{{- coalesce .Values.coreConfig.database.user "root" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Resolve MySQL user password: explicit non-empty .Values first, then live mysql-secrets via lookup, then "linux".
*/}}
{{- define "firecell-5gc.mysqlPassword" -}}
{{- $explicit := coalesce .Values.mysql.password .Values.mysql.rootPassword .Values.coreConfig.database.password -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- $existing := lookup "v1" "Secret" .Values.global.namespace "mysql-secrets" -}}
{{- if and $existing $existing.data (hasKey $existing.data "password") -}}
{{- index $existing.data "password" | b64dec -}}
{{- else -}}
{{- "linux" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Resolve OAI coreConfig.database.password: explicit non-empty .Values first, then live mysql-secrets via lookup, then "linux".
*/}}
{{- define "firecell-5gc.databasePassword" -}}
{{- $dbUser := coalesce .Values.coreConfig.database.user .Values.mysql.user "root" -}}
{{- $explicit := "" -}}
{{- if eq $dbUser "root" -}}
  {{- $explicit = coalesce .Values.coreConfig.database.password .Values.mysql.rootPassword .Values.mysql.password -}}
{{- else -}}
  {{- $explicit = coalesce .Values.coreConfig.database.password .Values.mysql.password .Values.mysql.rootPassword -}}
{{- end -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- $existing := lookup "v1" "Secret" .Values.global.namespace "mysql-secrets" -}}
{{- if and $existing $existing.data -}}
{{- if and (eq $dbUser "root") (hasKey $existing.data "root-password") -}}
{{- index $existing.data "root-password" | b64dec -}}
{{- else if hasKey $existing.data "password" -}}
{{- index $existing.data "password" | b64dec -}}
{{- else -}}
{{- "linux" -}}
{{- end -}}
{{- else -}}
{{- "linux" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Real liveness probe for OAI control-plane NFs via the healthz sidecar.
*/}}
{{- define "firecell-5gc.nfLivenessProbe" -}}
livenessProbe:
  httpGet:
    path: {{ .path | default "/health" }}
    port: {{ .healthPort | default 9090 }}
  {{- /* hasKey: 0 is a valid delay (a startup probe gates the liveness probe);
         `default` would turn it into 45. */}}
  initialDelaySeconds: {{ ternary .initialDelaySeconds 45 (hasKey . "initialDelaySeconds") }}
  periodSeconds: {{ .periodSeconds | default 10 }}
  failureThreshold: {{ .failureThreshold | default 6 }}
  timeoutSeconds: {{ .timeoutSeconds | default 5 }}
{{- end -}}

{{/*
Startup probe for OAI control-plane NFs via the healthz sidecar (fast-recovery
R2 / FR-7): asked every 1 s, so the pod turns Ready within about 1 s of the NF
being up, and the readiness and liveness probes start only after it passes (no
initialDelaySeconds guess). failureThreshold x 1 s is the start-up budget, in
this order:
  1. startupProbe.nf.<nf> (values), when set;
  2. else startupProbe.failureThreshold (values, default 60 s: the AMF writer-lease
     acquire budget is 30 s, plus the UDSF restore), but at least the caller's
     failureThreshold, the NF's own default (SMF 120 s for its writer-lease wait, UDSF
     restore and NRF registration; UPF 180 s).
A missing startupProbe block (helm upgrade --reuse-values from a chart without it)
keeps these defaults. The probe reads the static file the sidecar publishes (busybox
httpd), so it runs no check per probe.
dict: path, healthPort, failureThreshold, root (optional), nf (optional).
firecell-5gc.nfStartupBudget returns the number alone, for probes written inline
(the hostNetwork UPF's exec probe).
*/}}
{{- define "firecell-5gc.nfStartupProbe" -}}
startupProbe:
  httpGet:
    path: {{ .path | default "/health" }}
    port: {{ .healthPort | default 9090 }}
  periodSeconds: 1
  failureThreshold: {{ include "firecell-5gc.nfStartupBudget" . }}
  timeoutSeconds: 1
{{- end -}}

{{- define "firecell-5gc.nfStartupBudget" -}}
{{- $sp := dict -}}
{{- with .root }}{{ $sp = .Values.startupProbe | default dict }}{{ end -}}
{{- $known := list "amf" "ausf" "eir" "nef" "nrf" "nssf" "pcf" "smf" "udm" "udr" "udsf" "upf" -}}
{{- /* Every entry is checked on every call, so a value for an NF that is off fails now,
       not when that NF is turned on. null (no block, or nf: null) means no overrides. */ -}}
{{- if not (kindIs "invalid" $sp.nf) -}}
{{- if not (kindIs "map" $sp.nf) -}}
{{- fail (printf "startupProbe.nf: a map of NF keys to seconds (%s), got %v" (join ", " $known) $sp.nf) -}}
{{- end -}}
{{- range $k, $v := $sp.nf -}}
{{- if not (has $k $known) -}}
{{- fail (printf "startupProbe.nf.%s: not an NF key; one of %s" $k (join ", " $known)) -}}
{{- end -}}
{{- if not (kindIs "invalid" $v) -}}
{{- $_ := include "firecell-5gc.nfStartupBudgetValue" (list (printf "startupProbe.nf.%s" $k) $v) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $g := 60 -}}
{{- if not (kindIs "invalid" $sp.failureThreshold) -}}
{{- $g = include "firecell-5gc.nfStartupBudgetValue" (list "startupProbe.failureThreshold" $sp.failureThreshold) | int64 -}}
{{- end -}}
{{- $ft := int64 $g -}}
{{- with .failureThreshold }}{{ if gt (int64 .) $ft }}{{ $ft = int64 . }}{{ end }}{{ end -}}
{{- with .nf -}}
{{- $o := index ($sp.nf | default dict) . -}}
{{- if not (kindIs "invalid" $o) -}}
{{- $ft = include "firecell-5gc.nfStartupBudgetValue" (list (printf "startupProbe.nf.%s" .) $o) | int64 -}}
{{- end -}}
{{- end -}}
{{- $ft -}}
{{- end -}}

{{- /* (list name value): value as whole seconds 1..3600, or fail naming the value. */ -}}
{{- define "firecell-5gc.nfStartupBudgetValue" -}}
{{- $raw := index . 1 -}}
{{- $ft := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $ft) (lt (int64 $ft) 1) (gt (int64 $ft) 3600) -}}
{{- fail (printf "%s %v: the start-up budget in seconds, a whole number 1..3600" (index . 0) $raw) -}}
{{- end -}}
{{- $ft -}}
{{- end -}}

{{/*
Init container that waits for NRF to be ready.

How long it waits is one strategy, global.nrfWait.mode (read with dig, so the
commented example in values.yaml keeps the default render byte-equal):
  - block (default, today's behaviour): until the NRF answers;
  - bounded: at most global.nrfWait.timeoutSeconds (default 30, 1..600),
    then the init container exits 0 with a log line and the NF starts. Every
    NF retries its NRF registration in its heartbeat loop, so a pod that is
    restarted or rescheduled while the NRF is down (a second copy replaced
    after a server loss, a warm standby) does not stay blocked in init.
Any other mode, or a timeout out of range, fails the render.
*/}}
{{- define "firecell-5gc.nrfWaitMode" -}}
{{- $mode := dig "nrfWait" "mode" "block" (.Values.global | default dict) -}}
{{- if not (has $mode (list "block" "bounded")) -}}
{{- fail (printf "global.nrfWait.mode %q: one of block, bounded" $mode) -}}
{{- end -}}
{{- $mode -}}
{{- end -}}

{{- define "firecell-5gc.nrfWaitTimeoutSeconds" -}}
{{- $t := dig "nrfWait" "timeoutSeconds" 30 (.Values.global | default dict) -}}
{{- if not (and (or (kindIs "float64" $t) (kindIs "int" $t) (kindIs "int64" $t)) (ge (int $t) 1) (le (int $t) 600) (eq (float64 (int $t)) (float64 $t))) -}}
{{- fail (printf "global.nrfWait.timeoutSeconds %v: a whole number of seconds, 1..600" $t) -}}
{{- end -}}
{{- int $t -}}
{{- end -}}

{{- define "firecell-5gc.waitForNrf" -}}
{{- if .Values.nrf.enabled -}}
{{- $bounded := eq (include "firecell-5gc.nrfWaitMode" .) "bounded" -}}
- name: wait-for-nrf
  image: {{ .Values.global.busyboxImage | default (printf "%s/busybox:stable" .Values.global.imageRegistry) }}
  imagePullPolicy: {{ .Values.global.imagePullPolicy }}
  command:
    - /bin/sh
    - -c
    - |
      NRF_PORT="{{ .Values.nrf.sbiPort | default 8080 }}"
      NS="{{ .Values.global.namespace }}"
      {{- if $bounded }}
      WAIT_S="{{ include "firecell-5gc.nrfWaitTimeoutSeconds" . }}"
      END=$(( $(date +%s) + WAIT_S ))
      echo "Waiting for NRF HTTP port ${NRF_PORT} (at most ${WAIT_S} s, global.nrfWait.mode bounded)..."
      {{- else }}
      echo "Waiting for NRF HTTP port ${NRF_PORT}..."
      {{- end }}
      until false; do
        {{- if $bounded }}
        if [ "$(date +%s)" -ge "${END}" ]; then
          echo "NRF not reachable after ${WAIT_S} s: starting anyway (the NF retries its NRF registration)"
          exit 0
        fi
        {{- end }}
        DNS=$(awk '/^nameserver/{print $2; exit}' /etc/resolv.conf 2>/dev/null || true)
        if [ -n "${DNS}" ]; then
          IP=$(nslookup "oai-nrf.${NS}.svc.cluster.local" "${DNS}" 2>/dev/null | awk '/^Address: / { print $2; exit }')
          if [ -n "${IP}" ] && nc -z -w 1 "${IP}" "${NRF_PORT}" 2>/dev/null; then
            echo "NRF reachable at ${IP}:${NRF_PORT} (cluster DNS)"
            exit 0
          fi
        fi
        for h in "oai-nrf.${NS}.svc.cluster.local" oai-nrf; do
          if nc -z -w 1 "${h}" "${NRF_PORT}" 2>/dev/null; then
            echo "NRF reachable at ${h}:${NRF_PORT}"
            exit 0
          fi
        done
        echo "NRF not reachable yet, retrying in 1s..."
        sleep 1
      done
{{- end }}
{{- end }}

{{/*
Init container that waits for UDSF SBI when stateless mode is enabled.
*/}}
{{- define "firecell-5gc.waitForUdsf" -}}
- name: wait-for-udsf
  image: {{ .Values.global.busyboxImage | default (printf "%s/busybox:stable" .Values.global.imageRegistry) }}
  imagePullPolicy: {{ .Values.global.imagePullPolicy }}
  command:
    - /bin/sh
    - -c
    - |
      UDSF_PORT="{{ .Values.udsf.sbiPort | default 8080 }}"
      NS="{{ .Values.global.namespace }}"
      SVC="{{ .Values.udsf.serviceName | default "oai-udsf" }}"
      echo "Waiting for UDSF HTTP port ${UDSF_PORT}..."
      until false; do
        DNS=$(awk '/^nameserver/{print $2; exit}' /etc/resolv.conf 2>/dev/null || true)
        if [ -n "${DNS}" ]; then
          IP=$(nslookup "${SVC}.${NS}.svc.cluster.local" "${DNS}" 2>/dev/null | awk '/^Address: / { print $2; exit }')
          if [ -n "${IP}" ] && nc -z -w 1 "${IP}" "${UDSF_PORT}" 2>/dev/null; then
            echo "UDSF reachable at ${IP}:${UDSF_PORT} (cluster DNS)"
            exit 0
          fi
        fi
        for h in "${SVC}.${NS}.svc.cluster.local" "${SVC}.${NS}" "${SVC}"; do
          if nc -z -w 1 "${h}" "${UDSF_PORT}" 2>/dev/null; then
            echo "UDSF reachable at ${h}:${UDSF_PORT}"
            exit 0
          fi
        done
        echo "UDSF not reachable, retrying in 1s..."
        sleep 1
      done
{{- end }}

{{/*
UDSF Redis client address (udsf.redis.mode, LLD-REDIS-HA §9.1 / RH-14). Emits
YAML with mode, host and port. Callers:
  include "firecell-5gc.udsfRedisAddr" . | fromYaml
  standalone (default) the chart's udsf-redis Deployment and Service, as before
  external             udsf.redis.external.host: one master-only Redis
  sentinel-sidecar     127.0.0.1: the HAProxy sidecar in the UDSF pod (RH-4 b3)
The port is udsf.redis.port in every mode (in sentinel-sidecar the sidecar
listens on it). Runs firecell-5gc.udsfRedisValidate first.
*/}}
{{- define "firecell-5gc.udsfRedisAddr" -}}
{{- include "firecell-5gc.udsfRedisValidate" . -}}
{{- $r := .Values.udsf.redis -}}
{{- $mode := $r.mode | default "standalone" -}}
{{- $w4 := eq ($r.layout | default "standalone") "statefulset" -}}
{{- /* W-4a: layout statefulset uses the sentinel-sidecar client path to the
       chart's own copies; waitMs, nfWideDurable and the good_slaves check
       follow udsf.redis.durability (W-4 §3), not their own keys. */ -}}
{{- if $w4 }}
mode: sentinel-sidecar
layout: statefulset
host: "127.0.0.1"
instances:
{{- include "firecell-5gc.udsfRedisW4Instances" . | nindent 0 }}
waitMs: {{ ternary 200 0 (eq ($r.durability | default "a") "b") }}
nfWideDurable: {{ eq ($r.durability | default "a") "b" }}
goodSlaves: {{ eq ($r.durability | default "a") "b" }}
{{- else }}
mode: {{ $mode }}
layout: standalone
{{- if eq $mode "external" }}
host: {{ $r.external.host | toString | quote }}
{{- else if eq $mode "sentinel-sidecar" }}
host: "127.0.0.1"
instances:
{{- range (($r.sentinel | default dict).instances | default list) }}
- {{ . | toString | quote }}
{{- end }}
waitMs: {{ ($r.sentinel | default dict).waitMs | default 0 | int64 }}
nfWideDurable: {{ eq (($r.sentinel | default dict).nfWideDurable | toString) "true" }}
goodSlaves: true
{{- else }}
host: udsf-redis
{{- end }}
{{- end }}
port: {{ $r.port | default 6379 | toString | quote }}
{{- end }}

{{/*
Fails the render on an invalid udsf.redis block (unknown mode, missing host or
instances, auth that cannot work).
*/}}
{{- define "firecell-5gc.udsfRedisValidate" -}}
{{- include "firecell-5gc.udsfStoreModeValidate" . -}}
{{- $r := .Values.udsf.redis -}}
{{- $mode := $r.mode | default "standalone" -}}
{{- $auth := $r.auth | default dict -}}
{{- $persist := $r.persistence | default dict -}}
{{- if eq $mode "sentinel-client" -}}
{{- fail "udsf.redis.mode sentinel-client needs the UDSF Sentinel client (lane3), not supported yet; use sentinel-sidecar" -}}
{{- else if eq $mode "external" -}}
{{- $host := (($r.external | default dict).host | default "") | toString -}}
{{- if not $host -}}
{{- fail "udsf.redis.mode external needs udsf.redis.external.host (one master-only Redis host)" -}}
{{- end -}}
{{- if contains ":" $host -}}
{{- fail (printf "udsf.redis.external.host %q: give the host only, without ':' (no host:port, no IPv6 literal); the port is udsf.redis.port" $host) -}}
{{- end -}}
{{- if not (regexMatch "^[A-Za-z0-9._-]+$" $host) -}}
{{- fail (printf "udsf.redis.external.host %q: only letters, digits and . _ - are allowed (a host name or an IPv4 address)" $host) -}}
{{- end -}}
{{- end -}}
{{- include "firecell-5gc.udsfRedisW4Validate" . -}}
{{- $w4 := eq ($r.layout | default "standalone") "statefulset" -}}
{{- if or (eq $mode "sentinel-sidecar") $w4 -}}
{{- $s := $r.sentinel | default dict -}}
{{- if not $w4 -}}
{{- $instances := $s.instances | default list -}}
{{- if not $instances -}}
{{- fail "udsf.redis.mode sentinel-sidecar needs udsf.redis.sentinel.instances (host:port of each Redis instance, the sidecar backends)" -}}
{{- end -}}
{{- range $instances -}}
{{- /* FIXME(limitation): no IPv6 literals in instances; the init container and the post-flight hook split host:port on the last colon. */ -}}
{{- if not (regexMatch "^[A-Za-z0-9._-]+:[0-9]+$" (toString .)) -}}
{{- fail (printf "udsf.redis.sentinel.instances entry %q: must be host:port (a host name or an IPv4 address)" (toString .)) -}}
{{- end -}}
{{- /* The sidecar re-resolves names with its own DNS client, which does not use the resolv.conf search list: a short name resolves at start (libc) and goes to MAINT about 30 s later. */ -}}
{{- if not (contains "." (regexReplaceAll ":[0-9]+$" (toString .) "")) -}}
{{- fail (printf "udsf.redis.sentinel.instances entry %q: the host must be a fully qualified name (e.g. redis-0.<namespace>.svc.cluster.local) or an IPv4 address; HAProxy's run-time resolver does not use the resolv.conf search list" (toString .)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $sc := $s.sidecar | default dict -}}
{{- if not $sc.image -}}
{{- fail "udsf.redis.mode sentinel-sidecar needs udsf.redis.sentinel.sidecar.image" -}}
{{- end -}}
{{- $inter := $sc.checkInterval | default "" | toString -}}
{{- if not (regexMatch "^[0-9]+(us|ms|s|m)?$" $inter) -}}
{{- fail (printf "udsf.redis.sentinel.sidecar.checkInterval %q: must be an HAProxy delay such as 500ms" $inter) -}}
{{- end -}}
{{- $mon := $sc.monitorPort | default 0 | int -}}
{{- if or (lt $mon 1) (gt $mon 65535) -}}
{{- fail (printf "udsf.redis.sentinel.sidecar.monitorPort %v: must be a TCP port (1-65535)" $sc.monitorPort) -}}
{{- end -}}
{{- if has $mon (list (int $r.port) (int $.Values.udsf.sbiPort) (int $.Values.udsf.fcaps.mnsPort)) -}}
{{- fail (printf "udsf.redis.sentinel.sidecar.monitorPort %d is already used in the UDSF pod (udsf.redis.port, udsf.sbiPort or udsf.fcaps.mnsPort)" $mon) -}}
{{- end -}}
{{- $rp := $sc.readinessProbe | default dict -}}
{{- if not (and $rp.periodSeconds $rp.failureThreshold $rp.timeoutSeconds) -}}
{{- fail "udsf.redis.sentinel.sidecar.readinessProbe needs periodSeconds, failureThreshold and timeoutSeconds" -}}
{{- end -}}
{{- $grace := $s.adoptionGraceMs -}}
{{- if or (kindIs "string" $grace) (kindIs "invalid" $grace) (kindIs "bool" $grace) (lt (int64 $grace) 1) -}}
{{- fail (printf "udsf.redis.sentinel.adoptionGraceMs %v: must be a positive number of milliseconds (3000 on Redis HA sites, LLD-REDIS-HA RH-21)" $grace) -}}
{{- end -}}
{{- $sendBased := eq ($s.sendBasedRenewSchedule | toString) "true" -}}
{{- $minGrace := ternary 3000 4500 $sendBased -}}
{{- if lt (int64 $grace) (int64 $minGrace) -}}
{{- fail (printf "udsf.redis.sentinel.adoptionGraceMs %v is below %d: LLD-REDIS-HA RH-21 needs 4500 ms, or 3000 ms only when every lease-holding NF runs the send-based renew schedule (udsf.redis.sentinel.sendBasedRenewSchedule: true, RH-22)" $grace $minGrace) -}}
{{- end -}}
{{- if not $w4 -}}
{{- $waitMs := $s.waitMs -}}
{{- if or (kindIs "string" $waitMs) (kindIs "invalid" $waitMs) (kindIs "bool" $waitMs) (lt (int64 $waitMs) 0) (ge (int64 $waitMs) 1000) -}}
{{- fail (printf "udsf.redis.sentinel.waitMs %v: must be 0-999 ms, below the 1 s Redis read timeout (LLD-REDIS-HA C-3, RH-29: 200)" $waitMs) -}}
{{- end -}}
{{- if and (eq ($s.nfWideDurable | toString) "true") (eq (int64 $waitMs) 0) -}}
{{- fail "udsf.redis.sentinel.nfWideDurable: true needs waitMs > 0 (LLD-REDIS-HA LR-1 item 6: the UDSF refuses to start with UDSF_NFWIDE_DURABLE=true and UDSF_WAIT_MS=0)" -}}
{{- end -}}
{{- /* RH-2 and RH-7 are outside this chart; the operator states them. */ -}}
{{- if ne ($s.writeFenceAcknowledged | toString) "true" -}}
{{- fail "udsf.redis.mode sentinel-sidecar needs udsf.redis.sentinel.writeFenceAcknowledged: true. Set it only when (1) every Redis instance runs min-replicas-to-write >= 1 with min-replicas-max-lag (LLD-REDIS-HA RH-2), so an isolated old primary refuses writes, and (2) the UDSF build runs WAIT after the lease scripts (LLD-REDIS-HA RH-7). Without both, a sidecar can route to an isolated old primary and accept lease writes that are lost after the failover. Note: the sidecar check needs min_slaves_good_slaves >= 1 (RH-23), and Redis prints that field only when min-replicas-to-write is set, so without RH-2 no instance passes and the sidecar is never ready (fail-closed)" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if not (has $mode (list "standalone" "external" "sentinel-sidecar")) -}}
{{- fail (printf "udsf.redis.mode %q is unknown: use standalone, external or sentinel-sidecar (sentinel-client is not supported yet)" $mode) -}}
{{- end -}}
{{- if and (ne $mode "standalone") $persist.enabled -}}
{{- fail (printf "udsf.redis.persistence.enabled applies to mode standalone only (the chart's udsf-redis); mode %s uses a Redis outside this chart" $mode) -}}
{{- end -}}
{{- if and (eq $mode "standalone") $auth.existingSecret -}}
{{- fail "udsf.redis.auth.existingSecret is set with mode standalone: the chart's udsf-redis runs without requirepass, so the UDSF AUTH would fail; use auth with mode external or sentinel-sidecar" -}}
{{- end -}}
{{- if and $auth.existingSecret (not $auth.passwordKey) -}}
{{- fail "udsf.redis.auth.existingSecret is set but udsf.redis.auth.passwordKey is empty" -}}
{{- end -}}
{{- end }}

{{/*
Sidecar that serves /health (default port 9090) with busybox httpd.
Runs /scripts/check.sh every 2 s; /health returns 200 if it exited 0, 404 otherwise.
On SIGTERM it exits 0 once /health is gone (the NF stopped serving), at most 5 s
later, instead of waiting for the SIGKILL at the end of the grace period.

Optional dict key healthPort — required when multiple hostNetwork pods share a node.

Optional dict key readyFile (fast-recovery Q2, "ready means serving"): the marker
file the NF publishes while it serves (env NF_READY_FILE in the NF container,
the nf-ready emptyDir mounted in both containers). The sidecar also publishes
/ready: check.sh passed AND, when readyFile is set, the marker exists. Without
readyFile /ready mirrors /health. Only the readiness probe should read /ready;
the startup and liveness probes stay on /health, so a pod that is up but not
serving (lease not held yet, demotion, shutdown) leaves the Service endpoints
without being restarted.

Optional dict key standbyFile (warm standby, WS-6 liveness): the file the NF
touches on every poll while it waits for the UDSF writer lease (env
NF_STANDBY_FILE in the NF container, same nf-ready emptyDir). The sidecar also
publishes /alive: /health passes OR the standby file is at most 30 s old
(above the http_request_timeout of a blocking UDSF attempt; with warm standby the
render refuses coreConfig.httpRequestTimeoutMs of 30000 or more).
WS-F4: with standbyFile the sidecar reads the file's mtime before the clock and
counts up to 5 s in the future as fresh (a throttled pass took 3-4 s on fc-ha,
11 Dec, so the NF's touch between the two reads gave -1/-2 s and dropped /ready
and /alive), and its CPU limit is 50m instead of 10m.
Without standbyFile /alive mirrors /health. In warm-standby mode the startup
and liveness probes read /alive: an active NF keeps the /health liveness, a
standby stays alive while its wait loop polls, a hung wait loop goes stale.

Optional dict key leaseLabelsFile (warm standby W3H, needs readyFile): the
downward-API file with the pod's own labels (metadata.labels, volume from
firecell-5gc.podLabelsVolume, mounted read-only into this sidecar at the file's
directory). Both replicas are Ready while alive; the Services select only the
pod that the NF itself labels firecell.io/lease=holder. /ready then is:
  - the file has the line firecell.io/lease="holder": /health passes AND the
    ready marker exists (the /ready rule above, unchanged for the holder);
  - the file is readable and has no such line: /alive passes (a waiting
    standby is Ready, so a rollout with maxUnavailable 1 can progress);
  - the file is missing or unreadable: not Ready (fail closed);
  - with global.healthzHolderReady=marker (default labels = the rules above): also
    /health passes AND the ready marker exists is Ready whatever the file shows. The
    file lags the holder PATCH (up to the kubelet sync period): with labels, a
    just-granted holder whose standby-answered file went stale (its lease attempts were
    answered 503 during a partition) is not Ready until the file catches up (42 s on
    fc-ha, 14 Dec: the phones' Service Requests found no SMF endpoint).
The lease stays the only authority: a stale holder label (a pod that came
back after a partition, or an NF that died before it removed the label) has
no ready marker (the NF removes a stale marker at start and publishes it only
while it holds the lease and serves), so that pod is not Ready and gets no
traffic although the Service selects it.
FIXME(limitation): the kubelet rewrites the downward-API file on its pod sync,
so the file can lag the API object (measured in kind v1.37: 1.8 s after a
label add, 0.7 s after a removal; the bound is the kubelet sync period,
--sync-frequency, default 1 min, plus its cache delay). Order required of the
NF (agreed for the NF side):
  - on grant: publish the ready marker first, then set the label and the
    deletion-cost annotation (one JSON merge patch);
  - on lease loss, demotion or SIGTERM: (1) AM-3 (1)-(3) locally: delete the
    N2 address, clear the ready marker, close the listener; (2) then the JSON
    merge patch that sets the label and annotation to null (about 1 s, best
    effort); (3) then release the lease.
The successor strips another pod's label with the same null merge patch, so a
key that is already gone is a no-op update, not an error.
With that order, once the file shows the holder line (any holder for longer
than the file lag) clearing the marker makes the pod not Ready at once (the
readiness probe reads a local file, failureThreshold 1 in warm-standby mode),
before the label PATCH lands. Between clearing the marker and the EndpointSlice
update (PATCH plus controller, about 1-2 s) the pod is still selected but not
Ready, which matters only for a Service with publishNotReadyAddresses true;
the chart renders it false on oai-amf-n2 in warm-standby mode unless the user
set it explicitly.
Residual: a pod that loses the lease within the file lag after it set the
label (the file does not show the holder line yet) falls back to the /alive
rule and stays Ready, and selected, until the label PATCH or the file refresh
lands, whichever is first (about 1-2 s). If that PATCH also fails (API server
unreachable), it lasts until the next holder strips the label (about one lease
TTL plus a poll), the NF removes its own label at restart, or the file catches
up.
Optional dict key takeoverReadyGraceS (WS1-F1, with leaseLabelsFile; whole seconds
0..30, 0 or absent = the loop above, rendered unchanged): a standby that is Ready
when the labels file first shows its holder line, and whose NF has published the
ready marker, keeps /ready for at most that many seconds while check.sh still
fails (a just-promoted NF needs a moment before its health check answers, and one
pass of this loop takes up to a few seconds). Without the marker the holder is not
Ready at once, as above; a pod that was not Ready before it became the holder gets
no grace.

Usage:
  {{- include "firecell-5gc.healthzSidecar" (dict "Values" .Values "nfName" "amf" "healthPath" "/namf-comm/v1/health") | nindent 8 }}
*/}}
{{- define "firecell-5gc.healthzSidecar" -}}
{{- $graceS := 0 -}}
{{- with .takeoverReadyGraceS -}}
{{- $graceS = include "firecell-5gc.wholeNumber" . -}}
{{- if or (eq (toString $graceS) "") (lt (int64 $graceS) 0) (gt (int64 $graceS) 30) -}}
{{- fail (printf "healthzSidecar (%s): takeoverReadyGraceS must be whole seconds 0..30 (got %v)" $.nfName .) -}}
{{- end -}}
{{- $graceS = int64 $graceS -}}
{{- end -}}
{{- $hrGlobal := .Values.global | default dict }}
{{- $holderReady := "labels" }}
{{- if not (kindIs "invalid" (index $hrGlobal "healthzHolderReady")) }}
{{- $holderReady = index $hrGlobal "healthzHolderReady" }}
{{- end }}
{{- if not (has $holderReady (list "labels" "marker")) }}
{{- fail (printf "global.healthzHolderReady must be labels or marker (got %v)" $holderReady) }}
{{- end }}
{{- $healthPort := .healthPort | default 9090 }}
{{- $omitHealthzPort := .omitContainerPort | default false }}
{{- if and .probeFile (or (not .readyFile) (ne (dir .probeFile) (dir .readyFile))) }}
{{- fail (printf "healthzSidecar (%s): probeFile must be in the ready-marker volume (dir of readyFile)" .nfName) }}
{{- end }}
{{- if and .leaseLabelsFile (not .readyFile) }}
{{- fail (printf "healthzSidecar (%s): leaseLabelsFile needs readyFile (the holder is Ready only with the ready marker)" .nfName) }}
{{- end }}
- name: healthz
  image: {{ .Values.global.busyboxImage | default (printf "%s/busybox:stable" .Values.global.imageRegistry) }}
  imagePullPolicy: {{ .Values.global.imagePullPolicy }}
  env:
    - name: NF_NAME
      value: {{ .nfName | quote }}
    - name: HEALTH_PATH
      value: {{ .healthPath | quote }}
    {{- with .readyFile }}
    - name: READY_FILE
      value: {{ . | quote }}
    {{- end }}
    {{- with .standbyFile }}
    - name: STANDBY_FILE
      value: {{ . | quote }}
    {{- end }}
    {{- with .standbyAnsweredFile }}
    # M1 (B), two signals (user, 2 Dec): the NF touches this file only after a
    # lease attempt that the UDSF answered "held by another"; a non-holder is
    # Ready only while it is at most 30 s old (the UDSF path works).
    - name: STANDBY_ANSWERED_FILE
      value: {{ . | quote }}
    {{- end }}
    {{- with .probeFile }}
    # AD-556 O1 (<nf>.holderStepDown.mode probeAge): written on every probe request,
    # so the NF sees when its kubelet last probed it (LLD-HOLDER-STEP-DOWN 3).
    - name: PROBE_FILE
      value: {{ . | quote }}
    {{- end }}
    {{- if .leaseLabelsFile }}
    - name: LEASE_LABELS_FILE
      value: {{ .leaseLabelsFile | quote }}
    # The line the downward-API labels file has while the NF has set its holder label.
    - name: LEASE_HOLDER_LINE
      value: 'firecell.io/lease="holder"'
    {{- end }}
  command:
    - /bin/sh
    - -c
    - |
      # check.sh publishes /tmp/www/health while the NF is healthy; httpd answers
      # 200 for it and 404 when it is absent. httpd forks per request, so the
      # readiness and liveness probes can arrive together (a single nc -l refused
      # the second one, and phase-aligned probes then failed liveness every time).
      mkdir -p /tmp/www
      (
        {{- if and .leaseLabelsFile $graceS }}
        # WS1-F1 takeover grace: when the holder line first shows, the time, if
        # this pod was Ready (as the standby) in the pass before; 0 = no grace.
        _pnh=1
        _hsince=0
        {{- end }}
        while true; do
          {{- if .leaseLabelsFile }}
          # W3H: _nh=1 when the labels file is readable and has no holder line.
          # A missing or unreadable file counts as the holder (fail closed).
          _nh=0
          if [ -r "${LEASE_LABELS_FILE}" ] && ! grep -Fqx "${LEASE_HOLDER_LINE}" "${LEASE_LABELS_FILE}"; then
            _nh=1
          fi
          {{- if $graceS }}
          if [ "${_nh}" = 0 ] && [ "${_pnh}" = 1 ]; then
            _hsince=0
            if [ -e /tmp/www/ready ]; then _hsince=$(date +%s); fi
          fi
          _pnh=${_nh}
          {{- end }}
          # _ans=1: no answered file configured (as before), or it is at most 30 s
          # old (the last lease attempt was answered "held by another").
          _ans=1
          if [ -n "${STANDBY_ANSWERED_FILE:-}" ]; then
            _ans=0
            if [ -e "${STANDBY_ANSWERED_FILE}" ]; then
              # WS-F4: mtime before the clock; up to 5 s in the future counts as fresh
              _am=$(stat -c %Y "${STANDBY_ANSWERED_FILE}" 2>/dev/null || echo 0)
              _aa=$(( $(date +%s) - _am ))
              if [ "${_aa}" -ge -5 ] && [ "${_aa}" -le 30 ]; then _ans=1; fi
            fi
          fi
          if sh /scripts/check.sh >/dev/null 2>&1; then
            echo OK > /tmp/www/.health && mv /tmp/www/.health /tmp/www/health
            echo OK > /tmp/www/.alive && mv /tmp/www/.alive /tmp/www/alive
            {{- if eq $holderReady "marker" }}
            # /ready: healthy AND (not the holder and answered, OR the NF published the marker).
            # global.healthzHolderReady=marker: the marker counts whatever the labels file
            # shows (the NF publishes it only while it holds the lease and serves; the file
            # lags the holder PATCH by up to the kubelet sync period). The Services still
            # select by the API label.
            if { [ "${_nh}" = 1 ] && [ "${_ans}" = 1 ]; } || [ -e "${READY_FILE}" ]; then
            {{- else }}
            # /ready: healthy AND (not the holder and answered, OR the NF published the marker)
            if { [ "${_nh}" = 1 ] && [ "${_ans}" = 1 ]; } || { [ "${_nh}" = 0 ] && [ -e "${READY_FILE}" ]; }; then
            {{- end }}
              echo OK > /tmp/www/.ready && mv /tmp/www/.ready /tmp/www/ready
            else
              rm -f /tmp/www/ready
            fi
          else
            rm -f /tmp/www/health
            # /alive: a waiting or starting NF touches STANDBY_FILE (lease polls, restore)
            _age=999
            if [ -n "${STANDBY_FILE:-}" ] && [ -e "${STANDBY_FILE}" ]; then
              # WS-F4: mtime before the clock; up to 5 s in the future counts as fresh
              _sm=$(stat -c %Y "${STANDBY_FILE}" 2>/dev/null || echo 0)
              _age=$(( $(date +%s) - _sm ))
            fi
            if [ "${_age}" -ge -5 ] && [ "${_age}" -le 30 ]; then
              echo OK > /tmp/www/.alive && mv /tmp/www/.alive /tmp/www/alive
            else
              rm -f /tmp/www/alive
            fi
            # /ready without /health: only a pod without the holder label, while alive
            # and while its last lease attempt was answered (standby answered file)
            if [ "${_nh}" = 1 ] && [ "${_ans}" = 1 ] && [ -e /tmp/www/alive ]; then
              echo OK > /tmp/www/.ready && mv /tmp/www/.ready /tmp/www/ready
            {{- if $graceS }}
            # WS1-F1: a standby that was Ready and just became the holder, with the
            # ready marker published, stays Ready for at most {{ $graceS }} s while
            # check.sh catches up; without the marker it is not Ready at once
            elif [ "${_nh}" = 0 ] && [ -e "${READY_FILE}" ] && [ "${_hsince}" -gt 0 ] && [ $(( $(date +%s) - _hsince )) -le {{ $graceS }} ]; then
              echo OK > /tmp/www/.ready && mv /tmp/www/.ready /tmp/www/ready
            {{- end }}
            else
              rm -f /tmp/www/ready
            fi
          fi
          {{- else }}
          if sh /scripts/check.sh >/dev/null 2>&1; then
            echo OK > /tmp/www/.health && mv /tmp/www/.health /tmp/www/health
            echo OK > /tmp/www/.alive && mv /tmp/www/.alive /tmp/www/alive
            # /ready: healthy AND (no marker configured OR the NF published it)
            if [ -z "${READY_FILE:-}" ] || [ -e "${READY_FILE}" ]; then
              echo OK > /tmp/www/.ready && mv /tmp/www/.ready /tmp/www/ready
            else
              rm -f /tmp/www/ready
            fi
          else
            rm -f /tmp/www/health /tmp/www/ready
            # /alive: a waiting or starting NF touches STANDBY_FILE (lease polls, restore)
            _age=999
            if [ -n "${STANDBY_FILE:-}" ] && [ -e "${STANDBY_FILE}" ]; then
            {{- if .standbyFile }}
              # WS-F4: mtime before the clock; up to 5 s in the future counts as fresh
              _sm=$(stat -c %Y "${STANDBY_FILE}" 2>/dev/null || echo 0)
              _age=$(( $(date +%s) - _sm ))
            fi
            if [ "${_age}" -ge -5 ] && [ "${_age}" -le 30 ]; then
            {{- else }}
              _age=$(( $(date +%s) - $(stat -c %Y "${STANDBY_FILE}" 2>/dev/null || echo 0) ))
            fi
            if [ "${_age}" -ge 0 ] && [ "${_age}" -le 30 ]; then
            {{- end }}
              echo OK > /tmp/www/.alive && mv /tmp/www/.alive /tmp/www/alive
            else
              rm -f /tmp/www/alive
            fi
          fi
          {{- end }}
          # 1 s (was 2 s): with the 1 s readiness probe the pod is Ready within
          # about 2 s of the NF being healthy (fast-recovery R2).
          sleep 1
        done
      ) &
      _loop=$!
      # SIGTERM: PID 1 gets no default signal action, so httpd exec'd as PID 1
      # ignored SIGTERM and the pod stayed Terminating until the SIGKILL at
      # terminationGracePeriodSeconds (30 s, fc-ha 10 Dec). httpd now runs as a
      # child and this sh (PID 1) traps TERM: the probes keep their answers while
      # the NF still passes check.sh (the loop keeps /health), at most 5 s (the
      # bound: with hostNetwork check.sh reads the node's sockets), then httpd and
      # the loop stop and the container exits 0. A pod being deleted needs no
      # probe answer: the kubelet then counts liveness and startup as success and
      # restarts no container in it.
      {{- if .probeFile }}
      # AD-556 O1 probe age: httpd -v logs one line per request on stderr; the reader
      # writes each line to PROBE_FILE, so its mtime is the last probe. Only the
      # kubelet calls this port. A reader that dies makes httpd exit (SIGPIPE), and
      # the container restarts.
      rm -f /tmp/httpd.log && mkfifo /tmp/httpd.log
      ( while IFS= read -r _l; do printf '%s\n' "${_l}" > "${PROBE_FILE}"; done < /tmp/httpd.log ) &
      _probe=$!
      busybox httpd -f -v -p {{ $healthPort }} -h /tmp/www 2>/tmp/httpd.log &
      {{- else }}
      busybox httpd -f -p {{ $healthPort }} -h /tmp/www &
      {{- end }}
      _httpd=$!
      _term() {
        _t=0
        while [ -e /tmp/www/health ] && [ "${_t}" -lt 5 ]; do
          sleep 1
          _t=$((_t + 1))
        done
        kill "${_httpd}" "${_loop}" 2>/dev/null
        {{- if .probeFile }}
        kill "${_probe}" 2>/dev/null
        {{- end }}
        exit 0
      }
      trap _term TERM INT
      # httpd exits on its own (bind error, crash): the container exits with its
      # status, as when httpd was PID 1, so the kubelet restarts it.
      wait "${_httpd}"
      _rc=$?
      kill "${_loop}" 2>/dev/null
      {{- if .probeFile }}
      kill "${_probe}" 2>/dev/null
      {{- end }}
      exit "${_rc}"
  {{- if not $omitHealthzPort }}
  ports:
    - name: healthz
      containerPort: {{ $healthPort }}
      protocol: TCP
  {{- end }}
  volumeMounts:
    - name: healthz-scripts
      mountPath: /scripts
    {{- if or .readyFile .standbyFile }}
    - name: nf-ready
      mountPath: {{ dir (.readyFile | default .standbyFile) }}
      {{- if .probeFile }}
      # PROBE_FILE is in this volume (holderStepDown probeAge)
      readOnly: false
      {{- else }}
      readOnly: true
      {{- end }}
    {{- end }}
    {{- with .leaseLabelsFile }}
    - name: podinfo
      mountPath: {{ dir . }}
      readOnly: true
    {{- end }}
  resources:
    requests:
      memory: 4Mi
      cpu: 5m
    limits:
      memory: 8Mi
      {{- if .standbyFile }}
      # WS-F4 (fc-ha, 11 Dec): at 10m the loop was throttled in ~88 % of the
      # CFS periods and took 3-4 s instead of 1 s; standby files need fresh ages
      cpu: 50m
      {{- else }}
      cpu: 10m
      {{- end }}
{{- end }}

{{/*
Ready-marker emptyDir shared by the NF and its healthz sidecar (fast-recovery Q2).
In memory and tiny: it holds one marker file. It survives a container restart;
the NF removes a stale marker at start.
*/}}
{{- define "firecell-5gc.nfReadyVolume" -}}
- name: nf-ready
  emptyDir:
    medium: Memory
    sizeLimit: 1Mi
{{- end }}

{{/*
Warm standby W3H: downward-API volume with the pod's own labels (file
"labels", one key="value" line per label). The healthz sidecar reads it for
/ready (leaseLabelsFile), see firecell-5gc.healthzSidecar.
*/}}
{{- define "firecell-5gc.podLabelsVolume" -}}
- name: podinfo
  downwardAPI:
    items:
      - path: labels
        fieldRef:
          fieldPath: metadata.labels
{{- end }}

{{/*
Warm standby W3H: env for the NF container. The NF that holds the UDSF writer
lease sets the label NF_LEASE_LABEL=holder (and the annotation
controller.kubernetes.io/pod-deletion-cost "1000") on its own pod POD_NAME in
POD_NAMESPACE, after it first removes that label from every other pod matching
NF_LEASE_SELECTOR; it removes both on lease loss, demotion or SIGTERM (JSON
merge patches that set the keys to null; order in firecell-5gc.healthzSidecar).
The Services select only that pod. Input: dict app (oai-amf, oai-smf).
*/}}
{{- define "firecell-5gc.leaseLabelEnv" -}}
- name: POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: POD_NAMESPACE
  valueFrom:
    fieldRef:
      fieldPath: metadata.namespace
- name: NF_LEASE_LABEL
  value: firecell.io/lease
- name: NF_LEASE_SELECTOR
  value: {{ printf "app=%s" .app | quote }}
{{- with .root }}{{ include "firecell-5gc.kubeApiEnv" . }}{{ end }}
{{- end }}

{{/*
K8S-DEADEP-F1: which API server the W3H holder-label clients (AMF, SMF, PCF,
UDR, NEF) call. Input: the root context. global.kubeApi.endpoint:
  - service (default): the kubelet's KUBERNETES_SERVICE_HOST/PORT, i.e. the
    kubernetes Service. Its endpoints list every API server, and a lost
    server's one stays listed until its apiserver lease expires and a live
    apiserver removes it, so a relabel right after a server loss can go to
    the dead one (PCF 15 Dec 13:08:00.83 "curl: Timeout was reached").
  - node: KUBERNETES_SERVICE_HOST = the pod's own node IP (status.hostIP) and
    KUBERNETES_SERVICE_PORT = global.kubeApi.nodePort (default 6443, the k3s
    server port). An explicit container env wins over the kubelet's
    service-link variables. Needs an API server on every node that can run
    these pods (every k3s server runs one) and the node IPs in the API
    server certificate's SANs (the clients check the host name, CURLOPT_SSL_VERIFYHOST 2).
  FIXME(K8S-DEADEP-F1): node has no fallback: while the pod's own API server
  is down, the relabel waits for it (it does not try another server).
  FIXME(LIM-49): with node the relabel also stalls while the node's API
  server waits for a new etcd leader (B cut on 15 Dec: one failed label cycle
  of the A holders at +4.7..+5.3 s, "curl: Timeout was reached"); a holder that
  takes over in that window gets its label, and its Service endpoint, a few
  seconds late. Retry the label call with a short timeout and back-off.
Renders nothing with service, so the default render is unchanged.
*/}}
{{- define "firecell-5gc.kubeApiEnv" -}}
{{- $ka := .Values.global.kubeApi | default dict -}}
{{- $mode := get $ka "endpoint" | default "service" | toString -}}
{{- if not (has $mode (list "service" "node")) -}}
{{- fail (printf "global.kubeApi.endpoint %q: use service (the kubernetes Service, default) or node (the pod's own node API server, K8S-DEADEP-F1)" $mode) -}}
{{- end -}}
{{- if eq $mode "node" }}
{{- /* only an absent or null nodePort takes 6443; 0, false or "" are refused below */ -}}
{{- $port := 6443 -}}
{{- if and (hasKey $ka "nodePort") (not (kindIs "invalid" (get $ka "nodePort"))) -}}
{{- $port = get $ka "nodePort" -}}
{{- end -}}
{{- if not (regexMatch "^[1-9][0-9]{0,4}$" (toString $port)) -}}
{{- fail (printf "global.kubeApi.nodePort %v: a port number 1-65535" $port) -}}
{{- end -}}
{{- if gt (int $port) 65535 -}}
{{- fail (printf "global.kubeApi.nodePort %v: a port number 1-65535" $port) -}}
{{- end }}
# K8S-DEADEP-F1: the holder label goes to this node's API server
- name: KUBERNETES_SERVICE_HOST
  valueFrom:
    fieldRef:
      fieldPath: status.hostIP
- name: KUBERNETES_SERVICE_PORT
  value: {{ toString $port | quote }}
{{- end -}}
{{- end -}}

{{/*
Warm standby W3H: ServiceAccount, Role and RoleBinding for the NF that sets
the holder label on its pods, plus a ValidatingAdmissionPolicy and its binding
that narrow what that ServiceAccount may write. Input: dict root, app.

RBAC: pods get, list, patch in the core namespace. resourceNames cannot be used
(pod names are generated), so the Role covers every pod in the namespace; the
policy below narrows the writes (user decision N2C-10).

Policy: for pod UPDATE requests by this ServiceAccount only:
  - the pod (before the update) has the app label of this NF;
  - labels: only firecell.io/lease may be added, changed or removed, and when
    present its value is "holder";
  - annotations: only controller.kubernetes.io/pod-deletion-cost may be added,
    changed or removed, and when present its value is "1000";
  - adding the label or the annotation is allowed only on the caller's own pod:
    the bound ServiceAccount token's user extra
    authentication.kubernetes.io/pod-name and pod-uid must name the target pod
    (projected tokens carry them since Kubernetes 1.30); without them the add
    is denied. Removing both from ANOTHER pod stays allowed: the new holder
    strips the old holder's label. A merge patch that nulls an absent key is
    a no-op update and passes;
  - spec, finalizers and ownerReferences are unchanged.
The policy and binding are cluster-scoped, so their names carry the namespace.
The ServiceAccount has no other pod verbs (no create, delete, subresources).

Order (fail closed): Helm creates release resources in its kind order
(ServiceAccount, Role, RoleBinding, ..., Deployment) and kinds it does not know,
such as ValidatingAdmissionPolicy, last; if the policy create failed, the Role
would already be bound without the policy. So the policy and binding are
rendered twice:
  Rollback note: a helm rollback to a revision without warm standby, or older than the
  pre-rollback hook (accelleran/helm-charts#1969 655232b4), keeps the newer gate copy
  (hooks of the target revision run, and an older revision has none; a hook object
  is never deleted by a rollback). That fails closed: it only restricts the lease
  ServiceAccount.
  - "<ns>-<app>-lease-gate": pre-install, pre-upgrade and pre-rollback hooks (weights -20,
    -19, delete policy before-hook-creation). Helm (and Flux, which runs
    Helm install/upgrade) creates them before any release resource; if that
    fails, the install or upgrade stops before the Role exists;
  - "<ns>-<app>-lease": normal release resources, so the policy is tracked,
    drift-checked by Flux, removed on uninstall, and stays in force while the
    gate copy is deleted and recreated on every upgrade.
Both copies are identical; a request must pass both.
Cost of the hook copy: it is not part of the release manifest (helm get
manifest, Flux drift detection), helm uninstall leaves it (cluster-scoped; it
only restricts this ServiceAccount, so a leftover fails closed), turning warm
standby off leaves it in place for the same reason, and --no-hooks skips it
(then only the normal copy exists, created after the Role).
FIXME(limitation): a new policy is enforced once the API server's policy
informer has it (normally well under a second); the NF pods start later
(image pull, init waits, lease acquire), so the grant is not used before.
*/}}
{{- define "firecell-5gc.leaseLabelRbac" -}}
{{- $root := .root -}}
{{- $ns := $root.Values.global.namespace -}}
{{- $sa := printf "%s-lease" .app -}}
{{- /* Against a live API server Helm's APIVersions lists group/version/Kind
       entries (v1/Pod is always there), so the VAP kind must be listed. An
       offline render (helm template or lint without a cluster) lists only
       group/versions; then the Kubernetes version (helm default, or
       --kube-version) must be 1.30 or later, or pass --api-versions
       admissionregistration.k8s.io/v1/ValidatingAdmissionPolicy. */ -}}
{{- $caps := $root.Capabilities -}}
{{- $vapOk := $caps.APIVersions.Has "admissionregistration.k8s.io/v1/ValidatingAdmissionPolicy" -}}
{{- if and (not $vapOk) (not ($caps.APIVersions.Has "v1/Pod")) (semverCompare ">=1.30.0-0" $caps.KubeVersion.Version) -}}
{{- $vapOk = true -}}
{{- end -}}
{{- if not $vapOk -}}
{{- fail (printf "%s warm standby (W3H) needs admissionregistration.k8s.io/v1 ValidatingAdmissionPolicy (Kubernetes 1.30 or later) to narrow the pod-patch RBAC of ServiceAccount %s; the target API server (Kubernetes %s) does not offer it" .app $sa $caps.KubeVersion.Version) -}}
{{- end }}
{{ include "firecell-5gc.leaseLabelPolicy" (dict "root" $root "app" .app "name" (printf "%s-%s-lease-gate" $ns .app) "hook" true) }}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ $sa }}
  namespace: {{ $ns }}
  labels:
    {{- include "firecell-5gc.labels" $root | nindent 4 }}
    app: {{ .app }}
  {{- if .keepServiceAccount }}
  annotations:
    # WS-F2: kept when the NF leaves warm standby, so a Deployment that still names
    # it (the deprecated spec.serviceAccount) can start pods; no Role is bound then
    helm.sh/resource-policy: keep
  {{- end }}
automountServiceAccountToken: false
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: {{ $sa }}
  namespace: {{ $ns }}
  labels:
    {{- include "firecell-5gc.labels" $root | nindent 4 }}
    app: {{ .app }}
rules:
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list", "patch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: {{ $sa }}
  namespace: {{ $ns }}
  labels:
    {{- include "firecell-5gc.labels" $root | nindent 4 }}
    app: {{ .app }}
subjects:
  - kind: ServiceAccount
    name: {{ $sa }}
    namespace: {{ $ns }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: {{ $sa }}
---
{{ include "firecell-5gc.leaseLabelPolicy" (dict "root" $root "app" .app "name" (printf "%s-%s-lease" $ns .app) "hook" false) }}
{{- end }}

{{/*
The ValidatingAdmissionPolicy and binding of firecell-5gc.leaseLabelRbac.
Input: dict root, app, name, hook (true: pre-install/pre-upgrade hook copy).
*/}}
{{- define "firecell-5gc.leaseLabelPolicy" -}}
{{- $root := .root -}}
{{- $ns := $root.Values.global.namespace -}}
{{- $sa := printf "%s-lease" .app -}}
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicy
metadata:
  name: {{ .name }}
  labels:
    {{- include "firecell-5gc.labels" $root | nindent 4 }}
    app: {{ .app }}
  {{- if .hook }}
  annotations:
    helm.sh/hook: pre-install,pre-upgrade,pre-rollback
    helm.sh/hook-weight: "-20"
    helm.sh/hook-delete-policy: before-hook-creation
  {{- end }}
spec:
  failurePolicy: Fail
  matchConstraints:
    namespaceSelector:
      matchLabels:
        kubernetes.io/metadata.name: {{ $ns }}
    resourceRules:
      - apiGroups: [""]
        apiVersions: ["v1"]
        operations: ["UPDATE"]
        resources: ["pods"]
  matchConditions:
    - name: lease-service-account
      expression: {{ printf "request.userInfo.username == 'system:serviceaccount:%s:%s'" $ns $sa | quote }}
  variables:
    - name: newLabels
      expression: "object.metadata.?labels.orValue({})"
    - name: oldLabels
      expression: "oldObject.metadata.?labels.orValue({})"
    - name: newAnnotations
      expression: "object.metadata.?annotations.orValue({})"
    - name: oldAnnotations
      expression: "oldObject.metadata.?annotations.orValue({})"
    # Bound ServiceAccount token: the pod the token belongs to.
    - name: ownPod
      expression: >-
        request.userInfo.?extra[?'authentication.kubernetes.io/pod-name'].orValue([]) == [object.metadata.name] &&
        request.userInfo.?extra[?'authentication.kubernetes.io/pod-uid'].orValue([]) == [object.metadata.uid]
  validations:
    - expression: {{ printf "variables.oldLabels[?'app'].orValue('') == '%s'" .app | quote }}
      message: {{ printf "%s may only update pods with the label app=%s" $sa .app | quote }}
      reason: Forbidden
    - expression: >-
        variables.newLabels.all(k, k == 'firecell.io/lease' ||
        (k in variables.oldLabels && variables.oldLabels[k] == variables.newLabels[k])) &&
        variables.oldLabels.all(k, k == 'firecell.io/lease' || k in variables.newLabels)
      message: {{ printf "%s may change only the label firecell.io/lease" $sa | quote }}
      reason: Forbidden
    - expression: "!('firecell.io/lease' in variables.newLabels) || variables.newLabels['firecell.io/lease'] == 'holder'"
      message: "the label firecell.io/lease may only have the value holder"
      reason: Forbidden
    - expression: "!('firecell.io/lease' in variables.newLabels) || 'firecell.io/lease' in variables.oldLabels || variables.ownPod"
      message: {{ printf "%s may add the label firecell.io/lease only to its own pod (bound token pod-name and pod-uid)" $sa | quote }}
      reason: Forbidden
    - expression: >-
        variables.newAnnotations.all(k, k == 'controller.kubernetes.io/pod-deletion-cost' ||
        (k in variables.oldAnnotations && variables.oldAnnotations[k] == variables.newAnnotations[k])) &&
        variables.oldAnnotations.all(k, k == 'controller.kubernetes.io/pod-deletion-cost' || k in variables.newAnnotations)
      message: {{ printf "%s may change only the annotation controller.kubernetes.io/pod-deletion-cost" $sa | quote }}
      reason: Forbidden
    - expression: "!('controller.kubernetes.io/pod-deletion-cost' in variables.newAnnotations) || variables.newAnnotations['controller.kubernetes.io/pod-deletion-cost'] == '1000'"
      message: "the annotation controller.kubernetes.io/pod-deletion-cost may only have the value 1000"
      reason: Forbidden
    - expression: "!('controller.kubernetes.io/pod-deletion-cost' in variables.newAnnotations) || 'controller.kubernetes.io/pod-deletion-cost' in variables.oldAnnotations || variables.ownPod"
      message: {{ printf "%s may add the annotation controller.kubernetes.io/pod-deletion-cost only to its own pod (bound token pod-name and pod-uid)" $sa | quote }}
      reason: Forbidden
    - expression: >-
        object.spec == oldObject.spec &&
        object.metadata.?finalizers.orValue([]) == oldObject.metadata.?finalizers.orValue([]) &&
        object.metadata.?ownerReferences.orValue([]) == oldObject.metadata.?ownerReferences.orValue([])
      message: {{ printf "%s may not change the pod spec, finalizers or ownerReferences" $sa | quote }}
      reason: Forbidden
---
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicyBinding
metadata:
  name: {{ .name }}
  labels:
    {{- include "firecell-5gc.labels" $root | nindent 4 }}
    app: {{ .app }}
  {{- if .hook }}
  annotations:
    helm.sh/hook: pre-install,pre-upgrade,pre-rollback
    helm.sh/hook-weight: "-19"
    helm.sh/hook-delete-policy: before-hook-creation
  {{- end }}
spec:
  policyName: {{ .name }}
  validationActions: [Deny]
  matchResources:
    namespaceSelector:
      matchLabels:
        kubernetes.io/metadata.name: {{ $ns }}
{{- end }}

{{/*
Volume for the healthz sidecar scripts ConfigMap.
*/}}
{{- define "firecell-5gc.healthzVolume" -}}
- name: healthz-scripts
  configMap:
    name: healthz-scripts
    defaultMode: 0755
{{- end }}

{{/*
TCP port of the IMS MySQL (ims.mysqlPort), as a digit string; empty when unset (the
images then use 3306 and the chart renders no MYSQL_PORT, as before). cn5g-ims
(accelleran/cn5g-ims#25) stops at start on a MYSQL_PORT that is not 1-65535, so the
chart refuses such a value at render: an integer, or a string of digits (a values
file or --set), with no leading/trailing space.
*/}}
{{- define "firecell-5gc.imsMysqlPort" -}}
{{- $p := .Values.ims.mysqlPort -}}
{{- if not (or (kindIs "invalid" $p) (eq (toString $p) "")) -}}
{{- $s := toString $p -}}
{{- if or (kindIs "float64" $p) (kindIs "int" $p) (kindIs "int64" $p) -}}
{{- if ne (float64 (int64 $p)) (float64 $p) -}}
{{- fail (printf "ims.mysqlPort %v is not a TCP port (expected an integer 1-65535, or empty for 3306)" $p) -}}
{{- end -}}
{{- $s = toString (int64 $p) -}}
{{- end -}}
{{- if not (regexMatch "^[0-9]{1,5}$" $s) -}}
{{- fail (printf "ims.mysqlPort %q is not a TCP port (expected an integer 1-65535, or empty for 3306)" $s) -}}
{{- end -}}
{{- $n := atoi $s -}}
{{- if or (lt $n 1) (gt $n 65535) -}}
{{- fail (printf "ims.mysqlPort %s is not a TCP port (expected 1-65535, or empty for 3306)" $s) -}}
{{- end -}}
{{- $n -}}
{{- end -}}
{{- end -}}

{{/*
Init container that waits for MySQL to be ready (UDR, PCF, fc-acs-agent): on the core
database host (coreConfig.database.host), the host those NFs connect to, and
coreConfig.database.port or 3306. ims.mysqlHost is the IMS pods' MySQL only
(waitForImsMysql); before L3-H1 it was used here too.
*/}}
{{- define "firecell-5gc.waitForMysql" -}}
{{- if eq (include "firecell-5gc.dbMode" .) "pxc" -}}
{{- include "firecell-5gc.waitForMysqlSql" (dict "root" . "host" (include "firecell-5gc.dbHost" .) "port" (include "firecell-5gc.dbPort" .)) -}}
{{- else -}}
{{- include "firecell-5gc.waitForMysqlAt" (dict "root" . "host" (include "firecell-5gc.dbHost" .) "port" (include "firecell-5gc.dbPort" .)) -}}
{{- end -}}
{{- end }}

{{/*
The same wait for the IMS pods that have one (the Cx gateway, and the S-CSCF with the Cx
gateway on). HostNetwork IMS (Kamailio/Cx): set ims.mysqlHost to a node/external IP;
ClusterIP "mysql" is unreachable from hostNetwork pods. The port is ims.mysqlPort, the
port their MYSQL_PORT names, else 3306 (the images' default without MYSQL_PORT) (L3-H1).
FIXME(limitation): with ims.mysqlHost empty the wait checks coreConfig.database.host
("mysql") while MYSQL_HOST is mysql.<ns>.svc.cluster.local (the same Service by default).
*/}}
{{- define "firecell-5gc.waitForImsMysql" -}}
{{- $args := dict "root" . "host" (.Values.ims.mysqlHost | default .Values.coreConfig.database.host | default "mysql") "port" (include "firecell-5gc.imsMysqlPort" . | default 3306) -}}
{{- if eq (include "firecell-5gc.dbMode" .) "pxc" -}}
{{- include "firecell-5gc.waitForMysqlSql" $args -}}
{{- else -}}
{{- include "firecell-5gc.waitForMysqlAt" $args -}}
{{- end -}}
{{- end }}

{{/*
The wait init container itself. Call with (dict "root" $ "host" <host> "port" <port>).
*/}}
{{- define "firecell-5gc.waitForMysqlAt" -}}
{{- $root := .root -}}
{{- $dbHost := .host -}}
{{- $dbPort := .port -}}
- name: wait-for-mysql
  image: {{ $root.Values.global.busyboxImage | default (printf "%s/busybox:stable" $root.Values.global.imageRegistry) }}
  imagePullPolicy: {{ $root.Values.global.imagePullPolicy }}
  command:
    - /bin/sh
    - -c
    - |
      echo "Waiting for MySQL ({{ $dbHost }}:{{ $dbPort }}) to be ready..."
      until nc -z -w 1 "{{ $dbHost }}" {{ $dbPort }}; do
        echo "MySQL not ready, retrying in 1s..."
        sleep 1
      done
      echo "MySQL is ready!"
{{- end }}

{{/*
coreConfig.mcc / mnc as the digit strings the IMS images check (MCC ^[0-9]{3}$, MNC ^[0-9]{2,3}$).
values.yaml quotes them; a number (--set coreConfig.mnc=1, or an unquoted value in a values file)
has lost its leading zeros, so it is padded: MCC to 3 digits, MNC to 2 (1 -> "01", 123 -> "123").
Anything else fails the render.
*/}}
{{- define "firecell-5gc.mcc" -}}
{{- $v := .Values.coreConfig.mcc | default "001" -}}
{{- if or (kindIs "float64" $v) (kindIs "int64" $v) (kindIs "int" $v) -}}
{{- $v = printf "%03d" (int $v) -}}
{{- end -}}
{{- if not (regexMatch "^[0-9]{3}$" (toString $v)) -}}
{{- fail (printf "coreConfig.mcc must be 3 digits, quoted (got %v)" $v) -}}
{{- end -}}
{{- $v -}}
{{- end }}

{{- define "firecell-5gc.mnc" -}}
{{- $v := .Values.coreConfig.mnc | default "01" -}}
{{- if or (kindIs "float64" $v) (kindIs "int64" $v) (kindIs "int" $v) -}}
{{- $v = printf "%02d" (int $v) -}}
{{- end -}}
{{- if not (regexMatch "^[0-9]{2,3}$" (toString $v)) -}}
{{- fail (printf "coreConfig.mnc must be 2 or 3 digits, quoted (got %v)" $v) -}}
{{- end -}}
{{- $v -}}
{{- end }}

{{/*
IMS SIP domain from PLMN (999/99 -> ims.mnc099.mcc999.3gppnetwork.org).
*/}}
{{- define "firecell-5gc.imsDomain" -}}
{{- $mcc := include "firecell-5gc.mcc" . -}}
{{- $mnc := include "firecell-5gc.mnc" . -}}
{{- if eq (len $mnc) 3 -}}
ims.mnc{{ $mnc }}.mcc{{ $mcc }}.3gppnetwork.org
{{- else -}}
ims.mnc0{{ $mnc }}.mcc{{ $mcc }}.3gppnetwork.org
{{- end -}}
{{- end }}

{{/*
Kamailio CSCF common env (UDR MySQL).
*/}}
{{- define "firecell-5gc.kamailioCommonEnv" -}}
- name: COMPONENT_NAME
  value: {{ .component | quote }}
- name: MCC
  value: {{ include "firecell-5gc.mcc" .root | quote }}
- name: MNC
  value: {{ include "firecell-5gc.mnc" .root | quote }}
- name: MYSQL_HOST
  value: {{ .root.Values.ims.mysqlHost | default (printf "mysql.%s.svc.cluster.local" .root.Values.global.namespace) | quote }}
{{- with include "firecell-5gc.imsMysqlPort" .root }}
- name: MYSQL_PORT
  value: {{ . | quote }}
{{- end }}
# The root password is used at start only (schema + account), then unset by the
# init; the runtime account password comes from the IMS credentials Secret.
# File form only: the Kamailio init lets a *_FILE win over the variable.
- name: MYSQL_ROOT_PASSWORD_FILE
  value: /run/secrets/ims/root-password
- name: KAMAILIO_DB_PASSWORD_FILE
  value: /run/secrets/ims/kamailio-db-password
{{- with .root.Values.ims.dbAccountHost }}
- name: KAMAILIO_DB_USER_HOST
  value: {{ . | quote }}
{{- end }}
- name: FIRECELL_STRICT_SECRETS
  value: {{ ternary "true" "false" (.root.Values.ims.strictSecrets | default false) | quote }}
- name: REGISTRATION_EXPIRES
  value: {{ .root.Values.ims.registrationExpires | default "3600" | quote }}
- name: IMS_DOMAIN
  value: {{ include "firecell-5gc.imsDomain" .root | quote }}
{{- end }}

{{/*
Cx gateway env shared by its provision init container and its runtime container.
Call with (dict "root" $ "mode" "provision|serve|all" "imsDomain" <domain>).
*/}}
{{- define "firecell-5gc.cxGatewayEnv" -}}
{{- $v := .root.Values -}}
- name: CX_MODE
  value: {{ .mode | quote }}
- name: MYSQL_HOST
  value: {{ $v.ims.mysqlHost | default (printf "mysql.%s.svc.cluster.local" $v.global.namespace) | quote }}
{{- with include "firecell-5gc.imsMysqlPort" .root }}
- name: MYSQL_PORT
  value: {{ . | quote }}
{{- end }}
- name: CX_DB_PASSWORD_FILE
  value: /run/secrets/ims/cx-db-password
{{- with $v.ims.dbAccountHost }}
- name: CX_DB_ACCOUNT_HOST
  value: {{ . | quote }}
{{- end }}
{{- with $v.ims.cxGateway.allowedPeers }}
- name: CX_DIAMETER_ALLOWED_PEERS
  value: {{ . | quote }}
{{- end }}
- name: CX_STRICT_SECURITY
  value: {{ ternary "1" "0" ($v.ims.strictSecrets | default false) | quote }}
- name: CX_GATEWAY_IP
  value: {{ $v.ims.cxGateway.ip | quote }}
- name: CX_GATEWAY_PORT
  value: {{ $v.ims.cxGateway.port | default "3868" | quote }}
- name: MCC
  value: {{ include "firecell-5gc.mcc" .root | quote }}
- name: MNC
  value: {{ include "firecell-5gc.mnc" .root | quote }}
- name: IMS_DOMAIN
  value: {{ .imsDomain | quote }}
- name: CX_SOT
  value: {{ $v.ims.cxGateway.cxSot | default "udr" | quote }}
{{- end }}

{{/*
Name of the Secret with the IMS MySQL account passwords (keys cx-db-password,
kamailio-db-password): ims.credentials.existingSecret, else the chart's own.
*/}}
{{- define "firecell-5gc.imsCredentialsSecret" -}}
{{- .Values.ims.credentials.existingSecret | default "ims-db-credentials" -}}
{{- end }}

{{/*
One IMS account password: explicit value, else the live chart Secret (lookup,
so an upgrade keeps it), else 32 random alphanumerics. Alphanumerics fit both
the gateway charset and the narrower Kamailio one ([A-Za-z0-9._~-]{1,64}).
Call with (dict "root" $ "key" "cx-db-password" "value" <explicit>).
*/}}
{{- define "firecell-5gc.imsCredential" -}}
{{- if .value -}}
{{- .value -}}
{{- else -}}
{{- $existing := lookup "v1" "Secret" .root.Values.global.namespace "ims-db-credentials" -}}
{{- $live := "" -}}
{{- if and $existing $existing.data (hasKey $existing.data .key) -}}
{{- $live = index $existing.data .key | b64dec -}}
{{- end -}}
{{- /* An empty live key counts as absent (L3-H1): an empty password file stops the
       cn5g-ims start, and a new value is safe because the images set the account
       password on every start (ALTER USER). */ -}}
{{- if ne (regexReplaceAll "[\r\n]+$" $live "") "" -}}
{{- $live -}}
{{- else -}}
{{- randAlphaNum 32 -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Projected volume /run/secrets/ims for the IMS containers: the MySQL root
password (mysql-secrets) and the account passwords named in .keys.
Mode 0440 with the pod's fsGroup lets the gateway (uid 10001) read them.
Call with (dict "root" $ "name" <volume> "withRoot" bool "keys" (list ...)).
*/}}
{{- define "firecell-5gc.imsSecretVolume" -}}
- name: {{ .name }}
  projected:
    defaultMode: 0440
    sources:
      {{- if .withRoot }}
      - secret:
          name: mysql-secrets
          items:
            - key: root-password
              path: root-password
      {{- end }}
      - secret:
          name: {{ include "firecell-5gc.imsCredentialsSecret" .root }}
          items:
            {{- range .keys }}
            - key: {{ . }}
              path: {{ . }}
            {{- end }}
{{- end }}

{{/*
Namespace of the firecell-nms release.
*/}}
{{/*
The certificates the chart writes into the NMS namespace (templates/sbi-security/generated.yaml), as
a YAML list of cn, secretName and dnsNames: the NMS's own (nms.sbiClientCert) and the platform
monitor's (nms.platformMonitorCert). Empty unless global.sbi.tls is on with source helm and the NMS
namespace exists (lookup). A Secret cannot be created in a namespace that does not exist, and the
core install must not fail for it: it is skipped, NOTES.txt says so, and a helm upgrade after the
NMS namespace exists renders it. helm template and a client dry run cannot look up, so they never
render them.
*/}}
{{- define "firecell-5gc.nmsNamespaceCerts" -}}
{{- if lookup "v1" "Namespace" "" (include "firecell-5gc.nmsNamespace" .) -}}
{{- include "firecell-5gc.nmsNamespaceCertsWanted" . -}}
{{- end -}}
{{- end }}

{{/*
The same list without the lookup: what the values ask for (NOTES.txt compares the two).
*/}}
{{- define "firecell-5gc.nmsNamespaceCertsWanted" -}}
{{- $tls := .Values.global.sbi.tls -}}
{{- if and $tls.enabled (eq $tls.source "helm") -}}
{{- $certs := list -}}
{{- $c := (.Values.nms).sbiClientCert | default dict -}}
{{- if $c.enabled -}}
{{- /* A client certificate; the NFs compare its CN with the subscriber: no DNS names. */ -}}
{{- $certs = append $certs (dict "cn" "firecell-nms" "secretName" ($c.secretName | default "sbi-tls-nms") "dnsNames" list) -}}
{{- end -}}
{{- $c = (.Values.nms).platformMonitorCert | default dict -}}
{{- if $c.enabled -}}
{{- /* A server certificate too: the NMS checks the host name of the MnS URL. */ -}}
{{- $n := "firecell-platform-monitor" -}}
{{- $ns := include "firecell-5gc.nmsNamespace" . -}}
{{- $dns := list $n (printf "%s.%s" $n $ns) (printf "%s.%s.svc" $n $ns) (printf "%s.%s.svc.cluster.local" $n $ns) -}}
{{- $certs = append $certs (dict "cn" $n "secretName" ($c.secretName | default "sbi-tls-platform-monitor") "dnsNames" $dns) -}}
{{- end -}}
{{- if $certs -}}
{{- toYaml $certs -}}
{{- end -}}
{{- end -}}
{{- end }}

{{- define "firecell-5gc.nmsNamespace" -}}
{{- required "nms.namespace is required" (.Values.nms).namespace -}}
{{- end }}

{{/*
The NF Deployments the NMS manages, as a JSON list. Must follow the names and
conditions of the NF Deployment templates.
*/}}
{{- define "firecell-5gc.nmsDeployments" -}}
{{- $names := list -}}
{{- /* eir, nef and nssf: deployed only when enabled (feature-wave NFs; EIR and NEF have FCAPS) */ -}}
{{- range $nf := list "amf" "smf" "pcf" "udr" "udm" "nrf" "ausf" "eir" "nef" "nssf" -}}
{{- if (index $.Values $nf).enabled -}}
{{- $names = append $names (printf "oai-%s" $nf) -}}
{{- end -}}
{{- end -}}
{{- if .Values.udsf.enabled -}}
{{- $names = append $names .Values.udsf.serviceName -}}
{{- end -}}
{{- if .Values.upf.enabled -}}
{{- range (.Values.upf.instances | default (list (dict))) -}}
{{- $names = append $names (printf "oai-upf%s" (.suffix | default "" | toString)) -}}
{{- /* UPF HA takeover: the second Deployment of the item (templates/upf/deployment-oai.yaml). */ -}}
{{- if eq (include "firecell-5gc.upfHaModeOf" (dict "ctx" $ "inst" .)) "takeover" -}}
{{- $names = append $names (printf "oai-upf%s-takeover" (.suffix | default "" | toString)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson $names -}}
{{- end }}

{{/*
IPv6 DNN: "true" for a coreConfig.dnns entry of type IPV6 or IPV4V6 that has an
IPv6 pool: ipv6Prefix, or ipAllocationMode dhcp (the /64 then comes from DHCPv6).
The NFs read ipv6_prefix only for those two types (common-src dnn_config::validate),
and an IPV4V6 DNN without a pool is IPv4-only. Context: the DNN entry.
*/}}
{{- define "firecell-5gc.isIpv6Dnn" -}}
{{- if and (has (.pduSessionType | default "" | toString | upper) (list "IPV6" "IPV4V6")) (or .ipv6Prefix (eq (.ipAllocationMode | default "" | toString) "dhcp")) -}}true{{- end -}}
{{- end }}

{{/*
IPv6 user plane (P23) on: "true" when coreConfig.dnns has an IPv6 DNN
(firecell-5gc.isIpv6Dnn). Empty otherwise. Every IPv6 item of the chart is behind
this one test, so the default values (the "ims" DNN is IPV4V6 without an IPv6
pool) render as before.
*/}}
{{- define "firecell-5gc.ipv6UserPlane" -}}
{{- $on := false -}}
{{- range .Values.coreConfig.dnns -}}
{{- if include "firecell-5gc.isIpv6Dnn" . -}}{{- $on = true -}}{{- end -}}
{{- end -}}
{{- if $on -}}true{{- end -}}
{{- end }}

{{/*
"key: value" lines, one per pair (list "<NF yaml key>" <value>) whose value is
set; an unset ("" or absent) value is left out so the NF keeps its own default.
dict keys: pairs (list of pairs), indent (int).
*/}}
{{- define "firecell-5gc.optionalKeys" -}}
{{- range .pairs }}
{{- $v := index . 1 }}
{{- if not (or (kindIs "invalid" $v) (eq (toString $v) "")) }}
{{ printf "%s: %s" (index . 0) (ternary (quote $v) (toString $v) (kindIs "string" $v)) | indent $.indent }}
{{- end }}
{{- end }}
{{- end }}

{{/*
The IPv6 keys of one coreConfig.dnns entry (common-src dnn_config, P23-a/P23-g),
for both DNN lists (common config and the hostNetwork UPF config), so the SMF and
the UPF read the same pool. Context: the DNN entry.
*/}}
{{- define "firecell-5gc.dnnIpv6Keys" -}}
{{- with .ipAllocationMode }}
{{- if not (has (toString .) (list "static" "dhcp")) }}
{{- fail (printf "coreConfig.dnns[].ipAllocationMode must be static or dhcp (got %q)" (toString .)) }}
{{- end }}
{{- end }}
{{- include "firecell-5gc.optionalKeys" (dict "indent" 4 "pairs" (list (list "ipv6_prefix" .ipv6Prefix) (list "ip_allocation_mode" .ipAllocationMode))) }}
{{- end }}

{{/*
CP relay (cn5g-upf support_features.enable_cp_relay, cn5g-smf
upfs[].config.enable_cp_relay; P23-c/P23-e, D-1c) for one UPF instance: "true"
when the IPv6 user plane is on and the instance serves an IPv6 DNN (no "dnns"
list = all DNNs). Both sides must agree: the SMF defaults to yes and the UPF to
no, and with that pairing RS/RA never flow and SLAAC does not complete.
dict keys: ctx (root context), inst (upf.instances entry, or an empty dict for the
single UPF).
*/}}
{{- define "firecell-5gc.upfCpRelay" -}}
{{- $v := .ctx.Values -}}
{{- if include "firecell-5gc.ipv6UserPlane" .ctx -}}
{{- $v6dnns := list -}}
{{- range $v.coreConfig.dnns -}}
{{- if include "firecell-5gc.isIpv6Dnn" . -}}
{{- $v6dnns = append $v6dnns (.dnn | toString) -}}
{{- end -}}
{{- end -}}
{{- $serves := not .inst.dnns -}}
{{- range (.inst.dnns | default list) -}}
{{- if has (. | toString) $v6dnns -}}{{- $serves = true -}}{{- end -}}
{{- end -}}
{{- if $serves -}}true{{- end -}}
{{- end -}}
{{- end }}

{{/*
Per-NF log level overrides: coreConfig.logLevelPerNf, a map NF -> level, rendered as
extra keys under log_level: next to general. cn5g-common-src nf_features_config reads
log_level.general, then log_level.<nf name>, the NF key winning. Allowed: the NFs that
read the chart's shared config (firecell-common-config) or the hostNetwork UPF config:
amf, ausf, nrf, pcf, smf, udm, udr, upf. The NSSF has its own config
(nssf.config.logLevel); the UDSF does not read the shared config. Levels as the NF
validates them (LOG_LVL_VALIDATOR_REGEX): debug, info, warning, error, off.
dict keys: ctx (root context), only (optional: render just this NF's key), indent.
Renders nothing when the map is empty, so existing configs are unchanged.
*/}}
{{- define "firecell-5gc.logLevelPerNf" -}}
{{- $m := .ctx.Values.coreConfig.logLevelPerNf | default dict -}}
{{- if not (kindIs "map" $m) -}}
{{- fail (printf "coreConfig.logLevelPerNf must be a map such as {smf: debug} (got %v)" $m) -}}
{{- end -}}
{{- $nfs := list "amf" "ausf" "nrf" "pcf" "smf" "udm" "udr" "upf" -}}
{{- $levels := list "debug" "info" "warning" "error" "off" -}}
{{- range $nf, $lvl := $m -}}
{{- if not (has $nf $nfs) -}}
{{- fail (printf "coreConfig.logLevelPerNf: unknown NF %q (the OAI NFs read log_level.<nf> for %s)" $nf (join ", " $nfs)) -}}
{{- end -}}
{{- if not (has ($lvl | toString) $levels) -}}
{{- fail (printf "coreConfig.logLevelPerNf.%s: %q is not one of %s" $nf ($lvl | toString) (join ", " $levels)) -}}
{{- end -}}
{{- end -}}
{{- range $nf, $lvl := $m -}}
{{- if or (not $.only) (eq $.only $nf) }}
{{ printf "%s: %s" $nf ($lvl | toString) | indent (int $.indent) }}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
"true" when FCAPS (the MnS producer and its intent ConfigMap) is on for one UPF:
the instance's fcaps.enabled when that key is set, else upf.fcaps.enabled (read
as before: any non-empty value is on). Empty string when off.
dict keys: ctx (root context), inst (upf.instances entry, or the single-UPF dict).
*/}}
{{- define "firecell-5gc.upfFcapsOn" -}}
{{- $f := .inst.fcaps | default dict -}}
{{- if not (kindIs "map" $f) -}}
{{- fail (printf "upf.instances[] oai-upf%s: fcaps must be a map {enabled} (got %v)" (.inst.suffix | default "" | toString) $f) -}}
{{- end -}}
{{- if hasKey $f "enabled" -}}
{{- if eq (include "firecell-5gc.flag" (list $f.enabled false)) "true" }}true{{ end -}}
{{- else if (.ctx.Values.upf.fcaps | default dict).enabled -}}true
{{- end -}}
{{- end }}

{{/*
N4 != N3 (user decision Q7, 9 Nov 2026: N4 and N3 shall not share an IP address).
Mirrors cn5g-upf cp_relay_config_error (P23-e): with enable_cp_relay on, the UPF
opens its N4-u GTP-U endpoint (UDP 2152) on the N4 IPv4 address and refuses to
load when that is the N3 or the N9 address. The chart fails earlier, from what it
knows: the interface names the UPF config gets (same coalesce chains as the two
config templates), and the N3/N4 addresses when both are set in the values. Two
different interfaces that carry the same address are left to the UPF check. N9 is
not checked here: with an instance's n9.enabled the hostNetwork UPF config template
(firecell-5gc.oaiUpfHostnetConfig) already fails when the N9 interface is the N3,
N6, N4 or SBI one, which covers N4 = N9 by interface name.
dict keys: ctx, inst, appName.
*/}}
{{- define "firecell-5gc.upfN4N3Check" -}}
{{- $v := .ctx.Values -}}
{{- $inst := .inst -}}
{{- if include "firecell-5gc.upfCpRelay" (dict "ctx" .ctx "inst" $inst) -}}
{{- $n3 := "" -}}{{- $n4 := "" -}}
{{- if $v.upf.hostNetwork -}}
{{- $n3 = coalesce $inst.n3Interface $v.upf.n3Interface "eth0" -}}
{{- $n4 = coalesce $inst.hostPfcpMacvlan $inst.n4Interface $v.upf.hostPfcpMacvlan $v.upf.n4Interface "eno1" -}}
{{- else -}}
{{- $n3 = $v.upf.n3Interface | default "eth0" -}}
{{- $n4 = $v.upf.hostPfcpMacvlan | default "eth0" -}}
{{- end -}}
{{- $why := "the IPv6 CP relay (enable_cp_relay, on because a DNN has an IPv6 pool) opens the UPF N4-u GTP-U endpoint, UDP 2152 on the N4 IPv4 address, which must not be the N3 address (N4 and N3 shall not share an IP address): give N4 its own interface and address (upf.hostPfcpMacvlan + upf.hostPfcpIP, or upf.n4Interface)" -}}
{{- if eq $n4 $n3 -}}
{{- fail (printf "%s: N4 interface %q is the N3 interface; %s" .appName $n4 $why) -}}
{{- end -}}
{{- /* coalesce of only empty values is nil, and nil | toString is "<nil>" */ -}}
{{- $n3ip := (coalesce $inst.n3IP $v.upf.n3IP | default "") | toString -}}
{{- $n4ip := "" -}}
{{- if coalesce $inst.hostPfcpMacvlan $v.upf.hostPfcpMacvlan -}}
{{- $n4ip = (coalesce $inst.hostPfcpIP $v.upf.hostPfcpIP | default "") | toString -}}
{{- end -}}
{{- if and $n3ip $n4ip (eq $n3ip $n4ip) -}}
{{- fail (printf "%s: the N4 address %s is the N3 address; %s" .appName $n4ip $why) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
The SMF N4-u GTP-U port (cn5g-smf smf.ipv6.n4u.port, default 2152).
*/}}
{{- define "firecell-5gc.smfN4uPort" -}}
{{- (((.Values.coreConfig.smf.ipv6 | default dict).n4u | default dict).port | default 2152) -}}
{{- end }}

{{/*
"true" when the SMF N4-u address survives an SMF pod replacement (D-1b): the SMF
binds ipv6.n4u.address, default its N4 address, and puts it in the UPF's
"to CP function" FAR. Stable: a hostNetwork SMF on its PFCP macvlan
(smf.hostPfcpIP / smf.n4IP), a Multus SMF with smf.n4IP, or an explicit
coreConfig.smf.ipv6.n4u.address. Otherwise it is the pod IP.
*/}}
{{- define "firecell-5gc.smfN4uStable" -}}
{{- $s := .Values.smf -}}
{{- $n4u := ((.Values.coreConfig.smf.ipv6 | default dict).n4u | default dict) -}}
{{- if or $n4u.address (and $s.hostNetwork (coalesce $s.hostPfcpIP $s.n4IP "")) (and (not $s.hostNetwork) ($s.multus).enabled $s.n4IP) -}}true{{- end -}}
{{- end }}

{{/*
cn5g-upf support_features.delete_sessions_on_smf_restart (P20-upf), written only
when upf.deleteSessionsOnSmfRestart is set, as "yes"/"no" (true/false accepted).
Context: .Values.upf.
*/}}
{{- define "firecell-5gc.upfDeleteSessionsOnSmfRestart" -}}
{{- $d := .deleteSessionsOnSmfRestart -}}
{{- if not (or (kindIs "invalid" $d) (eq (toString $d) "")) }}
{{- $s := toString $d | lower }}
{{- if not (has $s (list "yes" "no" "true" "false")) }}
{{- fail (printf "upf.deleteSessionsOnSmfRestart must be yes or no (got %q)" (toString $d)) }}
{{- end }}
    delete_sessions_on_smf_restart: {{ if has $s (list "yes" "true") }}yes{{ else }}no{{ end }}
{{- end }}
{{- end }}

{{/*
cn5g-upf upf.gtpu_error_indication_restart_holdoff_s (accelleran/cn5g-upf#68): the seconds
after the UPF start without GTP-U Error Indication for a G-PDU that matches no PDR (TS 23.527
4.3.2), 0..3600, 0 = none. Written only when set; unset: the UPF default 60. The UPF does not
start outside 0..3600, so the render fails first; a whole number only (firecell-5gc.wholeNumber:
a YAML-file float64 or a --set int64). Called with the upf values map.
*/}}
{{- define "firecell-5gc.upfGtpuEiRestartHoldoff" -}}
{{- $raw := .gtpuErrorIndicationRestartHoldoffS -}}
{{- if not (or (kindIs "invalid" $raw) (eq (toString $raw) "")) }}
{{- $n := include "firecell-5gc.wholeNumber" $raw }}
{{- if or (not $n) (lt (int64 $n) 0) (gt (int64 $n) 3600) }}
{{- fail (printf "upf.gtpuErrorIndicationRestartHoldoffS must be a whole number 0 to 3600 (got %#v, a %s)" $raw (kindOf $raw)) }}
{{- end }}
  gtpu_error_indication_restart_holdoff_s: {{ $n }}
{{- end }}
{{- end }}

{{/*
cn5g-upf upf.pfcp_node_id_fqdn (accelleran/cn5g-upf#67): the PFCP Node ID of the UPF as an FQDN (TS 29.244
5.8.1), also its NRF profile fqdn. Unset or "" (outside the default below): not written, the Node ID is the
N4 IPv4 address (as before).
The SMF compares the Node ID with its upfs[].host / upf_pool[].host exactly, so the SMF side renders the
same string (firecell-5gc.upfPfcpHost); the SMF resolves it for N4, so it has to resolve to the UPF's N4
address. Only for the single UPF (not upf.instances[]), and upf.pfcpHost must be unset or the same string.
The UPF does not start on a value its PFCP encoder cannot carry, so the render fails first: 3 to 253
characters, labels of 1 to 63 letters, digits or '-' (not at either end), last label not all digits (so no
IPv4 address; IPv6 fails the character set). Called with the root values ($v).
Default: unset or "" on the single pod-network UPF with Multus (firecell-5gc.upfPfcpNodeIdFqdnAuto) gives
the name of the UPF's headless Service, oai-upf-pod.<namespace>.svc.cluster.local (upf/service.yaml), so
the Node ID stays the same when the UPF pod is replaced and gets a new IP. With the pod IP as Node ID, the
SMF's stored sessions name a Node ID no UPF has after the replace, and the SMF releases them (5GSM cause
#39; .30.11 L-3 case F3b, 9 Dec 2026).
*/}}
{{- define "firecell-5gc.upfPfcpNodeIdFqdn" -}}
{{- $f := toString (.upf.pfcpNodeIdFqdn | default "") -}}
{{- if and (not $f) (include "firecell-5gc.upfPfcpNodeIdFqdnAuto" .) }}
{{- $f = printf "oai-upf-pod.%s.svc.cluster.local" .global.namespace }}
{{- end }}
{{- if $f }}
{{- if .upf.instances }}
{{- fail "upf.pfcpNodeIdFqdn is for the single UPF; with upf.instances[] it is not supported" }}
{{- end }}
{{- if and .upf.pfcpHost (ne (toString .upf.pfcpHost) $f) }}
{{- fail (printf "upf.pfcpHost (%s) must be unset or equal to upf.pfcpNodeIdFqdn (%s): the SMF matches the Node ID with that host" .upf.pfcpHost $f) }}
{{- end }}
{{- $label := "[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?" }}
{{- if or (lt (len $f) 3) (gt (len $f) 253) (not (regexMatch (printf "^%s(\\.%s)*$" $label $label) $f)) (regexMatch "(^|\\.)[0-9]+$" $f) }}
{{- fail (printf "upf.pfcpNodeIdFqdn %q is not an FQDN the UPF accepts: 3 to 253 characters, labels of 1 to 63 letters, digits or '-' (not at either end), last label not all digits" $f) }}
{{- end }}
{{- $f -}}
{{- end }}
{{- end }}

{{/*
"true" when upf.pfcpNodeIdFqdn defaults to the headless Service name (firecell-5gc.upfPfcpNodeIdFqdn):
the chart's single UPF (upf.enabled, no upf.instances[]) on the pod network (upf.hostNetwork false) with
Multus (upf.multus.enabled: the only case in which Service oai-upf-pod is rendered), no upf.pfcpHost, and
upf.pfcpNodeIdFqdnAuto not false. Called with the root values ($v).
*/}}
{{- define "firecell-5gc.upfPfcpNodeIdFqdnAuto" -}}
{{- if and .upf.enabled (not .upf.hostNetwork) (.upf.multus | default dict).enabled (not .upf.instances) (not .upf.pfcpHost) (ne (toString .upf.pfcpNodeIdFqdnAuto) "false") -}}
true
{{- end -}}
{{- end }}

{{/*
The SMF's host for the single UPF (smf.upf_pool[].host, smf.upfs[].host): upf.pfcpNodeIdFqdn when set
(the SMF matches the Node ID with it), else upf.pfcpHost, else oai-upf (as before).
*/}}
{{- define "firecell-5gc.upfPfcpHost" -}}
{{- $f := include "firecell-5gc.upfPfcpNodeIdFqdn" . -}}
{{- if $f }}{{ $f }}{{ else if .upf.pfcpHost }}{{ .upf.pfcpHost }}{{ else }}oai-upf{{ end -}}
{{- end }}

{{/*
PCF AM policy Service Area Restriction (cn5g-pcf am_policy[.supi.<supi>].serv_area_res,
TS 29.571 ServiceAreaRestriction): restriction_type and a list of TACs. The PCF refuses
anything else at start, so the render fails first. dict: d (the values map), where (its
path, for the message). The TACs are written as strings: quote them in the values file
(an unquoted 000009 is the number 9).
*/}}
{{- define "firecell-5gc.pcfServAreaRes" -}}
{{- $t := required (printf "%s.restrictionType is required (ALLOWED_AREAS or NOT_ALLOWED_AREAS)" .where) .d.restrictionType -}}
{{- if not (has $t (list "ALLOWED_AREAS" "NOT_ALLOWED_AREAS")) }}
{{- fail (printf "%s.restrictionType must be ALLOWED_AREAS or NOT_ALLOWED_AREAS (got %q)" .where $t) }}
{{- end }}
{{- if not .d.tacs }}
{{- fail (printf "%s.tacs is required (a list of 4 or 6 hex digit TACs, quoted)" .where) }}
{{- end }}
restriction_type: {{ $t | quote }}
tacs:
{{- range .d.tacs }}
{{- if not (regexMatch "^([0-9A-Fa-f]{4}|[0-9A-Fa-f]{6})$" (toString .)) }}
{{- fail (printf "%s.tacs: %q is not a TAC of 4 or 6 hex digits (quote it in the values file)" $.where (toString .)) }}
{{- end }}
  - {{ toString . | quote }}
{{- end }}
{{- end }}

{{/*
PCF trace record directory (cn5g-pcf pcf.trace.dir, default /openair-pcf/trace): the one
place the config (pcf.trace.dir) and the Deployment (the emptyDir mounted there) read it
from. Takes the coreConfig.pcf.trace map. An absolute path is required.
*/}}
{{- define "firecell-5gc.pcfTraceDir" -}}
{{- $dir := .dir | default "/openair-pcf/trace" -}}
{{- if not (hasPrefix "/" $dir) }}
{{- fail (printf "coreConfig.pcf.trace.dir must be an absolute path (got %q)" $dir) }}
{{- end }}
{{- $dir }}
{{- end }}

{{/*
SBI security (global.sbi.tls / global.sbi.oauth2): the NFs that get a certificate, and the
volumes and mounts of an NF container. All empty when both are off.
*/}}
{{- define "firecell-5gc.sbiNfs" -}}
{{- $v := .Values -}}
{{- range $nf := list "amf" "smf" "upf" "ausf" "udm" "udr" "pcf" "nrf" "udsf" "eir" "nef" "nssf" -}}
{{- if (index $v $nf).enabled }}
- {{ $nf }}
{{- end }}
{{- end }}
{{- if include "firecell-5gc.rxN5IwfEnabled" . }}
- rx-n5-iwf
{{- end }}
{{- if include "firecell-5gc.n2frontOn" . }}
- n2-front
{{- end }}
{{- end }}

{{/*
The NSSF port the AMF dials (shared config nfs.nssf): nssf.config.http2Port with TLS or OAuth2 (the
NSSF then serves HTTP/2 only) or with coreConfig.httpVersion 2, else nssf.config.http1Port. The AMF
calls the NSSF with the shared http_version.
*/}}
{{- define "firecell-5gc.nssfAmfPort" -}}
{{- $sbi := .Values.global.sbi -}}
{{- $cfg := .Values.nssf.config -}}
{{- if or $sbi.tls.enabled $sbi.oauth2.enabled (eq (int .Values.coreConfig.httpVersion) 2) -}}
{{- $cfg.http2Port -}}
{{- else -}}
{{- $cfg.http1Port -}}
{{- end -}}
{{- end }}

{{/*
The EIR's effective auth profile: eir.config.authProfile, with auto (the default) resolved to
commercial when global.sbi.tls and global.sbi.oauth2 are both on, else lab. The commercial profile
checks the NRF's access tokens (JWT); the lab profile knows only its static tokens and answers 401
to the AMF's NRF token.
*/}}
{{- define "firecell-5gc.eirProfile" -}}
{{- $p := .Values.eir.config.authProfile | default "auto" -}}
{{- if eq $p "auto" -}}
{{- ternary "commercial" "lab" (and .Values.global.sbi.tls.enabled .Values.global.sbi.oauth2.enabled) -}}
{{- else if has $p (list "lab" "commercial") -}}
{{- $p -}}
{{- else -}}
{{- fail (printf "eir.config.authProfile must be auto, lab or commercial (got %q)" $p) -}}
{{- end -}}
{{- end }}

{{/* The EIR's cleartext health port: 0 when authProfile auto resolves to commercial (the EIR
serves none there), else eir.config.healthHttp1Port. */}}
{{- define "firecell-5gc.eirHealthPort" -}}
{{- if and (eq (.Values.eir.config.authProfile | default "auto") "auto") (eq (include "firecell-5gc.eirProfile" .) "commercial") -}}
0
{{- else -}}
{{- .Values.eir.config.healthHttp1Port -}}
{{- end -}}
{{- end }}

{{/* "true" when the Rx-N5 IWF is rendered (Kamailio IMS with ims.rxN5Iwf.enabled), else empty. */}}
{{- define "firecell-5gc.rxN5IwfEnabled" -}}
{{- if and .Values.ims.enabled (eq (.Values.ims.engine | default "kamailio") "kamailio") .Values.ims.rxN5Iwf.enabled -}}
true
{{- end -}}
{{- end }}

{{/*
nfInstanceId of the Rx-N5 IWF at the NRF: ims.rxN5Iwf.nrf.nfInstanceId, else a UUID version 4
derived from the namespace, so it stays the same across restarts and upgrades (the IWF draws a
new random one at every start without it). The NRF checks the version 4 form (validate_uuid).
*/}}
{{- define "firecell-5gc.rxN5IwfNfInstanceId" -}}
{{- with .Values.ims.rxN5Iwf.nrf.nfInstanceId -}}
{{- . -}}
{{- else -}}
{{- $h := sha256sum (printf "%s/ims-rx-n5-iwf" .Values.global.namespace) -}}
{{- $c := substr 16 17 $h -}}
{{- $variant := "b" -}}
{{- if contains $c "0123" }}{{ $variant = "8" }}{{ else if contains $c "4567" }}{{ $variant = "9" }}{{ else if contains $c "89ab" }}{{ $variant = "a" }}{{ end -}}
{{- printf "%s-%s-4%s-%s%s-%s" (substr 0 8 $h) (substr 8 12 $h) (substr 13 16 $h) $variant (substr 17 20 $h) (substr 20 32 $h) -}}
{{- end -}}
{{- end }}

{{/*
LIM-146: the Cluster-policy UDSF Service <udsf.serviceName>-cluster, the fallback of a UDSF lease
client whose node-local copy does not answer (cn5g-n2-front N2F_UDSF_FALLBACK_URI). With udsf
in global.sbi.nodeLocalServices, oai-udsf reaches only the UDSF on the caller's node, and while
that pod is replaced (3.6-4.1 s on fc-ha, LIM-94) nothing answers there: the front's leases
(TTL 3 s - margin 850 ms after the last renew send) would end. The client asks the node-local
Service first and this one only after no usable answer, so no endpoint of a lost node is called
while the local UDSF answers. Rendered only with udsf.enabled, udsf node-local,
udsf.clusterFallback true (default) and the clients dialling this chart's UDSF (udsf.host unset
or naming oai-udsf). Usage: include "firecell-5gc.udsfFallbackService" . -> the name or "".
*/}}
{{- define "firecell-5gc.udsfFallbackService" -}}
{{- $us := .Values.udsf | default dict -}}
{{- if and $us.enabled (ne (toString (dig "clusterFallback" true $us)) "false") (eq (include "firecell-5gc.sbiNodeLocal" (dict "root" . "nf" "udsf")) "Local") -}}
{{- $svc := $us.serviceName | default "oai-udsf" -}}
{{- $uhost := toString ($us.host | default $svc) -}}
{{- if regexMatch (printf "^%s(\\.%s(\\.svc(\\..+)?)?)?$" (regexQuoteMeta (lower $svc)) (regexQuoteMeta (lower .Values.global.namespace))) (lower $uhost) -}}
{{- printf "%s-cluster" $svc -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/* LIM-146: the fallback base URI scheme://<udsf.serviceName>-cluster:<udsf.sbiPort> (the
scheme of the SBI), or "". The N2 front reads it as N2F_UDSF_FALLBACK_URI, the AMF and SMF lease
client (cn5g-common-src#233) as UDSF_LEASE_FALLBACK_URI; each keeps its primary's API path. */}}
{{- define "firecell-5gc.udsfFallbackUri" -}}
{{- with include "firecell-5gc.udsfFallbackService" . -}}
{{- printf "%s://%s:%v" (ternary "https" "http" $.Values.global.sbi.tls.enabled) . ($.Values.udsf.sbiPort | default 8080) -}}
{{- end -}}
{{- end }}

{{/* dict: ctx (root), nf. The Service an NF's SBI certificate is issued for (its commonName). */}}
{{- define "firecell-5gc.sbiCertService" -}}
{{- if eq .nf "udsf" -}}
{{- .ctx.Values.udsf.serviceName | default "oai-udsf" -}}
{{- else if eq .nf "rx-n5-iwf" -}}
ims-rx-n5-iwf
{{- else if eq .nf "n2-front" -}}
n2-front
{{- else -}}
{{- printf "oai-%s" .nf -}}
{{- end -}}
{{- end }}

{{/*
dict: ctx (root), nf, base (optional: true = without the AD-214 SMF seat names, i.e. the names a
certificate made by an earlier chart holds). The DNS names of an NF's SBI certificate (a YAML
list): the Service in its short and namespace forms. The NFs dial the UDSF by udsf.host (shared config nfs.udsf.host), which
may differ from the Service name: it must be in the certificate too.
*/}}
{{- define "firecell-5gc.sbiCertDnsNames" -}}
{{- $ns := .ctx.Values.global.namespace -}}
{{- $svc := include "firecell-5gc.sbiCertService" . -}}
{{- $names := list $svc -}}
{{- if and (eq .nf "udsf") .ctx.Values.udsf.host (ne .ctx.Values.udsf.host $svc) -}}
{{- $names = append $names .ctx.Values.udsf.host -}}
{{- end -}}
{{- /* LIM-146: the fallback Service name, so a client that verifies the peer accepts the
       UDSF there too. Not a base name: adding it re-issues the UDSF certificate once (same CA). */}}
{{- if and (eq .nf "udsf") (not .base) -}}
{{- with include "firecell-5gc.udsfFallbackService" .ctx -}}
{{- $names = append $names . -}}
{{- end -}}
{{- end -}}
{{- range $n := $names }}
- {{ $n }}
- {{ $n }}.{{ $ns }}
- {{ $n }}.{{ $ns }}.svc
- {{ $n }}.{{ $ns }}.svc.cluster.local
{{- end }}
{{- if and (eq .nf "smf") (not .base) (include "firecell-5gc.smfAaWorkload" .ctx) }}
{{- /* AD-214 / AD-181: every SMF seat's own FQDN, which the seat channel checks against the
       host of the peer's internalApiRoot (verify_peer), and the set URI host with
       clusterDomain. FIXME(limitation): one certificate and key for all seats, so a seat
       can present another seat's name; per-seat certificates need a per-pod issuer
       (cert-manager). With global.sbi.tls.source secret the site adds these names. */}}
{{- $aa := .ctx.Values.smf.activeActive }}
{{- $dom := $aa.clusterDomain | default "cluster.local" }}
{{- if ne $dom "cluster.local" }}
- oai-smf.{{ $ns }}.svc.{{ $dom }}
{{- end }}
{{- $d := include "firecell-5gc.smfAaDomain" .ctx }}
{{- range $i := until (int $aa.replicas) }}
- {{ $aa.statefulSetName | default "oai-smf-aa" }}-{{ $i }}.{{ $d }}
{{- end }}
{{- end }}
{{- if and (eq .nf "amf") (not .base) (include "firecell-5gc.amfAaSeatCallsOn" .ctx) }}
{{- /* LIM-104: with amf.activeActive.liveOwnerTransfer on (LIM-115: or sbiForward on), a
       seat calls the owner seat at
       <statefulSetName>-<n>.<headlessServiceName> (the short name, resolved through the pod's
       search list) and its client checks that host against the peer certificate (curl
       CURLOPT_SSL_VERIFYHOST 2 with verifyPeer). Every seat's name, short and qualified, one
       per StatefulSet ordinal. FIXME(limitation): one certificate and key for all seats, as
       the SMF seats above. With global.sbi.tls.source secret the site adds these names.
       FIXME(LIM-114): with source certManager, turning the key on rolls the seats before
       cert-manager re-issues the certificate; a seat that starts first serves the old one
       (no seat names) until its next restart (values.yaml: set the key once the AMF
       Certificate is Ready, or restart the seats then). */}}
{{- $aa := .ctx.Values.amf.activeActive }}
{{- $sts := $aa.statefulSetName | default "oai-amf-aa" }}
{{- $hs := $aa.headlessServiceName | default "oai-amf-aa" }}
{{- $dom := $aa.clusterDomain | default "cluster.local" }}
{{- $n := len (splitList "," (include "firecell-5gc.amfAaSeats" .ctx | fromYaml).pointers) }}
{{- range $i := until $n }}
- {{ $sts }}-{{ $i }}.{{ $hs }}
- {{ $sts }}-{{ $i }}.{{ $hs }}.{{ $ns }}
- {{ $sts }}-{{ $i }}.{{ $hs }}.{{ $ns }}.svc
- {{ $sts }}-{{ $i }}.{{ $hs }}.{{ $ns }}.svc.{{ $dom }}
{{- end }}
{{- end }}
{{- if and (eq .nf "pcf") (not .base) (include "firecell-5gc.pcfAa" .ctx) }}
{{- /* LIM-184: every PCF seat's own name, the host of its internalApiRoot that a peer seat
       checks against the certificate on the seat-to-seat forward. Same FIXME(limitation)
       as the SMF: one certificate and key for all seats. */}}
{{- $d := include "firecell-5gc.pcfAaDomain" .ctx }}
{{- range $i := until (int (include "firecell-5gc.nfHaReplicas" (dict "root" .ctx "nf" "pcf"))) }}
- oai-pcf-aa-{{ $i }}.{{ $d }}
{{- end }}
{{- end }}
{{- end }}

{{/*
"true" when the AMF seats run with amf.activeActive.liveOwnerTransfer on (on or true), the
seats then call each other on the SBI (LIM-104). Empty otherwise.
*/}}
{{- define "firecell-5gc.amfAaLiveTransferOn" -}}
{{- $aa := .Values.amf.activeActive | default dict -}}
{{- if and .Values.amf.enabled $aa.enabled (has (toString $aa.liveOwnerTransfer) (list "on" "true")) -}}
true
{{- end -}}
{{- end }}

{{/*
"true" when the AMF seats call each other on the SBI: amf.activeActive.liveOwnerTransfer on
(LIM-104, the transfer route) or amf.activeActive.sbiForward on (LIM-115, the N1N2 forward).
The seat certificate names follow it. Empty otherwise.
*/}}
{{- define "firecell-5gc.amfAaSeatCallsOn" -}}
{{- $aa := .Values.amf.activeActive | default dict -}}
{{- if or (include "firecell-5gc.amfAaLiveTransferOn" .) (and .Values.amf.enabled $aa.enabled (has (toString $aa.sbiForward) (list "on" "true"))) -}}
true
{{- end -}}
{{- end }}

{{/* dict: ctx (root), nf */}}
{{- define "firecell-5gc.sbiSecurityMounts" -}}
{{- $sbi := .ctx.Values.global.sbi -}}
{{- if $sbi.tls.enabled }}
- name: sbi-tls
  mountPath: /etc/firecell/sbi-tls
  readOnly: true
{{- end }}
{{- if $sbi.oauth2.enabled }}
- name: sbi-oauth2-public
  mountPath: /etc/firecell/sbi-oauth2
  readOnly: true
{{- if eq .nf "nrf" }}
- name: sbi-oauth2-signing
  mountPath: /etc/firecell/sbi-oauth2-signing
  readOnly: true
{{- end }}
{{- end }}
{{- end }}

{{/* dict: ctx (root), nf */}}
{{- define "firecell-5gc.sbiSecurityVolumes" -}}
{{- $sbi := .ctx.Values.global.sbi -}}
{{- if $sbi.tls.enabled }}
- name: sbi-tls
  secret:
    secretName: {{ printf "%s-%s" $sbi.tls.secretPrefix .nf }}
{{- end }}
{{- if $sbi.oauth2.enabled }}
- name: sbi-oauth2-public
  secret:
    secretName: {{ $sbi.oauth2.publicKeySecret }}
{{- if eq .nf "nrf" }}
- name: sbi-oauth2-signing
  secret:
    secretName: {{ $sbi.oauth2.signingKeySecret }}
{{- end }}
{{- end }}
{{- end }}


{{- /*
  A whole number from values as a decimal string, or "" when it is not one.
  Values from a YAML file are float64 (1000000 prints as 1e+06 through
  toString), --set gives int64: both are accepted when they have no fractional
  part. Strings, booleans and fractions give "".
*/ -}}
{{- define "firecell-5gc.wholeNumber" -}}
{{- if or (kindIs "int" .) (kindIs "int64" .) -}}
{{- int64 . -}}
{{- else if and (kindIs "float64" .) (eq (float64 (int64 .)) .) -}}
{{- int64 . -}}
{{- end -}}
{{- end }}

{{/*
AD-130 per-seat active-active: amf.activeActive.seats renders both seat lists, so
the AMF and the N2 front cannot drift. Returns YAML {pointers, n2fSeats}, or ""
with no seats.
- AMF_AA_SEAT_POINTERS (cn5g-amf src/common/amf_aa_seat.hpp): comma list, no
  spaces, position = seat, each exactly 2 hex digits 00-3F, unique, entry 0 =
  the AMF's amf_pointer.
- N2F_SEATS (cn5g-n2-front src/config/n2f_config.cpp, LLD-N2-FRONT §4):
  "<index>:<pointer>:<addr>[|addr]" comma list; addr host[:port], default port
  38412, all addresses of a seat on one port.
The chart allows 32 seats (0-31), not the 64 both sides parse: the AMF refuses
seats above kMaxUsableSeat 31 (accelleran/cn5g-amf#273), because AMF UE NGAP IDs
from seat 32 up need the NGAP codec fix accelleran/cn5g-common-src#141. Keep the
cap until the AMF raises kMaxUsableSeat (an AMF cap-lift PR after that fix).
*/}}
{{- define "firecell-5gc.amfAaSeats" -}}
{{- $aa := .Values.amf.activeActive | default dict -}}
{{- $seats := $aa.seats | default list -}}
{{- if $seats -}}
{{- if not (kindIs "slice" $seats) -}}
{{- fail "amf.activeActive.seats must be a list of {pointer, address} entries (AD-130)" -}}
{{- end -}}
{{- if gt (len $seats) 32 -}}
{{- fail (printf "amf.activeActive.seats has %d entries: at most 32 (seats 0-31) until the AMF raises kMaxUsableSeat 31 (accelleran/cn5g-amf#273; codec fix accelleran/cn5g-common-src#141) (AD-130)" (len $seats)) -}}
{{- end -}}
{{- $sts := $aa.statefulSetName | default "oai-amf-aa" -}}
{{- $svc := $aa.headlessServiceName | default "oai-amf-aa" -}}
{{- $ns := .Values.global.namespace -}}
{{- $domain := $aa.clusterDomain | default "cluster.local" -}}
{{- $seen := dict -}}
{{- $seenAddr := dict -}}
{{- $ptrs := list -}}
{{- $front := list -}}
{{- range $i, $seat := $seats -}}
{{- if not (kindIs "map" $seat) -}}
{{- fail (printf "amf.activeActive.seats[%d] must be a map with a pointer (AD-130)" $i) -}}
{{- end -}}
{{- if not (kindIs "string" $seat.pointer) -}}
{{- fail (printf "amf.activeActive.seats[%d].pointer must be a quoted string of 2 hex digits 00-3F, for example \"01\" (AD-130)" $i) -}}
{{- end -}}
{{- if not (regexMatch "^[0-3][0-9A-Fa-f]$" $seat.pointer) -}}
{{- fail (printf "amf.activeActive.seats[%d].pointer %q: exactly 2 hex digits 00-3F (AD-130)" $i $seat.pointer) -}}
{{- end -}}
{{- $key := lower $seat.pointer -}}
{{- if hasKey $seen $key -}}
{{- fail (printf "amf.activeActive.seats[%d].pointer %q is also seat %v's: pointers must be unique (AD-130)" $i $seat.pointer (get $seen $key)) -}}
{{- end -}}
{{- $_ := set $seen $key $i -}}
{{- $addrs := list -}}
{{- if kindIs "invalid" $seat.address -}}
{{- $addrs = list (printf "%s-%d.%s.%s.svc.%s:38412" $sts $i $svc $ns $domain) -}}
{{- else if kindIs "slice" $seat.address -}}
{{- $addrs = $seat.address -}}
{{- else -}}
{{- $addrs = list $seat.address -}}
{{- end -}}
{{- if not $addrs -}}
{{- fail (printf "amf.activeActive.seats[%d].address is empty (AD-130); leave it out (or null) for the default" $i) -}}
{{- end -}}
{{- $seatPort := "" -}}
{{- range $addrs -}}
{{- /* The N2 front's host[:port] grammar: a host or a bracketed IPv6 literal, an
       optional port 1-65535 (default 38412). */ -}}
{{- if or (not (kindIs "string" .)) (not (regexMatch "^(\\[[0-9A-Fa-f:.]+\\]|[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*\\.?)(:[0-9]{1,5})?$" (toString .))) -}}
{{- fail (printf "amf.activeActive.seats[%d].address %v: host[:port] or [IPv6]:port, no commas, '|' or spaces (AD-130)" $i .) -}}
{{- end -}}
{{- $port := "38412" -}}
{{- $hostPart := . -}}
{{- if regexMatch ":[0-9]{1,5}$" . -}}
{{- $raw := trimPrefix ":" (regexFind ":[0-9]{1,5}$" .) -}}
{{- $hostPart = trimSuffix (printf ":%s" $raw) . -}}
{{- /* Compare ports as numbers: the front reads 080 as 80. */ -}}
{{- $port = toString (atoi $raw) -}}
{{- end -}}
{{- if or (lt (atoi $port) 1) (gt (atoi $port) 65535) -}}
{{- fail (printf "amf.activeActive.seats[%d].address %s: port must be 1-65535 (AD-130)" $i .) -}}
{{- end -}}
{{- if not $seatPort -}}
{{- $seatPort = $port -}}
{{- else if ne $seatPort $port -}}
{{- fail (printf "amf.activeActive.seats[%d]: all addresses of a seat must use one port (%s and %s); the N2 front uses the first address's port and ignores the others (AD-130)" $i $seatPort $port) -}}
{{- end -}}
{{- /* Same address: host compared without case and without a trailing dot (DNS
       names; an IP literal is compared as written: the chart does not resolve
       names or normalise IPv6 spellings). */ -}}
{{- $norm := printf "%s:%s" (lower (trimSuffix "." $hostPart)) $port -}}
{{- if hasKey $seenAddr $norm -}}
{{- $other := get $seenAddr $norm -}}
{{- if eq (toString $other) (toString $i) -}}
{{- fail (printf "amf.activeActive.seats[%d].address %s is listed twice for this seat (AD-130)" $i .) -}}
{{- end -}}
{{- fail (printf "amf.activeActive.seats[%d].address %s is also seat %v's: each seat needs its own N2 address (AD-130)" $i . $other) -}}
{{- end -}}
{{- $_ := set $seenAddr $norm $i -}}
{{- end -}}
{{- $ptrs = append $ptrs $seat.pointer -}}
{{- $front = append $front (printf "%d:%s:%s" $i $seat.pointer (join "|" $addrs)) -}}
{{- end -}}
{{- $p0 := (index $seats 0).pointer -}}
{{- if ne (lower $p0) (lower (toString .Values.coreConfig.amf.amfPointer)) -}}
{{- fail (printf "amf.activeActive.seats[0].pointer %q must be coreConfig.amf.amfPointer %q: seat 0 keeps today's AMF Pointer (AD-130)" $p0 (toString .Values.coreConfig.amf.amfPointer)) -}}
{{- end -}}
pointers: {{ join "," $ptrs | quote }}
n2fSeats: {{ join "," $front | quote }}
{{- end -}}
{{- end -}}

{{/*
AD-152 per-seat AMF workload: "true" when amf.activeActive.enabled, after the
refusals below, else "". With it the AMF workload is StatefulSet
amf.activeActive.statefulSetName (one pod per seat) with headless Service
amf.activeActive.headlessServiceName, instead of Deployment oai-amf.
*/}}
{{- define "firecell-5gc.amfAaWorkload" -}}
{{- $aa := .Values.amf.activeActive | default dict -}}
{{- if $aa.enabled -}}
{{- $seats := include "firecell-5gc.amfAaSeats" . | fromYaml -}}
{{- if not $seats -}}
{{- fail "amf.activeActive.enabled needs amf.activeActive.seats: the per-seat AMF StatefulSet runs one pod per seat (AD-152)" -}}
{{- end -}}
{{- $sts := $aa.statefulSetName | default "oai-amf-aa" -}}
{{- $svc := $aa.headlessServiceName | default "oai-amf-aa" -}}
{{- /* The pods are <sts>-<n>; the controller-revision-hash label value is <sts>-<10 chars> (63 max). */ -}}
{{- if or (gt (len $sts) 52) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $sts)) -}}
{{- fail (printf "amf.activeActive.statefulSetName %q: a DNS label of at most 52 characters (AD-152)" $sts) -}}
{{- end -}}
{{- if or (gt (len $svc) 63) (not (regexMatch "^[a-z]([-a-z0-9]*[a-z0-9])?$" $svc)) -}}
{{- fail (printf "amf.activeActive.headlessServiceName %q: a DNS-1035 label of at most 63 characters (AD-152)" $svc) -}}
{{- end -}}
{{- if eq $svc "oai-amf" -}}
{{- fail "amf.activeActive.headlessServiceName must not be oai-amf: that is the set-level AMF Service, which stays (AD-152)" -}}
{{- end -}}
{{- if eq $svc "oai-amf-external" -}}
{{- fail "amf.activeActive.headlessServiceName must not be oai-amf-external: that is the AMF's outside Service" -}}
{{- end -}}
{{- if dig "warmStandby" "enabled" false .Values.amf -}}
{{- fail "amf.activeActive.enabled with amf.warmStandby.enabled: per-seat active-active replaces the warm standby, use one of them (AD-152)" -}}
{{- end -}}
{{- if dig "n2Address" "enabled" false .Values.amf -}}
{{- fail "amf.activeActive.enabled with amf.n2Address.enabled: seats cannot be used with amf.n2Address (N2D-1); each seat is reached on its pod address through the headless Service (AD-152)" -}}
{{- end -}}
{{- if and (include "firecell-5gc.amfHeadlessN2On" .) (eq (toString (dig "headlessN2" "serviceName" "oai-amf-n2" .Values.amf)) $svc) -}}
{{- fail (printf "amf.headlessN2.serviceName %q is amf.activeActive.headlessServiceName: the two headless Services need different names (AD-152)" $svc) -}}
{{- end -}}
{{- if and .Values.amf.fcaps.enabled (ne (toString .Values.amf.fcaps.intentMode) "configmap") -}}
{{- fail "amf.activeActive.enabled with amf.fcaps.intentMode pvc: every seat would mount the one ReadWriteOnce claim oai-amf-cm-state; use intentMode configmap (AD-152)" -}}
{{- end -}}
{{- $oldPods := false -}}
{{- range (lookup "v1" "Pod" .Values.global.namespace "").items | default list -}}
{{- if eq (dig "metadata" "labels" "app" "" .) "oai-amf" -}}
{{- range (.metadata.ownerReferences | default list) -}}
{{- if eq .kind "ReplicaSet" -}}{{- $oldPods = true -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* lane12 L1: Helm deletes a dropped Deployment with background propagation, so the
       object is gone at once while its pod still runs its grace period; check the pods too. */ -}}
{{- if and (not $aa.allowDirectSwitch) (or (lookup "apps/v1" "Deployment" .Values.global.namespace "oai-amf") $oldPods) -}}
{{- /* FIXME(R-1, PLAN-HA-SWITCH §2a, AD-202): the make-before-break migration from the
       single-AMF Deployment to the seats (the old AMF keeps serving while seat 0 starts and
       pre-restores; the Deployment goes only after the hand-over, as LLD-SMF-SEATS-DELTA
       §3.8) needs the AMF migration rule (owner: lane1: a seat does not serve while the
       NF-wide writer lease is held) and a keep-the-Deployment step in the chart (owner:
       lane5). Until then this one-time move is refused. */ -}}
{{- fail "amf.activeActive.enabled while Deployment oai-amf still exists: the move from the single-AMF Deployment to the seats is not supported yet (AD-202). In one apply the old AMF pod would run its grace period next to the starting seats, all of them matching the AMF Services, and a make-before-break migration (R-1) needs the AMF migration rule and a chart step that do not exist yet. Until then: a maintenance window (amf.enabled false first; this stops the AMF service and does not meet R-1), or amf.activeActive.allowDirectSwitch (preview; the old pod and the seats overlap for its grace period). Until accelleran/ocudu#1090 lands the gNB re-runs NG Setup towards the N2 front anyway, so this one-time move is the short-window R-1 exception of AD-186(c)" -}}
{{- end -}}
{{- if and (or .Values.udsf.enabled (eq (.Values.coreConfig.amf.enableUdsf | default "no" | toString | lower) "yes")) (not $aa.preview) -}}
{{- fail "amf.activeActive.enabled with the UDSF on (udsf.enabled or coreConfig.amf.enableUdsf yes) needs amf.activeActive.preview: the seats (seat leases, lazy and bulk adoption, the new GUTI after an adoption behind amf.activeActive.reguti) are not lab-tested, so seat mode is not for production (AD-152)" -}}
{{- end -}}
{{- if not (kindIs "invalid" $aa.leaseTtlSeconds) -}}
{{- $t := include "firecell-5gc.wholeNumber" $aa.leaseTtlSeconds -}}
{{- if or (not $t) (lt (int64 $t) 3) (gt (int64 $t) 15) -}}
{{- fail (printf "amf.activeActive.leaseTtlSeconds %v: a whole number of seconds 3-15 (AMF_UDSF_LEASE_TTL_SECONDS; the AMF does not start with another value)" $aa.leaseTtlSeconds) -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "invalid" $aa.adoptionGraceMs) -}}
{{- $g := include "firecell-5gc.wholeNumber" $aa.adoptionGraceMs -}}
{{- if or (not $g) (lt (int64 $g) 2000) (gt (int64 $g) 60000) -}}
{{- fail (printf "amf.activeActive.adoptionGraceMs %v: a whole number of milliseconds 2000-60000, the UDSF's UDSF_ADOPTION_GRACE_MS (AMF_UDSF_ADOPTION_GRACE_MS; the AMF does not start with another value)" $aa.adoptionGraceMs) -}}
{{- end -}}
{{- end -}}
{{- with $aa.reguti -}}
{{- if not (has (toString .) (list "none" "cuc" "nextRegistration")) -}}
{{- fail (printf "amf.activeActive.reguti %q: none, cuc or nextRegistration (AMF_AA_REGUTI; the AMF uses none for any other value)" (toString .)) -}}
{{- end -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
AMF_UDSF_ADOPTION_GRACE_MS of the AMF seats: the UDSF's adoption grace G, which the AMF
cannot read from the UDSF and uses for its park hold cap (TTL + G + 1 s). "" = not
rendered (the AMF default 2000, the cn5g-udsf default). amf.activeActive.adoptionGraceMs
when set; else, with this chart's UDSF on a Sentinel or statefulset Redis layout (where the
chart gives the UDSF UDSF_ADOPTION_GRACE_MS, udsf/deployment.yaml), that value. When udsf.host
names another UDSF, the value is required (as n2front.compat.adoptionGraceMs, AD-283): this
chart's Redis layout says nothing about that UDSF's G. Seats without the UDSF (udsf.enabled
false and coreConfig.amf.enableUdsf not yes) have no seat leases: "" (unused).
*/}}
{{- define "firecell-5gc.amfSeatGraceMs" -}}
{{- $aa := .Values.amf.activeActive | default dict -}}
{{- include "firecell-5gc.seatGraceMs" (dict "root" . "nf" "amf" "explicit" $aa.adoptionGraceMs "usesUdsf" (or .Values.udsf.enabled (eq (.Values.coreConfig.amf.enableUdsf | default "no" | toString | lower) "yes"))) -}}
{{- end -}}

{{/*
SMF_UDSF_ADOPTION_GRACE_MS of the SMF seats (accelleran/cn5g-smf#311): the UDSF's G, which
the SMF uses for its park hold cap (seat TTL + G + 1 s). Same rule as amfSeatGraceMs, from
smf.activeActive.adoptionGraceMs and coreConfig.smf.enableUdsf. Rendered with the seats only.
The warm standby's holder step-down (probe-age mode) gets the same G from
firecell-5gc.holderStepDownGraceMs (smf.holderStepDown.adoptionGraceMs).
*/}}
{{- define "firecell-5gc.smfSeatGraceMs" -}}
{{- $aa := .Values.smf.activeActive | default dict -}}
{{- include "firecell-5gc.seatGraceMs" (dict "root" . "nf" "smf" "explicit" $aa.adoptionGraceMs "usesUdsf" (or .Values.udsf.enabled (eq (.Values.coreConfig.smf.enableUdsf | default "no" | toString | lower) "yes"))) -}}
{{- end -}}

{{/*
The UDSF's adoption grace G for amfSeatGraceMs, smfSeatGraceMs and holderStepDownGraceMs.
dict: root, nf ("amf" or "smf", for the key and the message), explicit (the key's value),
usesUdsf (the NF uses the UDSF), and for the message: what (default <nf>.activeActive) and
key (default <nf>.activeActive.adoptionGraceMs). Rule as described at amfSeatGraceMs.
*/}}
{{- define "firecell-5gc.seatGraceMs" -}}
{{- $root := .root -}}
{{- if not (kindIs "invalid" .explicit) -}}
{{- include "firecell-5gc.wholeNumber" .explicit -}}
{{- else if .usesUdsf -}}
{{- $us := $root.Values.udsf | default dict -}}
{{- $svc := $us.serviceName | default "oai-udsf" -}}
{{- $uhost := toString ($us.host | default $svc) -}}
{{- $ownUdsf := regexMatch (printf "^%s(\\.%s(\\.svc(\\..+)?)?)?$" (regexQuoteMeta (lower $svc)) (regexQuoteMeta (lower $root.Values.global.namespace))) (lower $uhost) -}}
{{- if not $ownUdsf -}}
{{- $what := .what | default (printf "%s.activeActive" .nf) -}}
{{- $key := .key | default (printf "%s.activeActive.adoptionGraceMs" .nf) -}}
{{- fail (printf "%s with udsf.host %q (not this chart's UDSF Service %s): set %s to that UDSF's UDSF_ADOPTION_GRACE_MS; the %s cannot read it" $what $uhost $svc $key (upper .nf)) -}}
{{- else if $us.enabled -}}
{{- $ur := $us.redis | default dict -}}
{{- if or (eq (toString $ur.mode) "sentinel-sidecar") (eq (toString $ur.layout) "statefulset") -}}
{{- int64 (dig "sentinel" "adoptionGraceMs" 2000 $ur) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
N2F_HOLD_UNREACHABLE_MS by n2front.holdUnreachableMode: fixed (default) =
n2front.holdUnreachableMs as before ("" when empty: the n2f default 6000); seatLease = the
AMF seat lease TTL (amf.activeActive.leaseTtlSeconds, else 15) + the seats' G
(firecell-5gc.amfSeatGraceMs, else 2000) + 1 s, the window in which a lost seat becomes
adoptable (the AMF park cap uses the same sum), at most 60000.
*/}}
{{- define "firecell-5gc.n2frontHoldUnreachableMs" -}}
{{- $n := .Values.n2front -}}
{{- $mode := toString ($n.holdUnreachableMode | default "fixed") -}}
{{- if eq $mode "seatLease" -}}
{{- $aa := .Values.amf.activeActive | default dict -}}
{{- $ttl := 15 -}}
{{- if not (kindIs "invalid" $aa.leaseTtlSeconds) -}}{{- $ttl = int64 (include "firecell-5gc.wholeNumber" $aa.leaseTtlSeconds) -}}{{- end -}}
{{- $g := include "firecell-5gc.amfSeatGraceMs" . | default "2000" -}}
{{- $h := add (mul $ttl 1000) (int64 $g) 1000 -}}
{{- if gt $h 60000 -}}
{{- fail (printf "n2front.holdUnreachableMode seatLease: TTL %d s + G %s ms + 1 s = %d ms is above the n2f limit 60000 (N2F_HOLD_UNREACHABLE_MS); lower amf.activeActive.leaseTtlSeconds or the adoption grace" $ttl $g $h) -}}
{{- end -}}
{{- $h -}}
{{- else if eq $mode "fixed" -}}
{{- if not (kindIs "invalid" $n.holdUnreachableMs) -}}{{- include "firecell-5gc.wholeNumber" $n.holdUnreachableMs -}}{{- end -}}
{{- else -}}
{{- fail (printf "n2front.holdUnreachableMode %q: fixed or seatLease" $mode) -}}
{{- end -}}
{{- end -}}

{{/*
AD-152: coreConfig.amf.amfSetId as a decimal number for the N2 front
(N2F_AMF_SET_ID, 0-1023). The AMF reads amfSetId as hex (1-3 digits, 000-3FF,
10 bits: TS 23.003 2.10.1); the front reads the same value as decimal. The only
place the conversion is done.
*/}}
{{- define "firecell-5gc.amfSetIdDecimal" -}}
{{- $raw := toString .Values.coreConfig.amf.amfSetId -}}
{{- if not (regexMatch "^[0-9A-Fa-f]{1,3}$" $raw) -}}
{{- fail (printf "coreConfig.amf.amfSetId %q: 1-3 hex digits, 000-3FF (AD-152)" $raw) -}}
{{- end -}}
{{- $digit := dict "0" 0 "1" 1 "2" 2 "3" 3 "4" 4 "5" 5 "6" 6 "7" 7 "8" 8 "9" 9 "a" 10 "b" 11 "c" 12 "d" 13 "e" 14 "f" 15 -}}
{{- $v := 0 -}}
{{- range $c := splitList "" (lower $raw) -}}
{{- $v = add (mul $v 16) (get $digit $c) -}}
{{- end -}}
{{- if gt (int $v) 1023 -}}
{{- fail (printf "coreConfig.amf.amfSetId %q is %d: the AMF Set ID is 10 bits, 0-1023 (000-3FF) (AD-152)" $raw (int $v)) -}}
{{- end -}}
{{- int $v -}}
{{- end -}}

{{/*
AD-152: the PLMN for the N2 front, "MCC-MNC" (N2F_PLMN) from coreConfig.mcc and
coreConfig.mnc.
*/}}
{{- define "firecell-5gc.n2frontPlmn" -}}
{{- $mcc := toString .Values.coreConfig.mcc -}}
{{- $mnc := toString .Values.coreConfig.mnc -}}
{{- if not (regexMatch "^[0-9]{3}$" $mcc) -}}
{{- fail (printf "coreConfig.mcc %q: 3 digits as a quoted string for the N2 front (AD-152)" $mcc) -}}
{{- end -}}
{{- if not (regexMatch "^[0-9]{2,3}$" $mnc) -}}
{{- fail (printf "coreConfig.mnc %q: 2 or 3 digits as a quoted string for the N2 front (AD-152)" $mnc) -}}
{{- end -}}
{{- printf "%s-%s" $mcc $mnc -}}
{{- end -}}

{{/*
D-12: "true" when the headless N2 Service (amf.headlessN2.serviceName) renders. Unset
amf.headlessN2.enabled (the default) means on, unless the N2 front (n2front.enabled) or the N2
address on the AMF pod (amf.n2Address.enabled, N2D-1) is on: each gives the gNB another N2 address
and refuses a headless NGAP Service. An explicit true is kept, and those two modes then fail the
render as before; an explicit false turns it off.
*/}}
{{- define "firecell-5gc.amfHeadlessN2On" -}}
{{- $e := index (.Values.amf.headlessN2 | default dict) "enabled" -}}
{{- if kindIs "invalid" $e -}}
{{- if not (or (dig "enabled" false (.Values.n2front | default dict)) (dig "enabled" false (.Values.amf.n2Address | default dict))) -}}true{{- end -}}
{{- else if $e -}}true{{- end -}}
{{- end -}}
{{/*
AD-152 N2 front: the refusals, then YAML {extAddrs: [<comma list per ordinal>]}.
Called only with n2front.enabled.
*/}}
{{/*
"true" when the N2 front renders (n2front.enabled with the per-seat AMF). Then N2 goes
only through the front: Service oai-amf carries no NGAP port (AD-152).
*/}}
{{- define "firecell-5gc.n2frontOn" -}}
{{- if and .Values.amf.enabled (dig "enabled" false (.Values.n2front | default dict)) (include "firecell-5gc.amfAaWorkload" .) -}}true{{- end -}}
{{- end -}}
{{/*
AD-286 (N2-10): "true" when NetworkPolicy n2-front-mns renders: network policies on and the
N2 front on. cp-isolation then leaves app n2-front out, so that policy is the front's only one.
*/}}
{{- define "firecell-5gc.n2frontMnsPolicyOn" -}}
{{- if and .Values.networkPolicies.enabled (include "firecell-5gc.n2frontOn" .) -}}true{{- end -}}
{{- end -}}
{{/*
"true" when the argument is a numeric IPv6 address in RFC 4291 §2.2 text form without an
embedded dotted IPv4 part: 1-4 hex digits per group, either 8 groups, or at most 7 groups
with one "::". This replaces the colon-count pattern ([0-9A-Fa-f]{0,4}:){2,7}, which refused
valid 8-colon spellings such as ::1:2:3:4:5:6:7 (lane12 #2016 L1(b)) and let ":::" or two
"::" through. Dotted forms (::ffff:a.b.c.d, 64:ff9b::a.b.c.d) are still refused.
*/}}
{{- define "firecell-5gc.ipv6Literal" -}}
{{- $ip := lower (toString .) -}}
{{- $ok := and (regexMatch "^[0-9a-f:]+$" $ip) (not (contains ":::" $ip)) (le (len (splitList "::" $ip)) 2) -}}
{{- if $ok -}}
{{- $halves := splitList "::" $ip -}}
{{- $groups := list -}}
{{- range $h := $halves -}}
{{- if $h -}}{{- $groups = concat $groups (splitList ":" $h) -}}{{- end -}}
{{- end -}}
{{- range $g := $groups -}}
{{- if not (regexMatch "^[0-9a-f]{1,4}$" $g) -}}{{- $ok = false -}}{{- end -}}
{{- end -}}
{{- if eq (len $halves) 1 -}}
{{- $ok = and $ok (eq (len $groups) 8) -}}
{{- else -}}
{{- $ok = and $ok (le (len $groups) 7) -}}
{{- end -}}
{{- end -}}
{{- if $ok -}}true{{- end -}}
{{- end -}}
{{/*
AD-337b: the site of the AMF and SMF seat leases, NF_SITE (amf.<site>.seat-<n>,
smf.<site>.seat-<n>; cs udsf/nf_seat.cpp :229/:241 at 4938e72, default site0, 1-32 of
a-z, 0-9, -): amf.activeActive.site when set, else "site0", the NFs' default. Never taken
from n2front.site. Nothing adopts a renamed seat's old records. AMF: owner-filtered
recovery restores none of them (amf_seat_lease.hpp :178-189 at 7a84ab22). SMF on rc-03:
the seat restores every record (smf_app.cpp:2384 at 5bf75fdb), but its writes on them get
409 OWNER_LEASE_LIVE until the old lease's expiry + G (cn5g-udsf 84244001
storage/cas.go:434); after that only a write with If-Match on the record's generation takes
it over, '*' or no If-Match gets 428 PRECONDITION_REQUIRED (cas.go:435-438); with restore
by owner (accelleran/cn5g-smf#258) it skips them (smf_app.cpp:5986 at 4435e21d). So the
only rename is an explicit change of this key, after a drain. The N2 front keeps N2F_SITE =
n2front.site and must equal this value (n2frontChecks). FIXME(limitation, owner: lane6 /
lane1): no adoption of an orphaned seat's records before P2c / A-7b.
*/}}
{{- define "firecell-5gc.nfSite" -}}
{{- $site := toString (dig "activeActive" "site" "" (.Values.amf | default dict)) | default "site0" -}}
{{- if not (regexMatch "^[a-z0-9-]{1,32}$" $site) -}}
{{- fail (printf "amf.activeActive.site %q: 1-32 characters a-z, 0-9 and - (NF_SITE, the UDSF seat-lease ID grammar, cs udsf/nf_seat.cpp :229/:241 at 4938e72) (AD-337b)" $site) -}}
{{- end -}}
{{- $site -}}
{{- end -}}
{{- define "firecell-5gc.n2frontChecks" -}}
{{- $n := .Values.n2front -}}
{{- if not .Values.amf.enabled -}}
{{- fail "n2front.enabled needs amf.enabled: the front reads the AMF seat lists (ConfigMap oai-amf-aa-seats) (AD-152)" -}}
{{- end -}}
{{- if not $n.preview -}}
{{- fail "n2front.enabled without n2front.preview: the N2 front has not yet carried a real gNB on a cluster (lab bring-up pending), and its probes (n2front.probes, default off) are not lab-tested. Set n2front.preview to render it anyway (AD-152)" -}}
{{- end -}}
{{- if dig "headlessN2" "enabled" false .Values.amf -}}
{{- fail "n2front.enabled with amf.headlessN2.enabled: with the front, N2 goes only through the front to the seats' headless DNS; a headless NGAP Service over all seats would let a gNB bypass it (AD-152)" -}}
{{- end -}}
{{- if not (include "firecell-5gc.amfAaWorkload" .) -}}
{{- fail "n2front.enabled needs amf.activeActive.enabled with amf.activeActive.seats: the front serves the per-seat AMF (AD-152)" -}}
{{- end -}}
{{- $seats := include "firecell-5gc.amfAaSeats" . | fromYaml -}}
{{- if or (not ($n.image).repository) (not ($n.image).tag) -}}
{{- fail "n2front.image.repository and n2front.image.tag are empty: there is no default N2 front image; set both, for example ghcr.io/accelleran/cn5g-n2-front with a CI tag (pr-<N>-<sha>, edge-<sha>) or a build of target oai-n2-front of docker/Dockerfile.n2-front.ubuntu (AD-152)" -}}
{{- end -}}
{{- $replicas := include "firecell-5gc.wholeNumber" $n.replicas -}}
{{- if or (not $replicas) (lt (int64 $replicas) 1) (gt (int64 $replicas) 255) -}}
{{- fail (printf "n2front.replicas %v: 1-255 (the endpoint ID N2F_ENDPOINT_ID is the ordinal, 0-255) (AD-152)" $n.replicas) -}}
{{- end -}}
{{- $site := toString ($n.site | default "") -}}
{{- if not $site -}}
{{- fail "n2front.site is empty: the front's UDSF lease IDs carry it (N2F_SITE) (AD-152)" -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9-]{1,32}$" $site) -}}
{{- fail (printf "n2front.site %q: 1-32 characters a-z, 0-9 and - (the UDSF seat-lease ID grammar, contract K-1; the holder refuses anything else) (AD-152)" $site) -}}
{{- end -}}
{{- $seatSite := include "firecell-5gc.nfSite" . -}}
{{- if ne $site $seatSite -}}
{{- fail (printf "n2front.site (%s) must equal amf.activeActive.site (%s): the front looks for the AMF seat leases under its own site. Setting amf.activeActive.site renames the AMF and SMF seat leases: drain the AMF and SMF seats first (their records are not adopted) (AD-337b)" $site $seatSite) -}}
{{- end -}}
{{- if not .Values.udsf.enabled -}}
{{- fail "n2front.enabled needs udsf.enabled: the holder holds its endpoint lease in the UDSF (N2F_UDSF_URI, N2-6a) (AD-152)" -}}
{{- end -}}
{{- range $k := list (list "endpointLeaseTtlS" 3 15) (list "udsfRpcTimeoutMs" 50 10000) (list "holderStatsMs" 1000 60000) -}}
{{- $raw := index $n (index $k 0) -}}
{{- if not (kindIs "invalid" $raw) -}}
{{- $v := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $v) (lt (int64 $v) (int64 (index $k 1))) (gt (int64 $v) (int64 (index $k 2))) -}}
{{- fail (printf "n2front.%s %v: %v-%v (AD-152)" (index $k 0) $raw (index $k 1) (index $k 2)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $name := toString ($n.amfName | default "") -}}
{{- if not $name -}}
{{- fail "n2front.amfName is empty: the AMF Name the front sends in NG Setup Response, the same on every front (N2F_AMF_NAME) (AD-152)" -}}
{{- end -}}
{{- if gt (len $name) 150 -}}
{{- fail (printf "n2front.amfName is %d characters: at most 150 (TS 38.413 AMFName) (AD-152)" (len $name)) -}}
{{- end -}}
{{- if not (regexMatch "^[A-Za-z0-9 '()+,\\-./:=?]+$" $name) -}}
{{- fail (printf "n2front.amfName %q is not a PrintableString (letters, digits, space and ' ( ) + , - . / : = ?) (AD-152)" $name) -}}
{{- end -}}
{{- $port := include "firecell-5gc.wholeNumber" $n.extPort -}}
{{- if or (not $port) (lt (int64 $port) 1) (gt (int64 $port) 65535) -}}
{{- fail (printf "n2front.extPort %v: 1-65535 (AD-152)" $n.extPort) -}}
{{- end -}}
{{- $max := include "firecell-5gc.wholeNumber" $n.holderMaxAssocs -}}
{{- $minMax := add1 (mul 2 (len (splitList "," $seats.pointers))) -}}
{{- if or (not $max) (lt (int64 $max) (int64 $minMax)) (gt (int64 $max) 65536) -}}
{{- fail (printf "n2front.holderMaxAssocs %v: %d-65536 (at least 2 x seats + 1) (AD-152)" $n.holderMaxAssocs $minMax) -}}
{{- end -}}
{{- $ifs := ($n.network).masterInterfaces | default list -}}
{{- if or (not (kindIs "slice" $ifs)) (lt (len $ifs) 1) (gt (len $ifs) 2) -}}
{{- fail "n2front.network.masterInterfaces: 1 or 2 host interfaces, one per SCTP path (AD-152)" -}}
{{- end -}}
{{- range $i, $m := $ifs -}}
{{- if or (not (kindIs "string" $m)) (not $m) -}}
{{- fail (printf "n2front.network.masterInterfaces[%d] must be a host interface name (AD-152)" $i) -}}
{{- end -}}
{{- end -}}
{{- $ext := $n.extAddrs | default list -}}
{{- if or (not (kindIs "slice" $ext)) (ne (len $ext) (int64 $replicas)) -}}
{{- fail (printf "n2front.extAddrs needs one entry per front endpoint (n2front.replicas %v), index = ordinal; each entry a list of 1-2 numeric addresses (AD-152)" $n.replicas) -}}
{{- end -}}
{{- $seen := dict -}}
{{- $out := list -}}
{{- range $i, $e := $ext -}}
{{- $addrs := list -}}
{{- if kindIs "slice" $e -}}
{{- $addrs = $e -}}
{{- else -}}
{{- fail (printf "n2front.extAddrs[%d] must be a list of 1-2 numeric addresses (AD-152)" $i) -}}
{{- end -}}
{{- if or (lt (len $addrs) 1) (gt (len $addrs) (len $ifs)) -}}
{{- fail (printf "n2front.extAddrs[%d] has %d addresses: 1 to %d (one per n2front.network.masterInterfaces path) (AD-152)" $i (len $addrs) (len $ifs)) -}}
{{- end -}}
{{- range $a := $addrs -}}
{{- /* N2-6a: addr/prefix (the holder adds the address to its interface under the endpoint
       lease); the front takes all entries in that form or none, and in Kubernetes the
       addresses exist only once the holder adds them, so the prefix is required. */ -}}
{{- $as := toString $a -}}
{{- $ip := regexReplaceAll "/[0-9]{1,3}$" $as "" -}}
{{- $pfx := trimPrefix "/" (regexFind "/[0-9]{1,3}$" $as) -}}
{{- $v4 := regexMatch "^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" $ip -}}
{{- $v6 := and (eq (include "firecell-5gc.ipv6Literal" $ip) "true") (ne $ip "::") -}}
{{- if or (not (kindIs "string" $a)) (not $pfx) (not (or $v4 $v6)) (lt (atoi $pfx) 1) (gt (atoi $pfx) (ternary 32 128 $v4)) -}}
{{- fail (printf "n2front.extAddrs[%d]: %v must be address/prefix, a numeric IPv4 (prefix 1-32) or IPv6 (prefix 1-128) address, for example 10.0.2.10/24 (N2-6a; AD-152)" $i $a) -}}
{{- end -}}
{{- if hasKey $seen (lower $ip) -}}
{{- fail (printf "n2front.extAddrs[%d]: %s is also endpoint %v's (AD-152)" $i $ip (get $seen (lower $ip))) -}}
{{- end -}}
{{- $_ := set $seen (lower $ip) $i -}}
{{- end -}}
{{- $out = append $out (join "," $addrs) -}}
{{- end -}}
{{- range $k := list "relativeAmfCapacity" "setupWaitMs" "fanoutWaitMs" "holdUnreachableMs" "holdNoSeatMs" -}}
{{- $raw := index $n $k -}}
{{- if not (kindIs "invalid" $raw) -}}
{{- $lim := get (dict "relativeAmfCapacity" (list 0 255) "setupWaitMs" (list 100 60000) "fanoutWaitMs" (list 100 60000) "holdUnreachableMs" (list 0 60000) "holdNoSeatMs" (list 0 60000)) $k -}}
{{- $v := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $v) (lt (int64 $v) (int64 (index $lim 0))) (gt (int64 $v) (int64 (index $lim 1))) -}}
{{- fail (printf "n2front.%s %v: %v-%v (AD-152)" $k $raw (index $lim 0) (index $lim 1)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* n2front.internalSctp: the N2F_INT_* ranges (cn5g-n2-front src/sctp/sctp_profile.cpp
       apply_env); out of range, both containers refuse to start. */ -}}
{{- $isctp := $n.internalSctp | default dict -}}
{{- range $k := list (list "hbIntervalMs" 0 60000) (list "pathMaxRetrans" 0 100) (list "assocMaxRetrans" 0 100) -}}
{{- $raw := index $isctp (index $k 0) -}}
{{- if not (kindIs "invalid" $raw) -}}
{{- $v := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $v) (lt (int64 $v) (int64 (index $k 1))) (gt (int64 $v) (int64 (index $k 2))) -}}
{{- fail (printf "n2front.internalSctp.%s %v: a whole number %v-%v (N2F_INT_*; sctp-holder and n2f do not start with a value out of range)" (index $k 0) $raw (index $k 1) (index $k 2)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* AD-375: the n2f ranges (cn5g-n2-front src/config/n2f_config.cpp :247/:248/:251 at 51f9ead);
       out of range, n2f exits with status 2, so the render refuses it first. */ -}}
{{- range $k := list (list "rcuProbe" 0 1 "N2F_RCU_PROBE") (list "probeVerify" 0 1 "N2F_PROBE_VERIFY") (list "imageHoldMaxMs" 100 5000 "N2F_IMAGE_HOLD_MAX_MS") -}}
{{- $raw := index $n (index $k 0) -}}
{{- if not (kindIs "invalid" $raw) -}}
{{- $v := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $v) (lt (int64 $v) (int64 (index $k 1))) (gt (int64 $v) (int64 (index $k 2))) -}}
{{- fail (printf "n2front.%s %v: a whole number %v-%v (%s; n2f does not start with a value out of range) (AD-375)" (index $k 0) $raw (index $k 1) (index $k 2) (index $k 3)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* AD-375: the image hold must stay below both uplink holds (cn5g-n2-front README,
       N2F_IMAGE_HOLD_MAX_MS; n2f_config.hpp image_hold_max_ms). n2f does not check it. Only
       with imageHoldMaxMs set, so a release that sets a short hold and no image hold renders
       as before. An empty hold is the n2f default 6000. */ -}}
{{- if not (kindIs "invalid" $n.imageHoldMaxMs) -}}
{{- $img := int64 (include "firecell-5gc.wholeNumber" $n.imageHoldMaxMs) -}}
{{- range $k := list "holdUnreachableMs" "holdNoSeatMs" -}}
{{- $raw := index $n $k -}}
{{- $h := 6000 -}}
{{- if eq $k "holdUnreachableMs" -}}
{{- /* the hold n2front.holdUnreachableMode renders (seatLease: TTL + G + 1 s) */ -}}
{{- with (include "firecell-5gc.n2frontHoldUnreachableMs" $) -}}{{- $h = int64 . -}}{{- end -}}
{{- else if not (kindIs "invalid" $raw) -}}{{- $h = int64 (include "firecell-5gc.wholeNumber" $raw) -}}{{- end -}}
{{- if ge $img $h -}}
{{- fail (printf "n2front.imageHoldMaxMs %d must be below n2front.%s (%d): a restarted front holds a restored gNB's seats for at most the image hold, and the uplink hold must outlast it (N2F_IMAGE_HOLD_MAX_MS) (AD-375)" $img $k $h) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $uid := include "firecell-5gc.wholeNumber" $n.runAsUser -}}
{{- if or (not $uid) (lt (int64 $uid) 1) -}}
{{- fail (printf "n2front.runAsUser %v: an integer of 1 or more, the UID and GID of the n2f container and the GID of sctp-holder, which runs as UID 0 and accepts only this UID on its socket (AD-152, AD-203)" $n.runAsUser) -}}
{{- end -}}
{{- $np := toString (($n.network | default dict).nadNamePrefix | default "n2-front-path") -}}
{{- if or (gt (len $np) 61) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $np)) -}}
{{- fail (printf "n2front.network.nadNamePrefix %q: a DNS-1123 label of at most 61 characters (the NADs are <prefix>-1 and <prefix>-2) (AD-152)" $np) -}}
{{- end -}}
{{- if not (has (toString (($n.network | default dict).mode | default "bridge")) (list "bridge" "private" "vepa" "passthru")) -}}
{{- fail (printf "n2front.network.mode %v: bridge, private, vepa or passthru (AD-152)" ($n.network).mode) -}}
{{- end -}}
{{- if not (semverCompare ">=1.28-0" .Capabilities.KubeVersion.Version) -}}
{{- fail (printf "n2front needs Kubernetes 1.28 or later (cluster %s): N2F_ENDPOINT_ID comes from the StatefulSet pod label apps.kubernetes.io/pod-index (AD-152)" .Capabilities.KubeVersion.Version) -}}
{{- end -}}
{{- $_ := include "firecell-5gc.amfSetIdDecimal" . -}}
{{- $_ := include "firecell-5gc.n2frontPlmn" . -}}
{{- /* N2-6c (accelleran/cn5g-n2-front#30, cd3b8bb): the compatibility address for
       single-TNLA gNBs, held by one front at a time under the role lease
       n2front.<site>.role-addr-0 (same owner and TTL as the endpoint lease). The holder
       adds it itself (netlink, no IPAM), so it must be addable on both pods' net1/net2.
       Rules from lane8 (5 Dec): 1-2 addr/prefix entries, one interface each; no wildcard
       and no address in both n2front.extAddrs and compat.addrs (the holder refuses both
       at start). With compat on, a v4-mapped IPv6 address (::ffff:a.b.c.d, or the hex
       form ::ffff:c0a8:1e9e in any zero spelling) is refused in both compat.addrs and
       extAddrs, as the holder does since accelleran/cn5g-n2-front#33 (rc-03 aabbd82e).
       N2F_UDSF_URI is always set for the holder, so the "needs the UDSF" rule cannot fail
       in this chart. FIXME(limitation): the duplicate checks compare the address text
       (lower case), so two spellings of one IPv6 address (2001:db8::1, 2001:0db8:0::1)
       pass the render. */ -}}
{{- $compat := $n.compat | default dict -}}
{{- $caddrs := $compat.addrs | default list -}}
{{- $cout := dict "on" false -}}
{{- if not (kindIs "slice" $caddrs) -}}
{{- fail "n2front.compat.addrs must be a list of 1-2 addr/prefix entries, or empty (N2-6c)" -}}
{{- end -}}
{{- if gt (len $caddrs) 0 -}}
{{- $cifs := $compat.ifaces | default list -}}
{{- if or (gt (len $caddrs) 2) (not (kindIs "slice" $cifs)) (ne (len $cifs) (len $caddrs)) -}}
{{- fail (printf "n2front.compat: 1-2 addrs and exactly one interface per address in compat.ifaces (got %d addrs, ifaces %v) (N2F_COMPAT_ADDRS, N2F_COMPAT_IFACES; N2-6c)" (len $caddrs) $compat.ifaces) -}}
{{- end -}}
{{- $paths := slice (list "net1" "net2") 0 (len $ifs) -}}
{{- range $i, $f := $cifs -}}
{{- if not (has (toString $f) $paths) -}}
{{- fail (printf "n2front.compat.ifaces[%d] %v: one of the front's N2 paths %s (n2front.network.masterInterfaces) (N2-6c)" $i $f (join ", " $paths)) -}}
{{- end -}}
{{- end -}}
{{- /* v4-mapped IPv6 (the first 80 bits zero, then ffff, then 32 bits), the hex forms;
       the dotted form already fails the address syntax check. */ -}}
{{- $v4mapped := "^((0{1,4}:){5}|(0{1,4}(:0{1,4}){0,3})?::((0{1,4}:){0,4}))ffff:[0-9a-f]{1,4}:[0-9a-f]{1,4}$" -}}
{{- range $e := $out -}}
{{- range $a := splitList "," $e -}}
{{- $ip := regexReplaceAll "/[0-9]{1,3}$" $a "" -}}
{{- if or (regexMatch "^0+\\.0+\\.0+\\.0+$" $ip) (regexMatch "^[0:]+$" $ip) -}}
{{- fail (printf "n2front.extAddrs: %s is a wildcard address; with n2front.compat the holder refuses wildcards (N2-6c)" $a) -}}
{{- end -}}
{{- if regexMatch $v4mapped (lower $ip) -}}
{{- fail (printf "n2front.extAddrs: %s is a v4-mapped IPv6 address; with n2front.compat the holder refuses it (accelleran/cn5g-n2-front#33; #2010 n1)" $a) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $cseen := dict -}}
{{- range $i, $a := $caddrs -}}
{{- $as := toString $a -}}
{{- $ip := regexReplaceAll "/[0-9]{1,3}$" $as "" -}}
{{- $pfx := trimPrefix "/" (regexFind "/[0-9]{1,3}$" $as) -}}
{{- $v4 := regexMatch "^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" $ip -}}
{{- $v6 := eq (include "firecell-5gc.ipv6Literal" $ip) "true" -}}
{{- if or (not (kindIs "string" $a)) (not $pfx) (not (or $v4 $v6)) (lt (atoi $pfx) 1) (gt (atoi $pfx) (ternary 32 128 $v4)) -}}
{{- fail (printf "n2front.compat.addrs[%d]: %v must be address/prefix, a numeric IPv4 (prefix 1-32) or IPv6 (prefix 1-128) address, for example 192.0.2.158/24; v4-mapped IPv6 (::ffff:a.b.c.d) is refused (N2-6c)" $i $a) -}}
{{- end -}}
{{- if or (regexMatch "^0+\\.0+\\.0+\\.0+$" $ip) (regexMatch "^[0:]+$" $ip) -}}
{{- fail (printf "n2front.compat.addrs[%d]: %s is a wildcard address (N2-6c)" $i $as) -}}
{{- end -}}
{{- if regexMatch $v4mapped (lower $ip) -}}
{{- fail (printf "n2front.compat.addrs[%d]: %s is a v4-mapped IPv6 address; the holder refuses it (accelleran/cn5g-n2-front#33; #2010 n1)" $i $as) -}}
{{- end -}}
{{- if hasKey $seen (lower $ip) -}}
{{- fail (printf "n2front.compat.addrs[%d]: %s is also in n2front.extAddrs (endpoint %v); the compatibility address must be its own (N2-6c)" $i $ip (get $seen (lower $ip))) -}}
{{- end -}}
{{- if hasKey $cseen (lower $ip) -}}
{{- fail (printf "n2front.compat.addrs[%d]: %s is listed twice (N2-6c)" $i $ip) -}}
{{- end -}}
{{- $_ := set $cseen (lower $ip) $i -}}
{{- end -}}
{{- /* G: the UDSF's UDSF_ADOPTION_GRACE_MS (the chart sets it on a Sentinel site), else
       the contract default 2000; the holder does not read G from the UDSF. */ -}}
{{- $ur := (.Values.udsf | default dict).redis | default dict -}}
{{- $g := 2000 -}}
{{- if or (eq (toString $ur.mode) "sentinel-sidecar") (eq (toString $ur.layout) "statefulset") -}}
{{- $g = int64 (dig "sentinel" "adoptionGraceMs" 2000 $ur) -}}
{{- end -}}
{{- /* AD-283 (lane12 #2010 L1): after the role-lease DELETE the holder serves until
       t + G_holder - 850, while a successor may take role-addr-0 at t + G_udsf. So a
       G_holder above the UDSF's G means two holders of the compatibility address at once,
       and below it a gap with no address. An explicit value must equal the G this chart
       gives its UDSF; it may differ only when the front dials another UDSF (udsf.host
       not this chart's UDSF Service), and then it is required. */ -}}
{{- $us := .Values.udsf | default dict -}}
{{- $svc := $us.serviceName | default "oai-udsf" -}}
{{- $uhost := toString ($us.host | default $svc) -}}
{{- $ownUdsf := regexMatch (printf "^%s(\\.%s(\\.svc(\\..+)?)?)?$" (regexQuoteMeta (lower $svc)) (regexQuoteMeta (lower .Values.global.namespace))) (lower $uhost) -}}
{{- $gSet := not (or (kindIs "invalid" $compat.adoptionGraceMs) (eq (toString $compat.adoptionGraceMs) "")) -}}
{{- if $gSet -}}
{{- $gv := include "firecell-5gc.wholeNumber" $compat.adoptionGraceMs -}}
{{- if or (not $gv) (lt (int64 $gv) 1) -}}
{{- fail (printf "n2front.compat.adoptionGraceMs %v: a whole number of milliseconds, the UDSF's UDSF_ADOPTION_GRACE_MS (N2F_UDSF_ADOPTION_GRACE_MS; N2-6c)" $compat.adoptionGraceMs) -}}
{{- end -}}
{{- if and $ownUdsf (ne (int64 $gv) (int64 $g)) -}}
{{- fail (printf "n2front.compat.adoptionGraceMs %v: this chart's UDSF uses an adoption grace of %d ms, and the holder's value must be the same: above it two fronts hold the compatibility address at once, below it no front does for a while. Leave it empty (AD-283)" $compat.adoptionGraceMs (int64 $g)) -}}
{{- end -}}
{{- $g = int64 $gv -}}
{{- else if not $ownUdsf -}}
{{- fail (printf "n2front.compat with udsf.host %q (not this chart's UDSF Service %s): set n2front.compat.adoptionGraceMs to that UDSF's UDSF_ADOPTION_GRACE_MS; the holder cannot read it (AD-283)" $uhost $svc) -}}
{{- end -}}
{{- /* SIGTERM: role-lease DELETE (one RPC), the compat address served until G - margin
       (margin >= 850 ms), then the endpoint shutdown (one more RPC). rpc =
       min(N2F_UDSF_RPC_TIMEOUT_MS, max(500, TTL / 6)) with the holder defaults 500 ms and
       3 s. Needed: ceil((G - 850 + 2 rpc) / 1000) + 1 s within the pod's grace period,
       the Kubernetes default 30 s (lane8, 5 Dec). */ -}}
{{- $ttlMs := mul (int64 (include "firecell-5gc.wholeNumber" ($n.endpointLeaseTtlS | default 3) | default "3")) 1000 -}}
{{- $rpcSet := int64 (include "firecell-5gc.wholeNumber" ($n.udsfRpcTimeoutMs | default 500) | default "500") -}}
{{- $rpc := min $rpcSet (max 500 (div $ttlMs 6)) -}}
{{- $need := add (div (add (sub (add $g (mul 2 $rpc)) 850) 999) 1000) 1 -}}
{{- if gt $need 30 -}}
{{- fail (printf "n2front.compat: the holder's SIGTERM path needs %d s (adoption grace %d ms - 850 + 2 x UDSF RPC %d ms, + 1 s) and the n2-front pods keep the Kubernetes default grace period of 30 s: lower n2front.compat.adoptionGraceMs or n2front.udsfRpcTimeoutMs (N2-6c)" $need $g $rpc) -}}
{{- end -}}
{{- $cout = dict "on" true "addrs" (join "," $caddrs) "ifaces" (join "," $cifs) "graceMs" $g -}}
{{- end }}
{{- /* LIM-164 (accelleran/cn5g-n2-front#67): n2front.compat.takeoverAbort, true or false
       only (unset or null: false); true needs n2front.compat.addrs. The holder then records
       its compat associations in the UDSF and the next role holder ABORTs them. NET_RAW is
       already granted with compat on (announcements); nothing more is added. */ -}}
{{- $ta := toString (dig "takeoverAbort" false $compat | default false) -}}
{{- if not (has $ta (list "true" "false")) -}}
{{- fail (printf "n2front.compat.takeoverAbort: %q, want true or false (N2F_COMPAT_TAKEOVER_ABORT, LIM-164)" $ta) -}}
{{- end -}}
{{- if and (eq $ta "true") (not $cout.on) -}}
{{- fail "n2front.compat.takeoverAbort: true needs n2front.compat.addrs (N2F_COMPAT_TAKEOVER_ABORT, LIM-164)" -}}
{{- end -}}
{{- $_ := set $cout "takeoverAbort" (eq $ta "true") -}}
{{- /* N2-10a (accelleran/cn5g-n2-front#34): n2front.mns.enabled is N2F_MNS (1 or 0). Unset: on,
       the image default. */ -}}
{{- $mns := $n.mns | default dict -}}
{{- $mnsOn := true -}}
{{- if hasKey $mns "enabled" -}}
{{- if not (has (toString $mns.enabled) (list "true" "false")) -}}
{{- fail (printf "n2front.mns.enabled %v: true or false (N2F_MNS, N2-10)" $mns.enabled) -}}
{{- end -}}
{{- $mnsOn = eq (toString $mns.enabled) "true" -}}
{{- end -}}
{{- /* LIM-124: n2front.seatWatch (true or false; absent: off, nothing rendered). On: the n2f
       logic gets N2F_SEAT_UDSF_URI (the holder's UDSF) and polls the AMF seat leases
       (cn5g-n2-front seat_watch.hpp), so the UEs of a seat whose lease is not held go to the
       adopter seat. Off: the logic has no lease view and every seat counts as live. */ -}}
{{- $seatWatch := false -}}
{{- if not (kindIs "invalid" $n.seatWatch) -}}
{{- if not (has (toString $n.seatWatch) (list "true" "false")) -}}
{{- fail (printf "n2front.seatWatch %v: true or false (N2F_SEAT_UDSF_URI on n2f, LIM-124)" $n.seatWatch) -}}
{{- end -}}
{{- $seatWatch = eq (toString $n.seatWatch) "true" -}}
{{- end -}}
{{- /* LIM-265 R1/R3b (D-88): n2front.seatRevokedIsLost (true or false; absent: nothing
       rendered). N2F_SEAT_REVOKED_LOST on n2f: a revoked seat lease counts as lost and the
       seat's downlink N2 is dropped. It reads the seat lease view, so it needs seatWatch. */ -}}
{{- if not (kindIs "invalid" $n.seatRevokedIsLost) -}}
{{- if not (has (toString $n.seatRevokedIsLost) (list "true" "false")) -}}
{{- fail (printf "n2front.seatRevokedIsLost %v: true or false (N2F_SEAT_REVOKED_LOST on n2f, LIM-265)" $n.seatRevokedIsLost) -}}
{{- end -}}
{{- if and (eq (toString $n.seatRevokedIsLost) "true") (not $seatWatch) -}}
{{- fail "n2front.seatRevokedIsLost true needs n2front.seatWatch true: the front learns a seat is revoked from the seat lease view (LIM-265 R1)" -}}
{{- end -}}
{{- end -}}
{{- /* LIM-126: n2front.internalBind (podIp or off; absent: off, nothing rendered). podIp: the
       n2f logic gets N2F_INTERNAL_LOCAL_ADDRS=$(POD_IP), so each internal association to a seat
       is bound to the pod address and its INIT lists no Multus or gNB-facing address
       (cn5g-n2-front n2f_config.hpp). Off: unbound, the INIT lists every pod address. */ -}}
{{- $internalBind := "off" -}}
{{- if not (kindIs "invalid" $n.internalBind) -}}
{{- /* An unquoted off is the YAML boolean false: both mean off. */ -}}
{{- if not (has (toString $n.internalBind) (list "podIp" "off" "false")) -}}
{{- fail (printf "n2front.internalBind %v: podIp or off (N2F_INTERNAL_LOCAL_ADDRS on n2f, LIM-126)" $n.internalBind) -}}
{{- end -}}
{{- if eq (toString $n.internalBind) "podIp" -}}
{{- $internalBind = "podIp" -}}
{{- end -}}
{{- end -}}
{{- /* N2 multi-TNLA (cn5g-n2-front docs/MULTI-TNLA.md §4; src/config/n2f_config.cpp
       load_tnla()): n2front.tnla.mode single (default, nothing rendered, today's single
       TNLA) or multi. multi: N2F_TNLA_PEERS = every endpoint as {ordinal}={first extAddrs
       address}, one list for every pod (n2f drops its own entry). */ -}}
{{- $tn := $n.tnla | default dict -}}
{{- $tmode := toString ($tn.mode | default "single") -}}
{{- $tout := dict "mode" "single" -}}
{{- if eq $tmode "multi" -}}
{{- if lt (int64 $replicas) 2 -}}
{{- fail (printf "n2front.tnla.mode multi needs at least 2 front endpoints (n2front.replicas %v): the gNB gets the other endpoints as further TNLAs" $n.replicas) -}}
{{- end -}}
{{- if gt (int64 $replicas) 32 -}}
{{- fail (printf "n2front.tnla.mode multi: at most 32 front endpoints (n2front.replicas %v; 32 TNL associations per AMF, TS 38.413 §9.2.6.7)" $n.replicas) -}}
{{- end -}}
{{- if ne (toString ($n.extPort | default 38412)) "38412" -}}
{{- fail (printf "n2front.tnla.mode multi needs n2front.extPort 38412 (%v): the AMF TNL Association Address carries no port" $n.extPort) -}}
{{- end -}}
{{- /* LIM-247: the logic gets the holder's UDSF as N2F_UDSF_* in multi mode (the endpoint lease
       poll of the TNLA view); in n2f that also starts the seat lease poll unless
       N2F_SEAT_UDSF_URI is set, so multi needs the seat watch on. */ -}}
{{- if not $seatWatch -}}
{{- fail "n2front.tnla.mode multi needs n2front.seatWatch true (LIM-247): n2f gets the holder's UDSF as N2F_UDSF_* for the endpoint lease poll of the TNLA view, and without N2F_SEAT_UDSF_URI that would also start its seat lease poll" -}}
{{- end -}}
{{- if and (not (kindIs "invalid" $n.rcuProbe)) (eq (toString $n.rcuProbe) "0") -}}
{{- fail "n2front.tnla.mode multi needs the RCU probe (n2front.rcuProbe 1 or empty): an endpoint binds a TNLA the gNB adds towards it only by joining its seats with the probe (MULTI-TNLA §5.3)" -}}
{{- end -}}
{{- $peers := list -}}
{{- range $i, $e := $ext -}}
{{- $ip := regexReplaceAll "/[0-9]{1,3}$" (toString (index $e 0)) "" -}}
{{- /* IPv4 0.0.0.0, or IPv6 in any spelling of :: (only 0 and :) */ -}}
{{- if or (eq $ip "0.0.0.0") (and (contains ":" $ip) (eq (regexReplaceAll "[0:]" $ip "") "")) -}}
{{- fail (printf "n2front.tnla.mode multi: n2front.extAddrs[%d] %s is a wildcard address and cannot be advertised to a gNB" $i $ip) -}}
{{- end -}}
{{- $peers = append $peers (printf "%d=%s" $i $ip) -}}
{{- end -}}
{{- $tout = dict "mode" "multi" "peers" (join "," $peers) -}}
{{- range $k := list (list "weight" 1 255 "N2F_TNLA_WEIGHT") (list "retryMs" 1000 600000 "N2F_TNLA_RETRY_MS") (list "removeMinGapMs" 1000 60000 "N2F_TNLA_REMOVE_MIN_GAP_MS") (list "quietRereadMs" 1000 600000 "N2F_TNLA_QUIET_REREAD_MS") (list "relinquishGraceMs" 10000 3600000 "N2F_TNLA_RELINQUISH_GRACE_MS") -}}
{{- $raw := index $tn (index $k 0) -}}
{{- if not (kindIs "invalid" $raw) -}}
{{- $v := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $v) (lt (int64 $v) (int64 (index $k 1))) (gt (int64 $v) (int64 (index $k 2))) -}}
{{- fail (printf "n2front.tnla.%s %v: a whole number %v-%v (%s)" (index $k 0) $raw (index $k 1) (index $k 2) (index $k 3)) -}}
{{- end -}}
{{- $_ := set $tout (index $k 0) $v -}}
{{- end -}}
{{- end -}}
{{- /* LIM-268 D3: N2F_TNLA_RELINQUISH, whether an endpoint releases (writerReleased) the NG-C
       record it wrote of a gNB it holds no association of (cn5g-n2-front#75). A boolean;
       unset: not rendered, the n2f default off. Turn it on only once every front image
       reads writerReleased (readers first). */ -}}
{{- if not (kindIs "invalid" $tn.relinquish) -}}
{{- if not (kindIs "bool" $tn.relinquish) -}}
{{- fail (printf "n2front.tnla.relinquish %v: true or false, unquoted (N2F_TNLA_RELINQUISH)" $tn.relinquish) -}}
{{- end -}}
{{- $_ := set $tout "relinquish" (ternary "1" "0" $tn.relinquish) -}}
{{- end -}}
{{- /* LIM-259: N2F_TNLA_REMOVE_LOST, what an endpoint tells its gNBs about a peer whose
       endpoint lease lapsed (cn5g-n2-front#73): off, remove or weight0. Unset: not rendered,
       the n2f default off. */ -}}
{{- if not (kindIs "invalid" $tn.removeLost) -}}
{{- $rl := $tn.removeLost -}}
{{- /* An unquoted off is a YAML 1.1 boolean false: taken as off; true is refused. */ -}}
{{- if kindIs "bool" $rl -}}
{{- if $rl -}}
{{- fail "n2front.tnla.removeLost true: off, remove or weight0 (N2F_TNLA_REMOVE_LOST); quote the value" -}}
{{- end -}}
{{- $rl = "off" -}}
{{- end -}}
{{- $rl = toString $rl -}}
{{- if not (has $rl (list "off" "remove" "weight0")) -}}
{{- fail (printf "n2front.tnla.removeLost %v: off, remove or weight0 (N2F_TNLA_REMOVE_LOST)" $tn.removeLost) -}}
{{- end -}}
{{- $_ := set $tout "removeLost" $rl -}}
{{- end -}}
{{- /* N2F_TNLA_GNBS (B-0a): the gNBs the peers are advertised to, as the front names an NG-C
       instance (n2f node_id_text: "<PLMN hex>-<gNB ID hex, 8 digits>[-<bits>]" or "x-<hex>").
       Empty or unset: not rendered, every gNB. */ -}}
{{- if not (kindIs "invalid" $tn.gnbs) -}}
{{- if not (kindIs "slice" $tn.gnbs) -}}
{{- fail (printf "n2front.tnla.gnbs %v: a list of gNBs as the front names them, e.g. [\"99f999-00000001-22\"] (N2F_TNLA_GNBS)" $tn.gnbs) -}}
{{- end -}}
{{- $gl := list -}}
{{- range $i, $x := $tn.gnbs -}}
{{- $g := lower (trim (toString $x)) -}}
{{- if not (regexMatch "^[0-9a-fx-]{1,128}$" $g) -}}
{{- fail (printf "n2front.tnla.gnbs[%d] %q: a gNB as the front names it, [0-9a-fx-]{1,128}, e.g. 99f999-00000001-22 (N2F_TNLA_GNBS)" $i (toString $x)) -}}
{{- end -}}
{{- if has $g $gl -}}
{{- fail (printf "n2front.tnla.gnbs: %s given twice" $g) -}}
{{- end -}}
{{- $gl = append $gl $g -}}
{{- end -}}
{{- if gt (len $gl) 1024 -}}
{{- fail (printf "n2front.tnla.gnbs: %d gNBs, at most 1024 (N2F_TNLA_GNBS)" (len $gl)) -}}
{{- end -}}
{{- if $gl -}}
{{- $_ := set $tout "gnbs" (join "," $gl) -}}
{{- end -}}
{{- end -}}
{{- else if ne $tmode "single" -}}
{{- fail (printf "n2front.tnla.mode %q: single or multi (N2F_TNLA_MODE)" $tmode) -}}
{{- end -}}
extAddrs: {{ toJson $out }}
compat: {{ toJson $cout }}
site: {{ toJson $site }}
mnsOn: {{ $mnsOn }}
seatWatch: {{ $seatWatch }}
internalBind: {{ $internalBind | quote }}
tnla: {{ toJson $tout }}
{{- end -}}

{{/*
AD-152: the StatefulSets the NMS may restart, stop, start and scale (lifecycle Role):
the per-seat AMF StatefulSet and the N2 front. A JSON list, empty when neither renders.
*/}}
{{- define "firecell-5gc.nmsLifecycleStatefulSets" -}}
{{- $l := list -}}
{{- if and .Values.amf.enabled (include "firecell-5gc.amfAaWorkload" .) -}}
{{- $l = append $l ((.Values.amf.activeActive).statefulSetName | default "oai-amf-aa") -}}
{{- end -}}
{{- if include "firecell-5gc.n2frontOn" . -}}
{{- $l = append $l "n2-front" -}}
{{- end -}}
{{- if include "firecell-5gc.smfAaWorkload" . -}}
{{- $l = append $l ((.Values.smf.activeActive).statefulSetName | default "oai-smf-aa") -}}
{{- end -}}
{{- toJson $l -}}
{{- end -}}

{{/*
"true" when the AMF gets its own NetworkPolicy amf-mns (AD-199-upd2, the AMF counterpart of
AD-138's smf-mns) and cp-isolation leaves the AMF out: network policies on and the AMF on,
both the per-seat AMF and the single-AMF Deployment (both carry app: oai-amf). The AMF serves
its MnS on 9091 (oai::fcaps::kDefaultManagementPort, cn5g-amf src/oai-amf/main.cpp), and that port is open only to the NMS backends.
*/}}
{{- define "firecell-5gc.amfMnsPolicyOn" -}}
{{- if and .Values.networkPolicies.enabled .Values.amf.enabled -}}true{{- end -}}
{{- end -}}

{{/*
The other control-plane NFs that serve an FCAPS MnS and get their own NetworkPolicy
<key>-mns (templates/network-policies/nf-mns.yaml), the counterpart of smf-mns and amf-mns:
network policies on and the NF on. A JSON list of {key, app, port}; cp-isolation leaves these
apps out. An FCAPS-built image serves the MnS on the pod
IP even with <nf>.fcaps.enabled false (the FIXME at <nf>.fcaps in values.yaml), so the policy does not depend
on fcaps.enabled. The port is always 9091: each of these NFs listens on the fixed
oai::fcaps::kDefaultManagementPort (the UDSF on fcaps.DefaultManagementPort) and reads no port from
the chart; nf-mns.yaml refuses another <nf>.fcaps.mnsPort. Not here: the SMF and the AMF
(their own policies), the NSSF (no MnS), and the UPF (outside these policies).
*/}}
{{- define "firecell-5gc.nfMnsPolicyNfs" -}}
{{- $v := .Values -}}
{{- $out := list -}}
{{- if $v.networkPolicies.enabled -}}
{{- /* The UDSF Deployment's app label is udsf.serviceName (templates/udsf/deployment.yaml). */ -}}
{{- $udsfApp := (($v.udsf | default dict).serviceName | default "") -}}
{{- range $nf := list (list "ausf" "oai-ausf") (list "udm" "oai-udm") (list "udr" "oai-udr") (list "pcf" "oai-pcf") (list "nrf" "oai-nrf") (list "eir" "oai-eir") (list "nef" "oai-nef") (list "udsf" $udsfApp) -}}
{{- $key := index $nf 0 -}}
{{- $cfg := index $v $key | default dict -}}
{{- if and $cfg.enabled (not $cfg.hostNetwork) -}}
{{- if not (index $nf 1) -}}
{{- fail (printf "%s.serviceName must not be empty: it is the app label of the %s Deployment and the selector of its %s-mns NetworkPolicy" $key (upper $key) $key) -}}
{{- end -}}
{{- $out = append $out (dict "key" $key "app" (index $nf 1) "port" 9091) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson $out -}}
{{- end -}}

{{/*
D-81 (S-N4-2): smf.activeActive.n4Seat, a fixed N4 address per SMF seat on a Multus macvlan
net1 (bridge, IPAM none). Seat k (hostname <statefulSetName>-<k>) owns n4Seat.addrs[k]. The
SMF adds it (after a duplicate probe, then gARPs) only while it holds its seat lease, adds a
/32 route on net1 to each n4Seat.upfPeers entry, and binds PFCP to it: the address is the
seat's PFCP source and CP F-SEID. The PFCP Node ID stays the seat FQDN (seat mode refuses an
IP Node ID); for an FQDN Node ID the UPF takes the peer address from the Association Setup
source, which is this address, so peer address = CP F-SEID holds. N4 on net1 bypasses Cilium,
so no masquerade change is needed (replaces AD-223 (a), the galaxy setting). The SMF keeps
nfs.smf.n4.interface_name (smf.n4Interface) on eth0: it reads that address at start, before
the lease, and switches to the seat address after the lease. The SMF writes its address
deadline (CLOCK_BOOTTIME ms: the earlier of its serve deadline and last renew SENT + TTL -
dropBeforeTtlMs; before the add, 0 at start; one decimal line, temp file + rename, a missing
or unparsable file counts as expired)
to SMF_AA_N4_HB_FILE; the n4-addr-guard sidecar removes the address once that deadline has
passed, also when the SMF process hangs, so an isolated seat has no address left when its
lease could be taken over (D-81 gate 1). The send time keeps the deadline conservative (the
UDSF's expiry is at least send + TTL). The adopting seat never takes this address: it keeps its
own and moves the sessions' CP F-SEID to it, so the bound protects a replacement pod of this seat
on another node (the duplicate probe covers that too).
"true" when on, "" when n4Seat.addrs is unset or empty. Fails on a bad value. Context: root.
Contract with cn5g-smf (S-N4-1): SMF_AA_N4_ADDRS, SMF_AA_N4_IFACE, SMF_AA_N4_UPF_PEERS,
SMF_AA_N4_GARP_COUNT, SMF_AA_N4_PROBE_COUNT, SMF_AA_N4_DROP_BEFORE_TTL_MS, SMF_AA_N4_HB_FILE.
Addresses are /32 on purpose: a connected /24 on net1 would also cover the node IPs in the
N4 subnet, and a macvlan child cannot reach its parent host, so kubelet probe replies to the
node IP would be lost.
FIXME(SMF-N4-SEAT-ADDR): net1 bypasses Cilium NetworkPolicy, as the AMF N2D-1 net1; the
address of a seat isolated with its node stays until its deadline (harmless: the StatefulSet
keeps that seat's pod, nobody else uses the address); a force-delete is covered by the
duplicate probe of the replacement.
FIXME(SMF-N4-SEAT-ADDR): the guard script repeats n2-addr-guard (firecell-5gc.amfN2Guard);
one shared helper is a follow-up.
*/}}
{{- define "firecell-5gc.smfN4Seat" -}}
{{- $aa := .Values.smf.activeActive | default dict -}}
{{- $s := $aa.n4Seat | default dict -}}
{{- $addrs := $s.addrs | default list -}}
{{- if and .Values.smf.enabled (not (empty $addrs)) -}}
{{- if not $aa.enabled -}}
{{- fail "smf.activeActive.n4Seat.addrs needs smf.activeActive.enabled: the per-seat N4 address is held under the SMF seat lease (D-81)" -}}
{{- end -}}
{{- if not (kindIs "slice" $addrs) -}}
{{- fail (printf "smf.activeActive.n4Seat.addrs must be a list of IPv4 /32 addresses, one per seat (D-81), got %v" $addrs) -}}
{{- end -}}
{{- $ip32 := "^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}/32$" -}}
{{- $seen := dict -}}
{{- range $addrs -}}
{{- if not (regexMatch $ip32 (toString .)) -}}
{{- fail (printf "smf.activeActive.n4Seat.addrs: %q is not an IPv4 address with /32 (a.b.c.d/32, octets without leading zeros); the seat gets no connected route on net1 (D-81)" (toString .)) -}}
{{- end -}}
{{- if hasKey $seen (toString .) -}}
{{- fail (printf "smf.activeActive.n4Seat.addrs: %q is listed twice; every seat needs its own N4 address (D-81)" (toString .)) -}}
{{- end -}}
{{- $_ := set $seen (toString .) true -}}
{{- end -}}
{{- $n := include "firecell-5gc.wholeNumber" $aa.replicas -}}
{{- if ne (len $addrs) (atoi (toString $n)) -}}
{{- fail (printf "smf.activeActive.n4Seat.addrs has %d entries for smf.activeActive.replicas %v: one N4 address per seat, seat k takes entry k (D-81)" (len $addrs) $aa.replicas) -}}
{{- end -}}
{{- $peers := $s.upfPeers | default list -}}
{{- if or (not (kindIs "slice" $peers)) (empty $peers) -}}
{{- fail "smf.activeActive.n4Seat.upfPeers: a non-empty list of the UPF N4 addresses as a.b.c.d/32; the SMF routes only these via net1 (D-81)" -}}
{{- end -}}
{{- range $peers -}}
{{- if not (regexMatch $ip32 (toString .)) -}}
{{- fail (printf "smf.activeActive.n4Seat.upfPeers: %q is not an IPv4 address with /32 (a.b.c.d/32) (D-81)" (toString .)) -}}
{{- end -}}
{{- if hasKey $seen (toString .) -}}
{{- fail (printf "smf.activeActive.n4Seat: %q is both a seat address and a UPF peer (D-81)" (toString .)) -}}
{{- end -}}
{{- end -}}
{{- /* COND-28: PFCP is bound to the seat address, and only upfPeers are routed via
     net1. A UPF the SMF config names by an IPv4 address (upfs[].host) that is not a peer
     gets N4 via eth0 with the seat address as source: dropped or masqueraded, and the SMF
     only warns at start. The host is computed as in _oai-basic-nrf-config.tpl upfs[];
     an FQDN host cannot be checked here. */ -}}
{{- $peerIps := dict -}}
{{- range $peers -}}{{- $_ := set $peerIps (trimSuffix "/32" (toString .)) true -}}{{- end -}}
{{- $ipv4 := "^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}$" -}}
{{- $root := . -}}
{{- $hosts := list -}}
{{- if .Values.upf.instances -}}
{{- range .Values.upf.instances -}}
{{- if dig "inSmfPool" true . -}}
{{- if and $root.Values.upf.enabled (include "firecell-5gc.upfHaOn" (dict "ctx" $root "inst" .)) -}}
{{- $hosts = append $hosts (get (get . "ha" | default dict) "pfcpNodeId" | default "" | toString | trim) -}}
{{- else -}}
{{- $hosts = append $hosts (.pfcpHost | default .hostPfcpIP | default "" | toString) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $hosts = append $hosts (include "firecell-5gc.upfPfcpHost" .Values) -}}
{{- end -}}
{{- range $hosts -}}
{{- if and (regexMatch $ipv4 .) (not (hasKey $peerIps .)) -}}
{{- fail (printf "smf.activeActive.n4Seat.upfPeers: the SMF config names the UPF %s (upfs[].host) but upfPeers has no %s/32: PFCP from the seat address would leave via eth0 and be dropped (COND-28, D-81)" . .) -}}
{{- end -}}
{{- end -}}
{{- if not $s.masterInterface -}}
{{- fail "smf.activeActive.n4Seat.masterInterface: the parent NIC of net1, the NIC of the UPF members' N4 host macvlans (the same name on every node that can run a seat) (D-81)" -}}
{{- end -}}
{{- if not (regexMatch "^[A-Za-z0-9_.@-]{1,15}$" ($s.masterInterface | toString)) -}}
{{- fail (printf "smf.activeActive.n4Seat.masterInterface %q is not a Linux interface name (1-15 characters: letters, digits, . _ @ -)" ($s.masterInterface | toString)) -}}
{{- end -}}
{{- $nad := toString ($s.nadName | default "smf-n4-seat") -}}
{{- if or (gt (len $nad) 63) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $nad)) -}}
{{- fail (printf "smf.activeActive.n4Seat.nadName %q must be a DNS-1123 label (lower-case letters, digits and -, at most 63)" $nad) -}}
{{- end -}}
{{- range $k := list "garpCount" "probeCount" -}}
{{- $v := include "firecell-5gc.wholeNumber" (index $s $k | default 2) -}}
{{- if or (not $v) (lt (atoi $v) 1) (gt (atoi $v) 10) -}}
{{- fail (printf "smf.activeActive.n4Seat.%s must be a whole number from 1 to 10 (D-81)" $k) -}}
{{- end -}}
{{- end -}}
{{- $iv := include "firecell-5gc.wholeNumber" (dig "guard" "intervalMs" 250 $s) -}}
{{- if or (not $iv) (lt (atoi $iv) 50) (gt (atoi $iv) 1000) -}}
{{- fail "smf.activeActive.n4Seat.guard.intervalMs must be a whole number from 50 to 1000: the guard removes the address at most this long after the deadline the SMF writes" -}}
{{- end -}}
{{- $ttlMs := 15000 -}}
{{- if not (kindIs "invalid" $aa.leaseTtlSeconds) -}}
{{- $ttlMs = mul (atoi (toString (include "firecell-5gc.wholeNumber" $aa.leaseTtlSeconds))) 1000 -}}
{{- end -}}
{{- $drop := include "firecell-5gc.wholeNumber" ($s.dropBeforeTtlMs | default 2000) -}}
{{- if or (not $drop) (le (atoi $drop) (atoi $iv)) (ge (atoi $drop) (int $ttlMs)) -}}
{{- fail (printf "smf.activeActive.n4Seat.dropBeforeTtlMs %v: a whole number of ms above guard.intervalMs (%s) and below the seat lease TTL (%d ms), so the address is gone before the lease can be taken over (D-81 gate 1)" ($s.dropBeforeTtlMs | default 2000) $iv (int $ttlMs)) -}}
{{- end -}}
{{- /* S-N4-1 start check, mirrored so a refused start fails the render instead: the SMF
       refuses to start when TTL - max(350 + rpc, drop) < TTL / 3 + rpc + 250, with
       rpc = min(HTTP request timeout, max(500, TTL / 6)) (all ms, integer division):
       a deadline any tighter would drop the address between two healthy renews (the
       renew runs every TTL / 3 and one renew RPC can take rpc). Only drop can break
       it: with TTL 3-15 s, TTL - 350 - rpc always leaves room (TTL / 3 - 600 >= 400 ms). */ -}}
{{- $rpcSet := int64 (.Values.coreConfig.httpRequestTimeoutMs | default 3000) -}}
{{- $rpc := min $rpcSet (max 500 (div (int64 $ttlMs) 6)) -}}
{{- $renewNeed := add (div (int64 $ttlMs) 3) $rpc 250 -}}
{{- $hold := sub (int64 $ttlMs) (max (add 350 $rpc) (int64 (atoi $drop))) -}}
{{- if lt $hold $renewNeed -}}
{{- fail (printf "smf.activeActive.n4Seat.dropBeforeTtlMs %s with the seat lease TTL %d ms: the SMF refuses to start (TTL - max(350 + rpc, drop) = %d ms is below TTL / 3 + rpc + 250 = %d ms, rpc = %d ms); use at most %d ms, or a longer smf.activeActive.leaseTtlSeconds" $drop (int $ttlMs) $hold $renewNeed $rpc (sub (int64 $ttlMs) $renewNeed)) -}}
{{- end -}}
{{- if eq (toString (.Values.smf.n4Interface | default "eth0")) "net1" -}}
{{- fail "smf.activeActive.n4Seat with smf.n4Interface net1: the SMF reads the address of nfs.smf.n4.interface_name at start, before its seat lease, and net1 has none then; keep smf.n4Interface on the pod interface (eth0), the SMF moves its N4 to the seat address after the lease (D-81)" -}}
{{- end -}}
{{- if and .Values.smf.multus.enabled .Values.smf.n4IP -}}
{{- fail "smf.activeActive.n4Seat with the Multus static N4 address (smf.multus.enabled + smf.n4IP): use one of them; n4Seat gives every seat its own address (D-81)" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
D-81 (S-N4-2): in-memory emptyDir for the SMF seat's N4 address deadline file
(SMF_AA_N4_HB_FILE=/run/n4-hb/deadline), written by the SMF and read by n4-addr-guard.
*/}}
{{- define "firecell-5gc.smfN4HbVolume" -}}
- name: n4-hb
  emptyDir:
    medium: Memory
    sizeLimit: 1Mi
{{- end -}}

{{/*
D-81 (S-N4-2): guard sidecar n4-addr-guard of an SMF seat with smf.activeActive.n4Seat. The
same loop as n2-addr-guard (firecell-5gc.amfN2Guard, whose notes apply): every
n4Seat.guard.intervalMs it compares the boot-time clock with the deadline the SMF writes to
SMF_AA_N4_HB_FILE (one line, CLOCK_BOOTTIME ms, temp file + rename, 0 at start, written before
the add); once it has passed (re-read once) it removes this seat's address from net1. It
never adds it. The seat is the number after the last "-" of the pod name (POD_NAME, downward
API), the SMF's hostname in a StatefulSet; a name without one, or a seat without an entry, makes the guard exit 1: a crash loop,
and the pod is NotReady because a container is not running (the guard has no probe of its own).
*/}}
{{- define "firecell-5gc.smfN4Guard" -}}
{{- $s := .Values.smf.activeActive.n4Seat -}}
{{- $g := $s.guard | default dict -}}
{{- $iv := atoi (include "firecell-5gc.wholeNumber" ($g.intervalMs | default 250)) -}}
- name: n4-addr-guard
  image: {{ $g.image | default .Values.global.busyboxImage | default (printf "%s/busybox:stable" .Values.global.imageRegistry) }}
  imagePullPolicy: {{ .Values.global.imagePullPolicy }}
  env:
    # The seat number comes from the pod name <statefulSetName>-<k> (the downward API, not
    # $HOSTNAME, which the runtime need not set in this container); the SMF reads the same k
    # from its hostname, which equals the pod name in a StatefulSet.
    - name: POD_NAME
      valueFrom:
        fieldRef:
          fieldPath: metadata.name
    - name: SMF_AA_N4_ADDRS
      value: {{ join "," $s.addrs | quote }}
    - name: SMF_AA_N4_IFACE
      value: net1
    - name: SMF_AA_N4_HB_FILE
      value: /run/n4-hb/deadline
    - name: N4_GUARD_SLEEP
      value: {{ printf "%d.%03d" (div $iv 1000) (mod $iv 1000) | quote }}
  # NET_ADMIN only: the guard only deletes an address (no probe, no gARP).
  securityContext:
    capabilities:
      drop: [ALL]
      add: [NET_ADMIN]
  command:
    - /bin/sh
    - -c
    - |
      # n4-addr-guard (D-81, S-N4-2): removes this seat's N4 address from net1 once the
      # SMF's address deadline has passed. It never adds it.
      # No set -e: a failed grep or ip must not end the loop.
      set -u
      _seat="${POD_NAME##*-}"
      case "${_seat}" in ''|*[!0-9]*)
        echo "n4-addr-guard: no seat number in pod name ${POD_NAME}; exit 1"; exit 1 ;;
      esac
      _cidr=""; _i=0
      _old_ifs=$IFS; IFS=,
      for _a in ${SMF_AA_N4_ADDRS}; do
        [ "${_i}" = "${_seat}" ] && _cidr="${_a}"
        _i=$((_i + 1))
      done
      IFS=$_old_ifs
      if [ -z "${_cidr}" ]; then
        echo "n4-addr-guard: seat ${_seat} has no entry in SMF_AA_N4_ADDRS; exit 1"; exit 1
      fi
      ADDR="${_cidr%%/*}"
      # SIGTERM does not stop the guard while the address is still on net1: a hung SMF
      # keeps it until the deadline, and the guard must remove it then. A healthy SMF
      # removes it on its own SIGTERM, so the guard exits on its next tick.
      # LIM-233: no read builtin in this script. In busybox 1.38 ash, once the TERM
      # trap has run, read (here from /proc/uptime) never returns: the shell spins
      # in it, the exit check below is never reached and the pod waits for the
      # SIGKILL at the end of terminationGracePeriodSeconds. $(cat) and $(head)
      # are not affected.
      _term=0
      trap '_term=1; echo "n4-addr-guard: SIGTERM, exit once ${_cidr} is off ${SMF_AA_N4_IFACE}"' TERM
      trap 'exit 0' INT
      has_addr() {
        _line=$(ip -4 addr show dev "${SMF_AA_N4_IFACE}" 2>/dev/null | grep -F "inet ${ADDR}/")
        [ -n "${_line}" ] || return 1
        _cur=${_line#*inet }
        _cur=${_cur%% *}
        return 0
      }
      _int=0; _now=0; _dl=0
      to_int() {
        _int=$1
        case "${_int}" in ''|*[!0-9]*) _int=0 ;; esac
        [ "${#_int}" -le 18 ] || _int=0
        while [ "${#_int}" -gt 1 ] && [ "${_int#0}" != "${_int}" ]; do _int=${_int#0}; done
      }
      now_ms() {
        _up=$(cat /proc/uptime 2>/dev/null)
        _up=${_up%% *}
        _f=0
        case "${_up}" in *.*) _f=${_up#*.} ;; esac
        _f="${_f}000"; _f=${_f%"${_f#???}"}
        to_int "${_up%%.*}"; _sec=${_int}
        to_int "${_f}"
        _now=$(( _sec * 1000 + _int ))
      }
      read_deadline() {
        _raw=""
        [ -r "${SMF_AA_N4_HB_FILE}" ] && _raw=$(head -n 1 "${SMF_AA_N4_HB_FILE}" 2>/dev/null)
        to_int "${_raw}"
        _dl=${_int}
        # More than 60 s ahead is not a lease deadline (TTL at most 15 s): fail closed.
        if [ "$(( _dl > _now + 60000 ))" = 1 ]; then
          echo "n4-addr-guard: deadline_ms=${_dl} is more than 60000 ms after now_ms=${_now}: treated as expired"
          _dl=0
        fi
      }
      _chk=$(cat /proc/uptime 2>/dev/null)
      if [ -z "${_chk}" ] || ! ip -4 addr show dev "${SMF_AA_N4_IFACE}" >/dev/null 2>&1; then
        echo "n4-addr-guard: self-check failed (/proc/uptime or ip -4 addr show dev ${SMF_AA_N4_IFACE}); exit 1"
        exit 1
      fi
      echo "n4-addr-guard: start: seat ${_seat}, ${_cidr} on ${SMF_AA_N4_IFACE}, deadline file ${SMF_AA_N4_HB_FILE}, every ${N4_GUARD_SLEEP} s"
      while :; do
        if [ "${_term}" = 1 ] && ! has_addr; then
          echo "n4-addr-guard: ${_cidr} is off ${SMF_AA_N4_IFACE}, exit"
          exit 0
        fi
        now_ms
        read_deadline
        if [ "$(( _now > _dl ))" = 1 ] && has_addr; then
          read_deadline
          if [ "$(( _now > _dl ))" = 1 ]; then
            if ip addr del "${_cur}" dev "${SMF_AA_N4_IFACE}"; then
              echo "n4-addr-guard: removed ${_cur} from ${SMF_AA_N4_IFACE}: now_ms=${_now} > deadline_ms=${_dl}"
            else
              echo "n4-addr-guard: removing ${_cur} from ${SMF_AA_N4_IFACE} failed (now_ms=${_now}, deadline_ms=${_dl}); next try in ${N4_GUARD_SLEEP} s"
            fi
          fi
        fi
        sleep "${N4_GUARD_SLEEP}" &
        wait $!
      done
  volumeMounts:
    - name: n4-hb
      mountPath: /run/n4-hb
      readOnly: true
  resources:
    {{- toYaml ($g.resources | default (dict "requests" (dict "memory" "4Mi" "cpu" "5m") "limits" (dict "memory" "16Mi"))) | nindent 4 }}
{{- end -}}

{{/*
AD-214 (LLD-SMF-SEATS-DELTA §4 lane5 row; S-D1, S-D6, S-D13; inputs from lane1): "true" when the
SMF runs as StatefulSet smf.activeActive.statefulSetName, one pod per seat, instead of Deployment
oai-smf. Fails on a setting the seats cannot run with. Service oai-smf stays the Ready-only
set-level SBI Service; the headless governing Service gives each seat its own FQDN (PFCP Node ID,
internalApiRoot of the seat channel, MnS 9091). Context: root.
*/}}
{{- define "firecell-5gc.smfAaWorkload" -}}
{{- $aa := .Values.smf.activeActive | default dict -}}
{{- if and .Values.smf.enabled $aa.enabled -}}
{{- $sts := toString ($aa.statefulSetName | default "oai-smf-aa") -}}
{{- $svc := toString ($aa.headlessServiceName | default "oai-smf-aa") -}}
{{- if or (gt (len $sts) 52) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $sts)) -}}
{{- fail (printf "smf.activeActive.statefulSetName %q: a DNS label of at most 52 characters (AD-214)" $sts) -}}
{{- end -}}
{{- if or (gt (len $svc) 63) (not (regexMatch "^[a-z]([-a-z0-9]*[a-z0-9])?$" $svc)) -}}
{{- fail (printf "smf.activeActive.headlessServiceName %q: a DNS-1035 label of at most 63 characters (AD-214)" $svc) -}}
{{- end -}}
{{- if eq $svc "oai-smf" -}}
{{- fail "smf.activeActive.headlessServiceName must not be oai-smf: that is the set-level SBI Service, which lists Ready seats only and stays (AD-214)" -}}
{{- end -}}
{{- $n := include "firecell-5gc.wholeNumber" $aa.replicas -}}
{{- if or (not $n) (lt (int64 $n) 1) (gt (int64 $n) 32) -}}
{{- fail (printf "smf.activeActive.replicas %v: the number of SMF seats, 1-32 (AD-214)" $aa.replicas) -}}
{{- end -}}
{{- if not (or .Values.udsf.enabled (eq (.Values.coreConfig.smf.enableUdsf | default "no" | toString | lower) "yes")) -}}
{{- fail "smf.activeActive.enabled needs the UDSF (udsf.enabled or coreConfig.smf.enableUdsf yes): each seat holds its own seat lease and owns its records there (AD-214)" -}}
{{- end -}}
{{- if not (kindIs "invalid" $aa.leaseTtlSeconds) -}}
{{- $t := include "firecell-5gc.wholeNumber" $aa.leaseTtlSeconds -}}
{{- if or (not $t) (lt (int64 $t) 3) (gt (int64 $t) 15) -}}
{{- fail (printf "smf.activeActive.leaseTtlSeconds %v: a whole number of seconds 3-15 (SMF_AA_SEAT_LEASE_TTL_S; the SMF does not start with another value)" $aa.leaseTtlSeconds) -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "invalid" $aa.adoptionGraceMs) -}}
{{- $g := include "firecell-5gc.wholeNumber" $aa.adoptionGraceMs -}}
{{- if or (not $g) (lt (int64 $g) 2000) (gt (int64 $g) 60000) -}}
{{- fail (printf "smf.activeActive.adoptionGraceMs %v: a whole number of milliseconds 2000-60000, the UDSF's UDSF_ADOPTION_GRACE_MS (SMF_UDSF_ADOPTION_GRACE_MS; the SMF does not start with another value)" $aa.adoptionGraceMs) -}}
{{- end -}}
{{- end -}}
{{- if not $aa.preview -}}
{{- fail "smf.activeActive.enabled needs smf.activeActive.preview: the SMF seats (per-SUPI owner, SCID partitions, lookup and forward of a miss, adoption, UE IP reservations) are not lab-tested and the seat drain (S-5) is not built, so seat mode is not for production (AD-214, AD-287). More than one seat needs a cn5g-smf image that gates seat >= 1 on the UDSF ownerMarker (accelleran/cn5g-smf#281)" -}}
{{- end -}}
{{- if .Values.smf.hostNetwork -}}
{{- fail "smf.activeActive.enabled with smf.hostNetwork: two seats on one node would bind the same host ports, and seat 0 would lose today's N4 address and Node ID (AD-214, AD-204)" -}}
{{- end -}}
{{- if dig "warmStandby" "enabled" false .Values.smf -}}
{{- fail "smf.activeActive.enabled with smf.warmStandby.enabled: the SMF seats replace the warm standby, use one of them (AD-214, as AD-152 for the AMF)" -}}
{{- end -}}
{{- /* The seats have their own ready file (NF_READY_FILE /tmp/nf-ready, read by an exec
       readiness probe, lane1 4 Dec); smf.readyMarker sets the same env to the sidecar's file.
       FIXME(owner: lane1): one ready-marker contract for both, then drop this refusal. */ -}}
{{- if dig "readyMarker" "enabled" false .Values.smf -}}
{{- fail "smf.activeActive.enabled with smf.readyMarker.enabled: the seats publish their own ready file (NF_READY_FILE, exec readiness probe); the two settings would set NF_READY_FILE twice (AD-214)" -}}
{{- end -}}
{{- if and .Values.smf.fcaps.enabled (ne (toString .Values.smf.fcaps.intentMode) "configmap") -}}
{{- fail "smf.activeActive.enabled with smf.fcaps.intentMode pvc: every seat would mount the one ReadWriteOnce claim oai-smf-cm-state; use intentMode configmap (AD-214)" -}}
{{- end -}}
{{- $multusN4 := and .Values.smf.multus.enabled .Values.smf.n4IP -}}
{{- if and $multusN4 (gt (int64 $n) 1) -}}
{{- fail (printf "smf.activeActive.replicas %v with the Multus static N4 address smf.n4IP: one StatefulSet template gives every seat the same address. Seat 0 keeps smf.n4IP (its Node ID and RTS carry over); seats 1 and up need their own N4 address, which is not decided yet (LLD-SMF-SEATS-DELTA GS-22, S-D13, FIXME(owner: lane6, lane4)). Use replicas 1, or the pod network without Multus (AD-214)" $aa.replicas) -}}
{{- end -}}
{{- $n4Seat := include "firecell-5gc.smfN4Seat" $ -}}
{{- if and (not $multusN4) (gt (int64 $n) 1) (not $aa.n4NoMasquerade) (not $n4Seat) -}}
{{- fail (printf "smf.activeActive.replicas %v on the pod network needs smf.activeActive.n4NoMasquerade true: each seat's PFCP source address must be its own pod IP, the address in its CP F-SEID (AD-190-upd). With the cluster's default masquerading, N4 traffic to a UPF on another node leaves with the node IP, and the UPF then deletes the sessions moved to that seat at the drain (CT-S11). Set it only after the UPF N4 subnet is excluded from masquerading (galaxy, AD-204; AD-214 S8)" $aa.replicas) -}}
{{- end -}}
{{- /* AD-287 guard lifted: cn5g-smf lifted seat_may_start_before_p2 and gates seat >= 1 on
       ownerMarker at every seat-mode entry. The N4 rules above (Multus static N4 refused > 1,
       pod network > 1 needs n4NoMasquerade unless smf.activeActive.n4Seat gives each seat its
       own macvlan N4 address, D-81) and the 1-32 range stay in force. */ -}}
{{- if and (hasKey $aa "upfHoldS") (ne $aa.upfHoldS nil) (ne (toString $aa.upfHoldS) "") -}}
{{- $uh := include "firecell-5gc.wholeNumber" $aa.upfHoldS -}}
{{- if or (not $uh) (lt (int64 $uh) 0) (gt (int64 $uh) 86400) -}}
{{- fail (printf "smf.activeActive.upfHoldS %v: a whole number 0-86400 seconds (SMF_AA_UPF_HOLD_S)" $aa.upfHoldS) -}}
{{- end -}}
{{- end -}}
{{- $d := include "firecell-5gc.wholeNumber" ($aa.drainTimeoutS | default 120) -}}
{{- if or (not $d) (lt (int64 $d) 1) (gt (int64 $d) 3600) -}}
{{- fail (printf "smf.activeActive.drainTimeoutS %v: 1-3600 seconds (SMF_AA_DRAIN_TIMEOUT_S, S-D6; AD-214)" $aa.drainTimeoutS) -}}
{{- end -}}
{{- /* The seats' terminationGracePeriodSeconds against the preStop wait and the SMF
       shutdown budget (templates/smf/_smf-shutdown.tpl, accelleran/cn5g-smf#198). */ -}}
{{- $_ := include "firecell-5gc.smfShutdownCalc" (dict "root" $ "aaOn" true) -}}
{{- $set := toString ($aa.setId | default "1") -}}
{{- /* TS 23.003 V18.8.0 §28.12: the Set ID "shall consist of alphabetic characters (A-Z and
       a-z), digits (0-9) and/or the hyphen (-) and that shall end with either an alphabetic
       character or a digit"; case is not significant; no length limit. The chart allows a
       stricter subset: lower-case letters and digits, 1-16 characters (lane12 #1992 L1). The
       MCC and MNC are written with 3 digits each. */ -}}
{{- if not (regexMatch "^[a-z0-9]{1,16}$" $set) -}}
{{- fail (printf "smf.activeActive.setId %q: 1-16 lower-case letters or digits, the <Set ID> of SMF_SET_ID set<Set ID>.smfset.5gc.mnc<MNC>.mcc<MCC> (AD-214)" $set) -}}
{{- end -}}
{{- with .Values.coreConfig.smf.locationApiRoot -}}
{{- if not (has (toString .) (list (include "firecell-5gc.smfServiceApiRoot" $) (include "firecell-5gc.smfAaSetUri" $))) -}}
{{- fail (printf "coreConfig.smf.locationApiRoot %q with smf.activeActive.enabled: the seats put a set-level apiRoot of Service oai-smf in the Location header (any seat serves the next request, GS-11): %q (the default when empty) or %q (AD-214)" . (include "firecell-5gc.smfServiceApiRoot" $) (include "firecell-5gc.smfAaSetUri" $)) -}}
{{- end -}}
{{- end -}}
{{- if and (not $aa.allowDirectSwitch) (lookup "apps/v1" "Deployment" .Values.global.namespace "oai-smf") -}}
{{- fail "smf.activeActive.enabled while Deployment oai-smf still exists: the move from the single SMF Deployment to the seats is not supported yet (AD-214, as AD-202 for the AMF). In one apply the old SMF would run its grace period next to the starting seats, all of them matching Service oai-smf, and the make-before-break migration to seat 0 (LLD-SMF-SEATS-DELTA §3.8, S-D7) needs the SMF migration code and a chart step that do not exist yet. Until then: a maintenance window (smf.enabled false first; this stops the SMF service and does not meet R-1), or smf.activeActive.allowDirectSwitch (preview)" -}}
{{- end -}}
{{- $oldPods := false -}}
{{- if not $aa.allowDirectSwitch -}}
{{- range (lookup "v1" "Pod" .Values.global.namespace "").items | default list -}}
{{- if eq (dig "metadata" "labels" "app" "" .) "oai-smf" -}}
{{- range (.metadata.ownerReferences | default list) -}}
{{- if eq .kind "ReplicaSet" -}}{{- $oldPods = true -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $oldPods -}}
{{- fail "smf.activeActive.enabled while a pod of Deployment oai-smf still runs (it may still be in its grace period): the move from the single SMF Deployment to the seats is not supported yet (AD-214, as AD-202 for the AMF). Wait until the pod is gone, or set smf.activeActive.allowDirectSwitch (preview)" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
AD-214: the set-level SBI URI of the SMF seats, <scheme>://oai-smf.<namespace>.svc.<clusterDomain>:8080
(SMF_AA_SBI_SET_URI; LLD-SMF-SEATS-DELTA L3-D14, §3.5, GS-11; smf.location_api_root uses the short
name smfServiceApiRoot by default, D50-SMF-SEAT-COMMON-CONFIG-ROLLS-F1, and may be set to this): Service
oai-smf, which lists Ready seats only; https with SBI TLS. The FQDN resolves from hostNetwork
peers too, and it is in the SMF certificate. Context: root.
*/}}
{{- define "firecell-5gc.smfAaSetUri" -}}
{{- $aa := .Values.smf.activeActive | default dict -}}
{{- printf "%s://oai-smf.%s.svc.%s:8080" (ternary "https" "http" (eq (toString .Values.global.sbi.tls.enabled) "true")) .Values.global.namespace ($aa.clusterDomain | default "cluster.local") -}}
{{- end -}}

{{/*
"true" when the SMF uses the UDSF (udsf.enabled or coreConfig.smf.enableUdsf yes), the test of
smf/deployment.yaml and the SMF seat guard. Context: root.
*/}}
{{- define "firecell-5gc.smfUdsfOn" -}}
{{- if or .Values.udsf.enabled (eq (.Values.coreConfig.smf.enableUdsf | default "no" | toString | lower) "yes") -}}
true
{{- end -}}
{{- end -}}

{{/*
The default smf.location_api_root of Deployment oai-smf (one pod or smf.warmStandby) with the
UDSF on: the apiRoot of Service oai-smf, <scheme>://oai-smf:8080, https with SBI TLS. The short name: the AMF (pod network)
resolves it through its search list, and every SMF certificate carries it (sbiCertDnsNames;
gen-sbi-certs.sh -p oai-). Context: root.
*/}}
{{- define "firecell-5gc.smfServiceApiRoot" -}}
{{- printf "%s://oai-smf:8080" (ternary "https" "http" (eq (toString .Values.global.sbi.tls.enabled) "true")) -}}
{{- end -}}

{{/*
AD-214: the per-seat FQDN domain, <headlessServiceName>.<namespace>.svc.<clusterDomain>
(SMF_AA_NODE_ID_DOMAIN; seat n >= 1 uses <hostname>.<domain> as its PFCP Node ID, seat 0 keeps
today's). Context: root.
*/}}
{{/*
PCF seats (pcf.ha.mode activeActive, cn5g-pcf#106): "true" when rendered. The seat
StatefulSet and its headless Service are both oai-pcf-aa; seat n is the pod oai-pcf-aa-<n>
(common-src parse_seat: STATEFULSET_NAME and the hostname ordinal).
*/}}
{{- define "firecell-5gc.pcfAa" -}}
{{- if and .Values.pcf.enabled (eq (include "firecell-5gc.nfHaMode" (dict "root" . "nf" "pcf")) "activeActive") -}}true{{- end -}}
{{- end -}}

{{/* The domain of the PCF seats' own names, <pod>.<this>: the headless Service in its .svc
     form, which resolves through the pod's search list in any cluster domain. The seat's
     internalApiRoot (PCF_AA_INTERNAL_API_ROOT) and the SBI certificate (LIM-184) both use
     it, so the two cannot drift. */}}
{{- define "firecell-5gc.pcfAaDomain" -}}
{{- printf "oai-pcf-aa.%s.svc" .Values.global.namespace -}}
{{- end -}}

{{- define "firecell-5gc.smfAaDomain" -}}
{{- $aa := .Values.smf.activeActive | default dict -}}
{{- printf "%s.%s.svc.%s" ($aa.headlessServiceName | default "oai-smf-aa") .Values.global.namespace ($aa.clusterDomain | default "cluster.local") -}}
{{- end -}}

{{/*
"true" when the SMF gets its own NetworkPolicy smf-mns (AD-138; templates/network-policies/
smf-mns.yaml) and cp-isolation leaves the SMF out: network policies on and the SMF on.
Not tied to smf.fcaps.enabled: an FCAPS-built SMF image (the default build, ENABLE_FCAPS=true)
serves its MnS on the pod IP:9091 even with fcaps.enabled false (see smf.fcaps in values.yaml).
Empty for a host-network SMF: a
NetworkPolicy does not apply to host-network pods (NOTES.txt warns; the SMF stays in
cp-isolation, which does not reach it either). The SMF seats (smf.activeActive) keep the label
app: oai-smf, so the policy covers every seat.
*/}}
{{- define "firecell-5gc.smfMnsPolicyOn" -}}
{{- $v := .Values -}}
{{- if and $v.networkPolicies.enabled $v.smf.enabled (not $v.smf.hostNetwork) -}}
true
{{- end -}}
{{- end }}

{{/*
Load balancer provider for type LoadBalancer Services: "metallb" (default) or
"cilium" (network.loadBalancer.provider).
*/}}
{{- define "firecell-5gc.lbProvider" -}}
{{- $p := dig "loadBalancer" "provider" "metallb" (.Values.network | default dict) -}}
{{- if not (has $p (list "metallb" "cilium")) -}}
{{- fail (printf "network.loadBalancer.provider must be metallb or cilium, got %q" $p) -}}
{{- end -}}
{{- $p -}}
{{- end -}}

{{/*
Pod placement for one pod spec: nodeSelector, tolerations, affinity and
topologySpreadConstraints. Each of the four keys is taken from the first of
these that has it: the NF's own block (nf), the parent block (parent: ims for
the Kamailio IMS pods), then global. A key that is present but empty ({} or
[]) counts as set: it keeps that pod out of the global value, e.g.
udsf.redis.tolerations: [] or mysql.affinity: {}. A key set to null counts as
not set. affinity and topologySpreadConstraints are used as written (no merge
with the global value). Renders nothing when no key is set anywhere, so the
default render is unchanged.
With "noGlobal" true the global values are not used (the UDSF Redis).
Node survival (AD-547): the ha.placement and ha.nodeLoss strategies are then
applied (firecell-5gc.haPlacementApply), except with "noGlobal" or
"haExclude" true (the UDSF Redis, MySQL). "nodeLossClass" (fenced, seat,
stateless or nodeBound; default stateless) is the workload's class unless
<nf>.ha.nodeLossClass (or <parent>.ha.nodeLossClass) names another. With the
defaults (ha.placement.mode single-site, every ha.nodeLoss.tolerationSeconds
null) nothing changes.
Usage (pod spec at indent 6):
  {{- include "firecell-5gc.placement" (dict "root" $ "nf" $.Values.amf "indent" 6) }}
  {{- include "firecell-5gc.placement" (dict "root" $ "nf" (dig "pcscf" dict $.Values.ims) "parent" $.Values.ims "indent" 6) }}
*/}}
{{/*
Warm standby (fast-recovery Q4, WS-6): the NF values with one more REQUIRED
podAntiAffinity term on kubernetes.io/hostname for its own pods (app label),
added to the NF's affinity (or, when it has none, global.affinity), so the
two replicas never share a node. An empty <nf>.affinity ({} or []) counts as set,
as in firecell-5gc.placement: it keeps global.affinity out; only null falls
back to it. Input: dict root, nf, app, and optional seatAware. Output: YAML of
the NF values, to pass to firecell-5gc.placement as nf.
seatAware (LIM-103, AA-L0A-SEATS-PENDING-ANTIAFFINITY-F1): the term also needs the
label statefulset.kubernetes.io/pod-name to be absent, so it matches only the
warm-standby pods and not the seat pods (a StatefulSet sets that label on each of its
pods; the seats share the app label). At a direct switch the old pods of one kind then
do not keep the new pods of the other kind Pending. Not set: the term is as before.
*/}}
{{- define "firecell-5gc.warmStandbyPlacementNf" -}}
{{- $nf := deepCopy (.nf | default dict) -}}
{{- $aff := dict -}}
{{- if and (hasKey $nf "affinity") (not (kindIs "invalid" $nf.affinity)) -}}
{{- $aff = deepCopy ($nf.affinity | default dict) -}}
{{- else if .root.Values.global.affinity -}}
{{- $aff = deepCopy .root.Values.global.affinity -}}
{{- end -}}
{{- $paa := get $aff "podAntiAffinity" | default dict -}}
{{- $req := get $paa "requiredDuringSchedulingIgnoredDuringExecution" | default list -}}
{{- $sel := dict "matchLabels" (dict "app" .app) -}}
{{- if .seatAware -}}
{{- $_ := set $sel "matchExpressions" (list (dict "key" "statefulset.kubernetes.io/pod-name" "operator" "DoesNotExist")) -}}
{{- end -}}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" $sel -}}
{{- $_ := set $paa "requiredDuringSchedulingIgnoredDuringExecution" (append $req $term) -}}
{{- $_ := set $aff "podAntiAffinity" $paa -}}
{{- $_ := set $nf "affinity" $aff -}}
{{- toYaml $nf -}}
{{- end -}}

{{/*
UPF node placement (lane12 #1966 I1): nodeSelector or tolerations (key) for a UPF pod or a
hostNetwork UPF hook Job: the instance's own value (inst), else upf.<key>, else global.<key>
(an empty value counts as unset). YAML, or "" when none is set. Shared by
upf/deployment-oai.yaml and the pre-flight, post-flight and post-delete hook Jobs, so the
Jobs land where the UPF does. dict keys: root, key, inst (optional).
*/}}
{{/*
PAIR-PREFLIGHT-HOOK-F1: "true" when a upf.instances[] item has the same resolved nodeSelector
as the pre-flight hook Job (upf.nodeSelector, else global.nodeSelector), so the Job runs on its
node and can check its host interfaces; "" when the item's own nodeSelector differs (it runs
on another node). dict: root, inst.
*/}}
{{- define "firecell-5gc.upfPreflightHere" -}}
{{- $mine := include "firecell-5gc.upfPlacementValue" (dict "root" .root "inst" .inst "key" "nodeSelector") -}}
{{- $job := include "firecell-5gc.upfPlacementValue" (dict "root" .root "key" "nodeSelector") -}}
{{- if eq $mine $job -}}true{{- end -}}
{{- end -}}

{{- define "firecell-5gc.upfPlacementValue" -}}
{{- $v := .root.Values -}}
{{- $inst := .inst | default dict -}}
{{- with (get $inst .key | default (get $v.upf .key | default (get ($v.global | default dict) .key))) -}}
{{- toYaml . -}}
{{- end -}}
{{- end -}}

{{/*
AD-152 per-seat AMF: the NF values with one more PREFERRED podAntiAffinity term (weight 100)
on kubernetes.io/hostname for its own pods (app label), added to the NF's affinity (or, when it
has none, global.affinity), so the seats spread over the nodes when possible. An empty
<nf>.affinity ({} or []) counts as set, as in firecell-5gc.placement: it keeps global.affinity out;
only null falls back to it. Input: dict root, nf, app. Output: YAML of the NF values, to pass
to firecell-5gc.placement as nf.
*/}}
{{- define "firecell-5gc.seatSpreadPlacementNf" -}}
{{- $nf := deepCopy (.nf | default dict) -}}
{{- $aff := dict -}}
{{- if and (hasKey $nf "affinity") (not (kindIs "invalid" $nf.affinity)) -}}
{{- $aff = deepCopy ($nf.affinity | default dict) -}}
{{- else if .root.Values.global.affinity -}}
{{- $aff = deepCopy .root.Values.global.affinity -}}
{{- end -}}
{{- $paa := get $aff "podAntiAffinity" | default dict -}}
{{- $pref := get $paa "preferredDuringSchedulingIgnoredDuringExecution" | default list -}}
{{- $term := dict "weight" 100 "podAffinityTerm" (dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app" .app))) -}}
{{- $_ := set $paa "preferredDuringSchedulingIgnoredDuringExecution" (append $pref $term) -}}
{{- $_ := set $aff "podAntiAffinity" $paa -}}
{{- $_ := set $nf "affinity" $aff -}}
{{- toYaml $nf -}}
{{- end -}}

{{- define "firecell-5gc.placement" -}}
{{- /* noGlobal: the NF's (and parent's) keys only, never global.* (the UDSF Redis, LLD-REDIS-HA
       L4: its placement comes from udsf.redis.* only, so a global value for the NFs never
       moves the store). */ -}}
{{- $sources := list (.nf | default dict) (.parent | default dict) -}}
{{- if not .noGlobal -}}{{- $sources = append $sources (.root.Values.global | default dict) -}}{{- end -}}
{{- $out := dict -}}
{{- $from := dict -}}
{{- range $key := list "nodeSelector" "tolerations" "affinity" "topologySpreadConstraints" -}}
{{- $found := false -}}
{{- range $i, $src := $sources -}}
{{- if and (not $found) (kindIs "map" $src) (hasKey $src $key) (not (kindIs "invalid" (index $src $key))) -}}
{{- $found = true -}}
{{- $_ := set $from $key (ternary "global" "own" (eq $i 2)) -}}
{{- with (index $src $key) }}{{- $_ := set $out $key . -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if not (or .noGlobal .haExclude) -}}
{{- $_ := include "firecell-5gc.haPlacementApply" (dict "ctx" . "out" $out "from" $from) -}}
{{- end -}}
{{- if $out }}{{- toYaml $out | nindent (int .indent) }}{{- end -}}
{{- end -}}

{{/*
Node survival (AD-547, N1): the ha.placement and ha.nodeLoss values, checked, as JSON:
mode, coreNodes (any, label or notLabel), coreNodeLabel (map), ranNodeLabel (map),
strict (bool), tolerationSeconds (class -> null, a whole
number of seconds or "never"). Context: root. Fails the render on a bad value.
*/}}
{{- define "firecell-5gc.haSettings" -}}
{{- $ha := .Values.ha | default dict -}}
{{- if not (kindIs "map" $ha) -}}{{- fail (printf "ha must be a map (got %v)" $ha) -}}{{- end -}}
{{- $pl := get $ha "placement" | default dict -}}
{{- $nl := get $ha "nodeLoss" | default dict -}}
{{- if not (and (kindIs "map" $pl) (kindIs "map" $nl)) -}}{{- fail "ha.placement and ha.nodeLoss must be maps" -}}{{- end -}}
{{- $mode := get $pl "mode" | default "single-site" | toString -}}
{{- if not (has $mode (list "single-site" "spread")) -}}
{{- fail (printf "ha.placement.mode is %q: use single-site (the values decide, as before) or spread (core workloads on the nodes labelled ha.placement.coreNodeLabel, pairs on two nodes)" $mode) -}}
{{- end -}}
{{- $lbl := get $pl "coreNodeLabel" | default dict -}}
{{- if not (kindIs "map" $lbl) -}}{{- fail "ha.placement.coreNodeLabel must be a map of node label key: value" -}}{{- end -}}
{{- $lblOut := dict -}}
{{- range $k, $v := $lbl -}}
{{- if or (kindIs "map" $v) (kindIs "slice" $v) (kindIs "invalid" $v) (eq (toString $v) "") -}}
{{- fail (printf "ha.placement.coreNodeLabel.%s must be a non-empty label value" $k) -}}
{{- end -}}
{{- $_ := set $lblOut $k (toString $v) -}}
{{- end -}}
{{- $cn := get $pl "coreNodes" | default "any" | toString -}}
{{- if not (has $cn (list "any" "label" "notLabel")) -}}
{{- fail (printf "ha.placement.coreNodes is %q: use any (no node selection; the RAN node's NoSchedule taint keeps the core off it), label (only nodes with ha.placement.coreNodeLabel) or notLabel (every node without ha.placement.ranNodeLabel)" $cn) -}}
{{- end -}}
{{- $ran := get $pl "ranNodeLabel" | default dict -}}
{{- if not (kindIs "map" $ran) -}}{{- fail "ha.placement.ranNodeLabel must be a map of node label key: value" -}}{{- end -}}
{{- $ranOut := dict -}}
{{- range $k, $v := $ran -}}
{{- if or (kindIs "map" $v) (kindIs "slice" $v) (kindIs "invalid" $v) (eq (toString $v) "") -}}
{{- fail (printf "ha.placement.ranNodeLabel.%s must be a non-empty label value" $k) -}}
{{- end -}}
{{- $_ := set $ranOut $k (toString $v) -}}
{{- end -}}
{{- if and (eq $mode "spread") (eq $cn "label") (not $lblOut) -}}
{{- fail "ha.placement.coreNodes label needs ha.placement.coreNodeLabel (the label of the nodes that may run core workloads, for example firecell.io/core: \"true\")" -}}
{{- end -}}
{{- if and (eq $mode "spread") (eq $cn "notLabel") (not $ranOut) -}}
{{- fail "ha.placement.coreNodes notLabel needs ha.placement.ranNodeLabel (the label of the RAN/witness node that core workloads must avoid, for example site: ran)" -}}
{{- end -}}
{{- $strict := get $pl "strict" | default false -}}
{{- if not (kindIs "bool" $strict) -}}{{- fail (printf "ha.placement.strict must be true or false (got %v)" $strict) -}}{{- end -}}
{{- $ts := get $nl "tolerationSeconds" | default dict -}}
{{- if not (kindIs "map" $ts) -}}{{- fail "ha.nodeLoss.tolerationSeconds must be a map: fenced, seat, stateless, nodeBound" -}}{{- end -}}
{{- $tsOut := dict "fenced" nil "seat" nil "stateless" nil "nodeBound" nil -}}
{{- range $k, $v := $ts -}}
{{- if not (hasKey $tsOut $k) -}}
{{- fail (printf "ha.nodeLoss.tolerationSeconds.%s: unknown class (fenced, seat, stateless, nodeBound)" $k) -}}
{{- end -}}
{{- if kindIs "invalid" $v -}}
{{- else if and (kindIs "string" $v) (eq $v "never") -}}
{{- $_ := set $tsOut $k "never" -}}
{{- else if and (or (kindIs "float64" $v) (kindIs "int64" $v) (kindIs "int" $v)) (ge (float64 $v) 0.0) (eq (float64 $v) (float64 (int64 $v))) -}}
{{- $_ := set $tsOut $k (int64 $v) -}}
{{- else -}}
{{- fail (printf "ha.nodeLoss.tolerationSeconds.%s is %v: use null (the Kubernetes default, nothing added), a whole number of seconds (0 or more) or never (never evicted)" $k $v) -}}
{{- end -}}
{{- end -}}
{{- toJson (dict "mode" $mode "coreNodes" $cn "coreNodeLabel" $lblOut "ranNodeLabel" $ranOut "strict" $strict "tolerationSeconds" $tsOut) -}}
{{- end -}}

{{/*
The node-loss class of one workload (AD-547): <nf>.ha.nodeLossClass, else
<parent>.ha.nodeLossClass, else the template's nodeLossClass, else stateless.
Context: the firecell-5gc.placement dict.
*/}}
{{- define "firecell-5gc.haNodeLossClass" -}}
{{- $class := "" -}}
{{- range $src := list (.nf | default dict) (.parent | default dict) -}}
{{- if and (not $class) (kindIs "map" $src) -}}
{{- $h := get $src "ha" -}}
{{- if kindIs "map" $h -}}{{- $class = get $h "nodeLossClass" | default "" | toString -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $class = $class | default .nodeLossClass | default "stateless" -}}
{{- if not (has $class (list "fenced" "seat" "stateless" "nodeBound")) -}}
{{- fail (printf "ha.nodeLossClass is %q: use fenced, seat, stateless or nodeBound" $class) -}}
{{- end -}}
{{- $class -}}
{{- end -}}

{{/*
Node survival (AD-547, LIM-152, RESTR-18): the node-loss tolerations of the N2 front
StatefulSet, as YAML ("" when none). Only with n2front.ha.nodeLossClass set (fenced,
stateless or nodeBound; checked as for the NFs): the class's
ha.nodeLoss.tolerationSeconds as NoExecute tolerations for node.kubernetes.io/not-ready
and unreachable (never: no seconds), as firecell-5gc.haPlacementApply renders them; a
class with null adds nothing (Kubernetes adds 300 s). Without the key nothing is rendered,
so the front keeps the Kubernetes default on every site, as before. A front pod on a lost
node is not replaced until the node answers (StatefulSet), so an eviction moves nothing
and only restarts that front at the heal. Context: the root.
*/}}
{{- define "firecell-5gc.n2frontNodeLossTolerations" -}}
{{- $n := .Values.n2front | default dict -}}
{{- $h := get $n "ha" -}}
{{- $class := "" -}}
{{- if kindIs "map" $h -}}{{- $class = get $h "nodeLossClass" | default "" | toString -}}{{- end -}}
{{- if $class -}}
{{- $out := dict -}}
{{- $_ := include "firecell-5gc.haPlacementApply" (dict "ctx" (dict "root" . "nf" $n) "out" $out "from" dict) -}}
{{- with get $out "tolerations" -}}{{- toYaml . -}}{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Node survival (AD-547, AD-563): the required nodeAffinity that keeps core workloads
on the core nodes under ha.placement.mode spread, as YAML (empty: none), by
ha.placement.coreNodes. Context: the firecell-5gc.haSettings result.
  any       none: no node selection. The RAN/witness node's NoSchedule taint
            (node-role.firecell/ran, set by the platform install) keeps every pod
            that does not tolerate it off that node, so no label is needed.
  label     only nodes with every ha.placement.coreNodeLabel pair (In); a node
            without the label takes no core pod.
  notLabel  every node that does not carry an ha.placement.ranNodeLabel pair
            (NotIn: a node without the key passes), so an unlabelled node is
            never excluded.
*/}}
{{- define "firecell-5gc.haCoreNodeAffinity" -}}
{{- $exprs := list -}}
{{- if eq .coreNodes "label" -}}
{{- range $k := keys .coreNodeLabel | sortAlpha -}}
{{- $exprs = append $exprs (dict "key" $k "operator" "In" "values" (list (index $.coreNodeLabel $k))) -}}
{{- end -}}
{{- else if eq .coreNodes "notLabel" -}}
{{- range $k := keys .ranNodeLabel | sortAlpha -}}
{{- $exprs = append $exprs (dict "key" $k "operator" "NotIn" "values" (list (index $.ranNodeLabel $k))) -}}
{{- end -}}
{{- end -}}
{{- if $exprs -}}
{{- toYaml (dict "requiredDuringSchedulingIgnoredDuringExecution" (dict "nodeSelectorTerms" (list (dict "matchExpressions" $exprs)))) -}}
{{- end -}}
{{- end -}}

{{/*
Node survival (AD-547, N1-C1) on one pod's placement. dict keys: ctx (the
firecell-5gc.placement dict), out (its result, changed in place), from (key ->
"own" when the NF or parent block sets it, "global" when global.* does).
- ha.nodeLoss: unless the workload sets tolerations itself, NoExecute tolerations
  for node.kubernetes.io/not-ready and unreachable with the class's
  tolerationSeconds are appended to the global ones (a key global.tolerations
  already covers is left alone); "never" renders them with no seconds (never
  evicted); null adds nothing (Kubernetes adds 300 s).
- ha.placement.mode spread, for every class but nodeBound (node-bound workloads
  keep their own pin): the core-node nodeAffinity of ha.placement.coreNodes
  (firecell-5gc.haCoreNodeAffinity; none with any) unless the affinity already
  has a nodeAffinity; for stateless (single-copy)
  workloads also a topologySpreadConstraints (maxSkew 1, hostname,
  ScheduleAnyway, firecell.io/role: core-nf) unless one is set anywhere. The
  two-copy workloads keep their own anti-affinity terms.
*/}}
{{- define "firecell-5gc.haPlacementApply" -}}
{{- $c := .ctx -}}
{{- $s := include "firecell-5gc.haSettings" $c.root | fromJson -}}
{{- $class := include "firecell-5gc.haNodeLossClass" $c -}}
{{- $secs := index $s.tolerationSeconds $class -}}
{{- if and (not (kindIs "invalid" $secs)) (ne (get .from "tolerations" | default "") "own") -}}
{{- $tols := list -}}
{{- $have := list -}}
{{- range (get .out "tolerations" | default list) -}}
{{- $tols = append $tols . -}}
{{- if kindIs "map" . -}}
{{- $k := get . "key" | default "" | toString -}}
{{- if and (eq $k "") (eq (get . "operator" | default "" | toString) "Exists") -}}
{{- $have = concat $have (list "node.kubernetes.io/not-ready" "node.kubernetes.io/unreachable") -}}
{{- else -}}
{{- $have = append $have $k -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $k := list "node.kubernetes.io/not-ready" "node.kubernetes.io/unreachable" -}}
{{- if not (has $k $have) -}}
{{- $t := dict "key" $k "operator" "Exists" "effect" "NoExecute" -}}
{{- if ne (toString $secs) "never" -}}{{- $_ := set $t "tolerationSeconds" (int64 $secs) -}}{{- end -}}
{{- $tols = append $tols $t -}}
{{- end -}}
{{- end -}}
{{- $_ := set .out "tolerations" $tols -}}
{{- end -}}
{{- if and (eq $s.mode "spread") (ne $class "nodeBound") -}}
{{- $aff := deepCopy (get .out "affinity" | default dict) -}}
{{- $na := include "firecell-5gc.haCoreNodeAffinity" $s | fromYaml -}}
{{- if and $na (not (hasKey $aff "nodeAffinity")) -}}
{{- $_ := set $aff "nodeAffinity" $na -}}
{{- $_ := set .out "affinity" $aff -}}
{{- end -}}
{{- if and (eq $class "stateless") (not (hasKey .from "topologySpreadConstraints")) -}}
{{- $_ := set .out "topologySpreadConstraints" (list (dict "maxSkew" 1 "topologyKey" "kubernetes.io/hostname" "whenUnsatisfiable" "ScheduleAnyway" "labelSelector" (dict "matchLabels" (dict "firecell.io/role" "core-nf")))) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
N2D-1 (CONTRACT-N2-ADDRESS-LEASE-GATED.md): "true" when the lease-gated N2
address on the AMF pod is on (amf.enabled and amf.n2Address.enabled), else "".
It also checks the amf.n2Address values and fails the render on a bad
combination, so every template that asks gets the same checks.
Usage: {{- if include "firecell-5gc.amfN2Address" . }}
*/}}
{{- define "firecell-5gc.amfN2Address" -}}
{{- $n2 := (.Values.amf.n2Address | default dict) -}}
{{- if and .Values.amf.enabled ($n2.enabled | default false) -}}
{{- $amfUdsf := or .Values.udsf.enabled (eq (.Values.coreConfig.amf.enableUdsf | default "no" | toString | lower) "yes") -}}
{{- if not $amfUdsf -}}
{{- fail "amf.n2Address.enabled (N2D-1) needs the UDSF (udsf.enabled or coreConfig.amf.enableUdsf yes): the AMF holds the N2 address only while it holds the UDSF writer lease amf-control-plane" -}}
{{- end -}}
{{- $cidr := $n2.cidr | default "" | toString -}}
{{- if not $cidr -}}
{{- fail "amf.n2Address.enabled (N2D-1) needs amf.n2Address.cidr, the N2 address with its prefix length (e.g. 192.0.2.158/24)" -}}
{{- end -}}
{{- if not (regexMatch "^(0|[1-9][0-9]{0,2})(\\.(0|[1-9][0-9]{0,2})){3}/[0-9]{1,2}$" $cidr) -}}
{{- fail (printf "amf.n2Address.cidr (N2D-1) must be an IPv4 address with its prefix length, a.b.c.d/nn (e.g. 192.0.2.158/24), octets without leading zeros, got %q" $cidr) -}}
{{- end -}}
{{- $parts := splitList "/" $cidr -}}
{{- range (splitList "." (first $parts)) -}}
{{- if gt (atoi .) 255 -}}
{{- fail (printf "amf.n2Address.cidr (N2D-1): %q has an octet above 255" $cidr) -}}
{{- end -}}
{{- end -}}
{{- if or (lt (atoi (last $parts)) 1) (gt (atoi (last $parts)) 32) -}}
{{- fail (printf "amf.n2Address.cidr (N2D-1): the prefix length of %q must be 1 to 32" $cidr) -}}
{{- end -}}
{{- with ($n2.gateway | default "" | toString) -}}
{{- if not (regexMatch "^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}$" .) -}}
{{- fail (printf "amf.n2Address.gateway (N2D-1) must be an IPv4 address (a.b.c.d) or empty, got %q" .) -}}
{{- end -}}
{{- end -}}
{{- if not ($n2.masterInterface | default "" | toString) -}}
{{- fail "amf.n2Address.enabled (N2D-1) needs amf.n2Address.masterInterface, the parent NIC of the macvlan net1 on the N2 segment (the same name on every node that can run the AMF)" -}}
{{- end -}}
{{- if not (regexMatch "^[A-Za-z0-9_.@-]{1,15}$" ($n2.masterInterface | toString)) -}}
{{- fail (printf "amf.n2Address.masterInterface (N2D-1) %q is not a Linux interface name (1-15 characters: letters, digits, . _ @ -)" ($n2.masterInterface | toString)) -}}
{{- end -}}
{{- $nad := $n2.nadName | default "oai-amf-n2" | toString -}}
{{- if or (gt (len $nad) 63) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $nad)) -}}
{{- fail (printf "amf.n2Address.nadName (N2D-1) %q must be a DNS-1123 label (lower-case letters, digits and -, at most 63)" $nad) -}}
{{- end -}}
{{- if not (has ($n2.mode | default "bridge" | toString) (list "bridge" "private" "vepa" "passthru")) -}}
{{- fail (printf "amf.n2Address.mode (N2D-1) must be bridge, private, vepa or passthru (macvlan modes), got %q" ($n2.mode | toString)) -}}
{{- end -}}
{{- range $k := list "garpCount" "probeCount" -}}
{{- $v := include "firecell-5gc.wholeNumber" (index $n2 $k) -}}
{{- if or (not $v) (lt (atoi $v) 1) -}}
{{- fail (printf "amf.n2Address.%s (N2D-1) must be a whole number, 1 or more" $k) -}}
{{- end -}}
{{- end -}}
{{- $iv := include "firecell-5gc.wholeNumber" (dig "guard" "intervalMs" 250 $n2) -}}
{{- if or (not $iv) (lt (atoi $iv) 50) (gt (atoi $iv) 1000) -}}
{{- fail "amf.n2Address.guard.intervalMs (N2D-1) must be a whole number from 50 to 1000: the guard removes the address at most this long after the lease deadline (contract S-1: 250 ms), and below 50 ms it only burns CPU" -}}
{{- end -}}
{{- if dig "headlessN2" "enabled" false .Values.amf -}}
{{- fail "amf.n2Address.enabled (N2D-1) and amf.headlessN2.enabled cannot both be on: with N2D-1 the gNB reaches the AMF at amf.n2Address.cidr on net1, not at the pod IPs of the headless Service" -}}
{{- end -}}
{{- if dig "enabled" false (.Values.n2front | default dict) -}}
{{- fail "amf.n2Address.enabled (N2D-1) and n2front.enabled cannot both be on (contract CH-10): the N2 front owns the N2 address in that mode" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
N2D-1: in-memory emptyDir for the AMF's lease deadline file
(NF_LEASE_HB_FILE=/run/n2-hb/deadline), written by the AMF and read by the
n2-addr-guard sidecar. A volume of its own, so N2D-1 does not depend on
amf.readyMarker (nf-ready is rendered only with it). It survives a container
restart; the AMF writes 0 at start (AM-0).
*/}}
{{- define "firecell-5gc.amfN2HbVolume" -}}
- name: n2-hb
  emptyDir:
    medium: Memory
    sizeLimit: 1Mi
{{- end -}}

{{/*
N2D-1 guard sidecar n2-addr-guard (contract CH-11 / S-1, mandatory). Every
amf.n2Address.guard.intervalMs it compares the boot-time clock with the lease
deadline the AMF writes into NF_LEASE_HB_FILE; once the deadline has passed
(re-read once), it removes N2_ADDR_CIDR from net1 if it is there. It never
adds the address. It covers what the AMF cannot do itself: a hung or
crash-looping AMF process, or a container restart, leaves the pod netns (and
the address in it) in place.

Deadline file format [P] (to be confirmed with the AMF change): one
line, a decimal integer, CLOCK_BOOTTIME in milliseconds; the AMF writes it
through a temp file and a rename, and writes 0 at start (AM-0). A missing or
unparsable file counts as 0 (deadline passed). /proc/uptime is the boot-time
clock (it counts suspend, as CLOCK_BOOTTIME does), so the guard reads it there
(two decimals, so 10 ms resolution) instead of forking date.

No readiness or liveness probe of its own; the kubelet restarts the guard if
its shell exits. Note: while the guard container is not running (a crash loop,
for example after a failed start self-check), the pod is NotReady, so the SBI
endpoints go away while N2 may still be served. That is visible and wanted:
without the guard the address is not protected. A probe that could
tell a stuck loop from a sleeping one would need a heartbeat file of its
own; the loop has no blocking call besides sleep and ip.

FIXME(limitation): the busybox `ip` applet (addr show/del) and fractional
sleep must be verified in docker.io/library/busybox:1.38.0-glibc (or
amf.n2Address.guard.image) on a build host; the SMF pfcp-macvlan-init already
uses busybox `ip` from global.busyboxImage. Shell arithmetic must be 64-bit
(busybox ash with SH_MATH_64, the default): the deadline in ms passes 2^31
after about 25 days of uptime.
FIXME(limitation): net1 bypasses Cilium NetworkPolicy (contract CH-9); an
in-pod nftables allow-list comes later.
FIXME(limitation): in macvlan bridge mode a node cannot reach its own macvlan
children through the parent NIC, so a gNB on the AMF's own node cannot reach
the address (contract CH-7).
*/}}
{{- define "firecell-5gc.amfN2Guard" -}}
{{- $n2 := .Values.amf.n2Address -}}
{{- $g := $n2.guard | default dict -}}
{{- $iv := atoi (include "firecell-5gc.wholeNumber" ($g.intervalMs | default 250)) -}}
- name: n2-addr-guard
  image: {{ $g.image | default .Values.global.busyboxImage | default (printf "%s/busybox:stable" .Values.global.imageRegistry) }}
  imagePullPolicy: {{ .Values.global.imagePullPolicy }}
  env:
    - name: N2_ADDR_CIDR
      value: {{ $n2.cidr | quote }}
    - name: N2_IFACE
      value: net1
    - name: NF_LEASE_HB_FILE
      value: /run/n2-hb/deadline
    - name: N2_GUARD_SLEEP
      value: {{ printf "%d.%03d" (div $iv 1000) (mod $iv 1000) | quote }}
  # NET_ADMIN only: the guard only deletes an address (no probes, no gARP), so it
  # needs no NET_RAW (contract CH-11).
  securityContext:
    capabilities:
      drop: [ALL]
      add: [NET_ADMIN]
  command:
    - /bin/sh
    - -c
    - |
      # n2-addr-guard (N2D-1, S-1): removes the N2 address from net1 once the
      # AMF's lease deadline has passed. It never adds it.
      # No set -e: a failed grep or ip must not end the loop.
      set -u
      ADDR="${N2_ADDR_CIDR%%/*}"
      # SIGTERM (pod deletion) does not stop the guard while the address is still
      # on net1: a hung AMF keeps it until the deadline, and the guard must remove
      # it then. A healthy AMF removes it on its own SIGTERM (AM-4), so the guard
      # exits on its next tick. The kubelet's SIGKILL after the grace period ends
      # it in any case.
      # LIM-233: no read builtin in this script. In busybox 1.38 ash, once the TERM
      # trap has run, read (here from /proc/uptime) never returns: the shell spins
      # in it, the exit check below is never reached and the pod waits for the
      # SIGKILL at the end of terminationGracePeriodSeconds. $(cat) and $(head)
      # are not affected.
      _term=0
      trap '_term=1; echo "n2-addr-guard: SIGTERM, exit once ${N2_ADDR_CIDR} is off ${N2_IFACE}"' TERM
      trap 'exit 0' INT
      # has_addr: true if the N2 address is on net1, with any prefix length; _cur is
      # the address/prefix as ip prints it, so the delete removes exactly that.
      has_addr() {
        _line=$(ip -4 addr show dev "${N2_IFACE}" 2>/dev/null | grep -F "inet ${ADDR}/")
        [ -n "${_line}" ] || return 1
        _cur=${_line#*inet }
        _cur=${_cur%% *}
        return 0
      }
      _int=0; _now=0; _dl=0
      # to_int VALUE: _int = VALUE as a decimal integer, leading zeros dropped
      # (ash reads 010 as octal). Empty, non-digits or over 18 digits: 0.
      to_int() {
        _int=$1
        case "${_int}" in ''|*[!0-9]*) _int=0 ;; esac
        [ "${#_int}" -le 18 ] || _int=0
        while [ "${#_int}" -gt 1 ] && [ "${_int#0}" != "${_int}" ]; do _int=${_int#0}; done
      }
      # now_ms: _now = CLOCK_BOOTTIME in ms, from the first field of
      # /proc/uptime (seconds with two decimals, e.g. 12345.67).
      now_ms() {
        _up=$(cat /proc/uptime 2>/dev/null)
        _up=${_up%% *}
        _f=0
        case "${_up}" in *.*) _f=${_up#*.} ;; esac
        _f="${_f}000"; _f=${_f%"${_f#???}"}
        to_int "${_up%%.*}"; _sec=${_int}
        to_int "${_f}"
        _now=$(( _sec * 1000 + _int ))
      }
      # read_deadline: _dl = the deadline in NF_LEASE_HB_FILE (one line,
      # CLOCK_BOOTTIME ms). Missing or unparsable: 0.
      read_deadline() {
        _raw=""
        [ -r "${NF_LEASE_HB_FILE}" ] && _raw=$(head -n 1 "${NF_LEASE_HB_FILE}" 2>/dev/null)
        to_int "${_raw}"
        _dl=${_int}
        # A deadline far ahead of now is not a lease deadline (the AMF writes at most
        # now + TTL, 15 s; for example a value in us or ns): fail closed, as 0.
        if [ "$(( _dl > _now + N2_GUARD_MAX_AHEAD_MS ))" = 1 ]; then
          echo "n2-addr-guard: deadline_ms=${_dl} is more than ${N2_GUARD_MAX_AHEAD_MS} ms after now_ms=${_now}: treated as expired"
          _dl=0
        fi
      }
      N2_GUARD_MAX_AHEAD_MS=60000
      # Start self-check: without /proc/uptime or a working ip applet the guard
      # cannot do its job, so it exits non-zero (the container restarts and the pod
      # turns NotReady, which shows the fault) instead of looping silently.
      _chk=$(cat /proc/uptime 2>/dev/null)
      if [ -z "${_chk}" ] || ! ip -4 addr show dev "${N2_IFACE}" >/dev/null 2>&1; then
        echo "n2-addr-guard: self-check failed (/proc/uptime or ip -4 addr show dev ${N2_IFACE}); exit 1"
        exit 1
      fi
      echo "n2-addr-guard: start: ${N2_ADDR_CIDR} on ${N2_IFACE}, deadline file ${NF_LEASE_HB_FILE}, every ${N2_GUARD_SLEEP} s"
      while :; do
        if [ "${_term}" = 1 ] && ! has_addr; then
          echo "n2-addr-guard: ${N2_ADDR_CIDR} is off ${N2_IFACE}, exit"
          exit 0
        fi
        now_ms
        read_deadline
        # Order: deadline passed, then the address is on net1, then the deadline
        # is read once more right before the delete. The AMF writes the deadline
        # before it adds the address (contract AM-1 (3)), so an address seen here
        # comes with a deadline that the last read sees.
        if [ "$(( _now > _dl ))" = 1 ] && has_addr; then
          read_deadline
          if [ "$(( _now > _dl ))" = 1 ]; then
            if ip addr del "${_cur}" dev "${N2_IFACE}"; then
              echo "n2-addr-guard: removed ${_cur} from ${N2_IFACE}: now_ms=${_now} > deadline_ms=${_dl}"
            else
              echo "n2-addr-guard: removing ${_cur} from ${N2_IFACE} failed (now_ms=${_now}, deadline_ms=${_dl}); next try in ${N2_GUARD_SLEEP} s"
            fi
          fi
        fi
        # sleep in the background: wait returns at once on SIGTERM, so the
        # trap runs without waiting for the sleep to end.
        sleep "${N2_GUARD_SLEEP}" &
        wait $!
      done
  volumeMounts:
    - name: n2-hb
      mountPath: /run/n2-hb
      readOnly: true
  resources:
    {{- toYaml ($g.resources | default dict) | nindent 4 }}
{{- end -}}

{{/*
NRF-7 (LLD-NRF-AA §9): "true" when the NRF runs on the shared store (nrf.activeActive.enabled,
or nrf.ha.mode activeActive, AD-550: firecell-5gc.nfHaMode), else "". It checks the nrf.activeActive values and fails the render on a bad combination, so
every template that asks gets the same checks. Gate AD-112: before NRF-5 (the expiry owner,
cn5g-nrf#80) and the client in CAS enforced mode two replicas were last-writer-wins on one
record, so the switch needed `preview`. With NRF-5 in the image (AD-550 D-N4-3) preview is
no longer required; the key is still accepted and ignored. An NRF image without NRF-5 sends
no SUSPENDED or NF_DEREGISTERED for a lost NF on the shared store.
Usage: {{- if include "firecell-5gc.nrfAa" . }}
*/}}
{{- define "firecell-5gc.nrfAa" -}}
{{- $aa := (.Values.nrf.activeActive | default dict) -}}
{{- if and .Values.nrf.enabled (eq (include "firecell-5gc.nfHaMode" (dict "root" . "nf" "nrf")) "activeActive") -}}
{{- if not .Values.udsf.enabled -}}
{{- fail "nrf.activeActive.enabled needs udsf.enabled: the NRF replicas keep the registry in the UDSF (NRF_SHARED_STORE=udsf)" -}}
{{- end -}}
{{- /* nrf.ha.replicas when set, else nrf.activeActive.replicas; 1-8 (fails otherwise) */ -}}
{{- $replicas := include "firecell-5gc.nfHaReplicas" (dict "root" . "nf" "nrf") -}}
{{- if and (gt (int64 $replicas) 1) .Values.nrf.fcaps.enabled (eq .Values.nrf.fcaps.intentMode "pvc") -}}
{{- fail "nrf.activeActive.replicas above 1 with nrf.fcaps.intentMode pvc: the claim oai-nrf-cm-state is ReadWriteOnce and holds one replica's CM; use intentMode configmap" -}}
{{- end -}}
{{- range $k, $v := ($aa.env | default dict) -}}
{{- if not (regexMatch "^NRF_[A-Z0-9_]+$" $k) -}}
{{- fail (printf "nrf.activeActive.env key %q: only NRF_* variables of the NRF shared store" $k) -}}
{{- end -}}
{{- if has $k (list "NRF_SHARED_STORE" "NRF_INSTANCE_ID" "NRF_UDSF_ENDPOINT" "NRF_STORE_CAS") -}}
{{- fail (printf "nrf.activeActive.env key %s: the chart sets it (instanceId, udsf.host, udsf.sbiPort, storeCas)" $k) -}}
{{- end -}}
{{- end -}}
{{- if and (kindIs "bool" $aa.storeCas) $aa.storeCas -}}
{{- fail "nrf.activeActive.storeCas true (an unquoted on, yes or true is YAML true): enforced or off (NRF_STORE_CAS)" -}}
{{- end -}}
{{- $cas := include "firecell-5gc.nrfStoreCas" . -}}
{{- if not (has $cas (list "enforced" "off")) -}}
{{- fail (printf "nrf.activeActive.storeCas %q: enforced or off (NRF_STORE_CAS)" $cas) -}}
{{- end -}}
{{- if and (eq $cas "off") (gt (int64 $replicas) 1) -}}
{{- fail (printf "nrf.activeActive.storeCas off with %v replicas: without conditional writes two NRF replicas are last-writer-wins on every write of one record; more than one replica needs enforced (AD-112 gate item 3)" $replicas) -}}
{{- end -}}
{{- /* NRF-7: NRF_STORE_CAS enforced needs the UDSF in mode cas-on before the NRF starts (else the
NRF start stops after about 11 s). The mode lives in the UDSF Redis, so the render cannot see it,
and the cas-on Job (udsf.casOnJob) is a post-install/post-upgrade hook: helm, and a Flux
HelmRelease, run it only after the new NRF pods are Ready, never before them in the same release.
So udsf.casOnJob does not count: only the operator's udsf.casOnConfirmed. */ -}}
{{- if eq $cas "enforced" -}}
{{- $ack := dig "casOnConfirmed" false (.Values.udsf | default dict) -}}
{{- if kindIs "invalid" $ack -}}{{- $ack = false -}}{{- end -}}
{{- if not (kindIs "bool" $ack) -}}
{{- fail (printf "udsf.casOnConfirmed %q: true or false (a YAML bool, not a string)" (toString $ack)) -}}
{{- end -}}
{{- if not $ack -}}
{{- fail "nrf activeActive (nrf.ha.mode activeActive or nrf.activeActive.enabled) with nrf.activeActive.storeCas enforced needs the UDSF already in mode cas-on, else every NRF replica stops after about 11 s and the release fails. udsf.casOnJob does not help in the same release: it is a post-install/post-upgrade hook and runs only after the NRF pods are Ready. First a release with udsf.casAllowed true and udsf.casOnJob.enabled true (or udsf.casAllowed true and `udsf mode cas-on --replicas <udsf.replicas>` in the UDSF pod) while the NRF stays as it is; once the mode is cas-on, set udsf.casOnConfirmed true in the release that turns NRF activeActive on (README §3.10)" -}}
{{- end -}}
{{- end -}}
{{- with $aa.instanceId -}}
{{- if not (regexMatch "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$" (toString .)) -}}
{{- fail (printf "nrf.activeActive.instanceId %q: a UUID version 4 (8-4-4-4-12 hex), as the NRF checks NRF_INSTANCE_ID" (toString .)) -}}
{{- end -}}
{{- end -}}
true
{{- end -}}
{{- end }}

{{/*
NRF-7: NRF_STORE_CAS from nrf.activeActive.storeCas; unset or empty: enforced. An unquoted
`off` is YAML false, which `default` would turn into enforced: false is read as off (true
is refused by firecell-5gc.nrfAa).
*/}}
{{- define "firecell-5gc.nrfStoreCas" -}}
{{- $v := (.Values.nrf.activeActive | default dict).storeCas -}}
{{- if kindIs "bool" $v -}}
{{- ternary "true" "off" $v -}}
{{- else -}}
{{- toString ($v | default "enforced") -}}
{{- end -}}
{{- end -}}

{{/*
NRF-7: NRF_UDSF_ENDPOINT, this chart's UDSF Service (udsf.host, udsf.sbiPort) with the
nudsf-data-mgmt v1 root; https when global.sbi.tls is on (the UDSF then serves TLS only and
the NRF's HTTP client uses the NRF's TLS files).
*/}}
{{- define "firecell-5gc.nrfUdsfEndpoint" -}}
{{- $scheme := ternary "https" "http" (.Values.global.sbi.tls.enabled | default false) -}}
{{- printf "%s://%s:%v/nudsf-data-mgmt/v1" $scheme (.Values.udsf.host | default .Values.udsf.serviceName | default "oai-udsf") (.Values.udsf.sbiPort | default 8080) -}}
{{- end }}

{{/*
NRF-7: the one NRF instance ID of all replicas (NRF_INSTANCE_ID, LLD-NRF-AA §3 reading 2):
nrf.activeActive.instanceId when set, else the ID in the live ConfigMap oai-nrf-instance
(lookup), else a new UUID v4. Without a fixed ID two replicas that start together can each
write their own (cn5g-nrf nrf_shared_store_mode.cpp FIXME(limitation)).
*/}}
{{- define "firecell-5gc.nrfInstanceId" -}}
{{- $aa := (.Values.nrf.activeActive | default dict) -}}
{{- if $aa.instanceId -}}
{{- lower (toString $aa.instanceId) -}}
{{- else -}}
{{- $old := lookup "v1" "ConfigMap" .Values.global.namespace "oai-nrf-instance" -}}
{{- if and $old $old.data (index $old.data "NRF_INSTANCE_ID") -}}
{{- index $old.data "NRF_INSTANCE_ID" -}}
{{- else -}}
{{- uuidv4 -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
LLD-REDIS-HA §9.5 (RH-24): the UDSF replica count (udsf.replicas), validated. Prints the number.
*/}}
{{- define "firecell-5gc.udsfReplicas" -}}
{{- $u := .Values.udsf -}}
{{- $n := ternary "1" (include "firecell-5gc.wholeNumber" $u.replicas) (kindIs "invalid" $u.replicas) -}}
{{- if or (not $n) (lt (int64 $n) 1) (gt (int64 $n) 8) -}}
{{- fail (printf "udsf.replicas %v: a whole number 1-8" $u.replicas) -}}
{{- end -}}
{{- if gt (int64 $n) 1 -}}
{{- if not $u.cmInRedis -}}
{{- fail (printf "udsf.replicas %v needs udsf.cmInRedis: true: each replica would keep its own ProvMnS CM overlay in its own file, so two replicas could serve different CM (LLD-REDIS-HA C-10, RH-31)" $u.replicas) -}}
{{- end -}}
{{- if and $u.fcaps.enabled (eq $u.fcaps.intentMode "pvc") -}}
{{- fail (printf "udsf.replicas %v with udsf.fcaps.intentMode pvc: the claim oai-udsf-cm-state is ReadWriteOnce and cannot serve two pods; use intentMode configmap (LLD-REDIS-HA §9.5)" $u.replicas) -}}
{{- end -}}
{{- end -}}
{{- /* AD-557 (L1b-F1): with ha.placement.mode spread the UDSF front runs 2 or more replicas.
       With one replica on the lost node, its endpoint goes and an NF taking over on the other
       node cannot renew its UDSF lease until the pod restarts elsewhere. */ -}}
{{- if and (eq (include "firecell-5gc.haSettings" . | fromJson).mode "spread") (lt (int64 $n) 2) -}}
{{- fail (printf "udsf.replicas %v with ha.placement.mode spread: set 2 or more (with udsf.cmInRedis: true), one per core node; with a single UDSF replica the loss of its node leaves no UDSF endpoint, so an NF taking over on the other node cannot renew its UDSF lease (AD-557)" $u.replicas) -}}
{{- end -}}
{{- if and ($u.casOnJob | default dict).enabled (lt (int64 (($u.casOnJob).replicas | default 1)) (int64 $n)) -}}
{{- fail (printf "udsf.casOnJob.replicas %v is below udsf.replicas %v: cas-on would pass with fewer CAS-allowed replicas than this chart runs" ($u.casOnJob).replicas $u.replicas) -}}
{{- end -}}
{{- $n -}}
{{- end }}

{{/*
Node survival (AD-547, N1-C1): the node-bound single copies of this render, as a JSON
list of "<workload>: <why>" lines. A node-bound single copy cannot move when its node
is lost (node-local data, host addresses or interfaces), so its service stops until
the node returns. Listed by NOTES.txt with ha.placement.mode spread; with
ha.placement.strict true a non-empty list fails the render. Context: root.
database.mode pxc and external take MySQL off this list. FIXME(owner: node-survival
streams): the UDSF store and UPF strategies (udsf.store.mode, upf.ha.strategy) take their
workload off this list when they land.
*/}}
{{- define "firecell-5gc.haNodeBoundSingles" -}}
{{- $v := .Values -}}
{{- $out := list -}}
{{- if eq (include "firecell-5gc.dbMode" .) "single" -}}
{{- $out = append $out "mysql (StatefulSet mysql, one copy on a node-local volume)" -}}
{{- end -}}
{{- if and $v.udsf.enabled (eq ($v.udsf.redis.mode | default "standalone") "standalone") -}}
{{- if eq ($v.udsf.redis.layout | default "standalone") "standalone" -}}
{{- $out = append $out "udsf-redis (Deployment, one copy; a move or restart starts it empty unless udsf.redis.persistence is on)" -}}
{{- else if lt (int ($v.udsf.redis.instances | default 1)) 2 -}}
{{- $out = append $out "udsf-redis (StatefulSet with one instance on a node-local volume)" -}}
{{- end -}}
{{- end -}}
{{- if and $v.upf.enabled $v.upf.hostNetwork -}}
{{- if not $v.upf.instances -}}
{{- $out = append $out "oai-upf (hostNetwork, its N3/N4/N6 interfaces on one node; no upf.instances[].ha)" -}}
{{- else -}}
{{- range $inst := $v.upf.instances -}}
{{- if not (include "firecell-5gc.upfHaOn" (dict "ctx" $ "inst" $inst)) -}}
{{- $out = append $out (printf "oai-upf%s (hostNetwork, its interfaces on one node; ha off)" ($inst.suffix | default "" | toString)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and $v.ims.enabled (eq ($v.ims.engine | default "kamailio") "kamailio") -}}
{{- $ims := list (list "ims-pcscf" $v.ims.pcscf true) (list "ims-icscf" $v.ims.icscf true) (list "ims-scscf" $v.ims.scscf true) (list "ims-cx-gateway" $v.ims.cxGateway $v.ims.cxGateway.enabled) (list "ims-pcscf-alt" $v.ims.pcscf (dig "alternative" "enabled" false $v.ims.pcscf)) -}}
{{- range $p := $ims -}}
{{- if and (index $p 2) (eq (include "firecell-5gc.flag" (list (index $p 1).hostNetwork true)) "true") -}}
{{- $out = append $out (printf "%s (hostNetwork, its host addresses on one node)" (index $p 0)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and ($v.n2front | default dict).enabled (lt (int (include "firecell-5gc.wholeNumber" $v.n2front.replicas)) 2) -}}
{{- $out = append $out "n2-front (one endpoint)" -}}
{{- end -}}
{{- toJson $out -}}
{{- end -}}

{{/*
Node survival (AD-547): checks ha.* once per render (also when no pod uses the
placement helper) and, with ha.placement.strict true, fails while a node-bound single
copy remains. Renders nothing. Context: root.
*/}}
{{- define "firecell-5gc.haPlacementCheck" -}}
{{- $s := include "firecell-5gc.haSettings" . | fromJson -}}
{{- if $s.strict -}}
{{- $singles := include "firecell-5gc.haNodeBoundSingles" . | fromJsonArray -}}
{{- if $singles -}}
{{- fail (printf "ha.placement.strict: node-bound single copies remain, so the loss of their node stops their service: %s. Give each a second copy on another node (or turn the workload off), or set ha.placement.strict false" (join "; " $singles)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  B-EPS-F1: global.sbi.clientRetry, the SBI client retry strategy (cn5g-common-src
  http_connect_retry.hpp, env SBI_CLIENT_RETRY, read once): off (default, nothing
  rendered: one attempt, as before) | once (one retry on a fresh connection after a
  connect failure, or after no answer to an idempotent request; a POST or PATCH that
  may have reached the peer is never resent). Rendered on the NFs of the registration
  and PDU session chains (AMF, AUSF, UDM, SMF); an image without the strategy ignores
  it. Context: root.
*/ -}}
{{/*
SMF-UPF-REASSOC-F1: SMF_UPF_REASSOC_INTERVAL_MS from smf.upfReassocIntervalMs
(1000-60000 ms; empty or unset renders nothing, the SMF keeps 10 s x 7 then 30 s).
*/}}
{{- define "firecell-5gc.smfUpfReassocEnv" -}}
{{- $v := dig "upfReassocIntervalMs" "" (.Values.smf | default dict) -}}
{{- if and (ne $v nil) (ne (toString $v) "") -}}
{{- $n := include "firecell-5gc.wholeNumber" $v -}}
{{- /* A quoted number: decimal digits without a leading zero (int64 would read "02000" as octal). */ -}}
{{- if and (not $n) (kindIs "string" $v) (regexMatch "^[1-9][0-9]*$" $v) -}}{{- $n = $v -}}{{- end -}}
{{- if or (not $n) (lt (int64 $n) 1000) (gt (int64 $n) 60000) -}}
{{- fail (printf "smf.upfReassocIntervalMs %v: a whole number 1000-60000 ms (SMF_UPF_REASSOC_INTERVAL_MS)" $v) -}}
{{- end -}}
# PFCP reassociation cadence of configured UPFs (smf.upfReassocIntervalMs, SMF-UPF-REASSOC-F1)
- name: SMF_UPF_REASSOC_INTERVAL_MS
  value: {{ int64 $n | toString | quote }}
{{- end -}}
{{- end -}}

{{/*
B-EPS-F1 (P0-SB-2a-r3b-1-1215): global.sbi.nodeLocalServices, a list of NF names (ausf, udm,
udsf, eir; nrf since AMF-NRF-DEADBACKEND-F1) whose Service gets internalTrafficPolicy Local: a caller reaches only the copy on
its own node, so while a lost node's pods are still endpoints (until the node controller marks
them, ~16 s on fc-ha) no SBI call goes to them. Unset or empty (default): nothing rendered,
the Services stay Cluster as before. Only NFs whose every pod serves: ausf, udm and eir with
<nf>.ha.mode activeActive, the UDSF with udsf.replicas 2 or more, the NRF with
nrf.activeActive and 2 or more replicas (one NRF instance on the UDSF shared store: every
replica serves), and the UDR with udr.ha.mode activeActive (D-80 U-3). The warm-standby NFs (udr in warmStandby,
nef, pcf, nssf) stay Cluster: their one Ready endpoint is the holder, so a node-local Service
would give the other node no endpoint; in a node loss their holder is on the survivor and no
dead endpoint is left behind.
FIXME(SBI-NODE-LOCAL-F1): no fallback. While the local pod of a listed NF is not Ready (its
rolling update, a crash, or both copies on one node: the activeActive anti-affinity is only
preferred), calls from that node to it fail until it is Ready. The render cannot check that
every node with a caller (AMF, AUSF, SMF, UDM, n2front, the post-flight Job, the NMS MnS; for
the NRF every NF, the IMS rx-n5-iwf and the NMS MnS on oai-nrf) also runs a copy: a caller on a node without one (for example the witness node, if a pod tolerates
its taint) gets no answer.
LIM-94: global.sbi.nodeLocalTraffic PreferSameNode (default Local) gives the listed Services
trafficDistribution PreferSameNode instead: the copy on the caller's node, and another node's
while the caller's node has none (its rolling update, a crash), which closes the gap above.
Kubernetes 1.35 or later (GA there; refused below). FIXME(LIM-94): inert, and then worse than
Local (the ~16 s dead-node window above returns: the Service behaves as Cluster), unless the
service proxy implements it: Cilium only with kube-proxy replacement and
loadBalancer.serviceTopology=true (default false); cilium#48348 (terminating backends dropped
with service topology, reported on 1.20.1) to be checked on the cluster's version.
Usage: include "firecell-5gc.sbiNodeLocal" (dict "root" . "nf" "ausf") -> "Local",
"PreferSameNode" or "".
*/}}
{{- define "firecell-5gc.sbiNodeLocal" -}}
{{- $root := .root -}}
{{- $traffic := include "firecell-5gc.sbiNodeLocalTraffic" $root -}}
{{- $l := dig "sbi" "nodeLocalServices" list ($root.Values.global | default dict) -}}
{{- if kindIs "invalid" $l -}}{{- $l = list -}}{{- end -}}
{{- if not (kindIs "slice" $l) -}}
{{- fail (printf "global.sbi.nodeLocalServices must be a list of NF names (ausf, udm, udsf, eir, nrf, udr), got %v" $l) -}}
{{- end -}}
{{- range $l -}}
{{- if not (has (toString .) (list "ausf" "udm" "udsf" "eir" "nrf" "udr")) -}}
{{- fail (printf "global.sbi.nodeLocalServices: %q is not one of ausf, udm, udsf, eir, nrf, udr (a warm-standby NF such as nef, pcf or nssf has one Ready endpoint, the holder: a node-local Service would leave the other node without an endpoint)" (toString .)) -}}
{{- end -}}
{{- end -}}
{{- if has .nf $l -}}
{{- if eq .nf "udsf" -}}
{{- if lt (int64 (include "firecell-5gc.udsfReplicas" $root)) 2 -}}
{{- fail "global.sbi.nodeLocalServices udsf needs udsf.replicas 2 or more (one UDSF per node): with one UDSF a node without it would get no answer" -}}
{{- end -}}
{{- else if eq .nf "nrf" -}}
{{- /* AMF-NRF-DEADBACKEND-F1: nrf.activeActive (every replica serves the one NRF
       instance on the UDSF shared store) with 2 or more replicas, one per node */ -}}
{{- if ne (include "firecell-5gc.nfHaMode" (dict "root" $root "nf" "nrf")) "activeActive" -}}
{{- fail "global.sbi.nodeLocalServices nrf needs nrf.activeActive (a serving NRF replica per node): a node without one would get no answer" -}}
{{- end -}}
{{- if lt (int64 (include "firecell-5gc.nfHaReplicas" (dict "root" $root "nf" "nrf"))) 2 -}}
{{- fail "global.sbi.nodeLocalServices nrf needs 2 or more NRF replicas (one per node): with one NRF a node without it would get no answer" -}}
{{- end -}}
{{- else -}}
{{- $mode := include "firecell-5gc.nfHaMode" (dict "root" $root "nf" .nf) -}}
{{- if ne $mode "activeActive" -}}
{{- fail (printf "global.sbi.nodeLocalServices %s needs %s.ha.mode activeActive (a serving copy per node), not %s: a node without one of its pods would get no answer" .nf .nf $mode) -}}
{{- end -}}
{{- end -}}
{{- if eq $traffic "PreferSameNode" -}}
{{- if not (semverCompare ">=1.35.0-0" $root.Capabilities.KubeVersion.Version) -}}
{{- fail (printf "global.sbi.nodeLocalTraffic PreferSameNode needs Kubernetes 1.35 or later (trafficDistribution PreferSameNode is GA there), got %s; with helm template pass --kube-version" $root.Capabilities.KubeVersion.Version) -}}
{{- end -}}
{{- end -}}
{{- $traffic -}}
{{- end -}}
{{- end -}}

{{/*
LIM-94: global.sbi.nodeLocalTraffic, how the Services of global.sbi.nodeLocalServices keep a call
on the caller's node: Local (default, unset: internalTrafficPolicy Local) or PreferSameNode
(trafficDistribution PreferSameNode). Checked on every render. -> "Local" or "PreferSameNode".
*/}}
{{- define "firecell-5gc.sbiNodeLocalTraffic" -}}
{{- $v := dig "sbi" "nodeLocalTraffic" "Local" (.Values.global | default dict) -}}
{{- if kindIs "invalid" $v -}}{{- $v = "Local" -}}{{- end -}}
{{- if not (has (toString $v) (list "Local" "PreferSameNode")) -}}
{{- fail (printf "global.sbi.nodeLocalTraffic must be Local or PreferSameNode (got %v)" $v) -}}
{{- end -}}
{{- toString $v -}}
{{- end -}}

{{- define "firecell-5gc.sbiClientRetryEnv" -}}
{{- $v := dig "sbi" "clientRetry" "off" (.Values.global | default dict) -}}
{{- if kindIs "bool" $v -}}
{{- fail (printf "global.sbi.clientRetry must be off or once (got the boolean %v: YAML 1.1 reads an unquoted off as false; quote it)" $v) -}}
{{- end -}}
{{- $v = toString $v -}}
{{- if not (has $v (list "off" "once")) -}}
{{- fail (printf "global.sbi.clientRetry must be off or once (got %q)" $v) -}}
{{- end -}}
{{- if eq $v "once" -}}
# SBI client retry (global.sbi.clientRetry, B-EPS-F1)
- name: SBI_CLIENT_RETRY
  value: "once"
{{- end -}}
{{- end -}}



{{/*
LIM-156: the SMF's AMF seat routes (cn5g-smf#425), with amf.activeActive.smfSeatRouting on.
Returns YAML {service, seats}, or "" when the key is unset, off or false.
- service: the apiRoot the AMF uses in its callbacks and the SMF in N1N2MessageTransfer
  (nfs.amf.host oai-amf, SBI port 8080 in the shared config), "<scheme>://oai-amf:8080".
- seats: "<scheme>://<statefulSetName>-<n>.<headlessServiceName>:8080", one per AMF seat
  (the StatefulSet's replicas: the seat pointers list), comma-separated.
The SMF resends an AMF request that never reached its target to a seat that is not held,
so a lost seat's still-ready Service endpoint costs one connect, not the request.
Refusals: AMF active-active off or one seat (nothing to route to); smf.hostNetwork (the
SMF config then names the AMF by its cluster FQDN and the host's resolver lacks the pod
search list); global.sbi.tls.enabled (FIXME(LIM-156): the AMF certificate does not hold
the seat names on this chart line, so the SMF could not verify a seat).
*/}}
{{- define "firecell-5gc.smfAmfSeatRoutes" -}}
{{- $aa := .Values.amf.activeActive | default dict -}}
{{- $sw := $aa.smfSeatRouting -}}
{{- if not (kindIs "invalid" $sw) -}}
{{- if not (has (toString $sw) (list "on" "true" "off" "false")) -}}
{{- fail (printf "amf.activeActive.smfSeatRouting %v: on or off (LIM-156)" $sw) -}}
{{- end -}}
{{- if has (toString $sw) (list "on" "true") -}}
{{- if not (and .Values.amf.enabled .Values.smf.enabled (include "firecell-5gc.amfAaWorkload" .)) -}}
{{- fail "amf.activeActive.smfSeatRouting on needs amf.enabled, smf.enabled and amf.activeActive.enabled: the SMF routes to the AMF seat pods (LIM-156)" -}}
{{- end -}}
{{- $n := len (splitList "," (include "firecell-5gc.amfAaSeats" . | fromYaml).pointers) -}}
{{- if lt $n 2 -}}
{{- fail (printf "amf.activeActive.smfSeatRouting on needs 2 or more AMF seats (amf.activeActive.seats has %d) (LIM-156)" $n) -}}
{{- end -}}
{{- if .Values.smf.hostNetwork -}}
{{- fail "amf.activeActive.smfSeatRouting on is refused with smf.hostNetwork: the SMF config then names the AMF by its cluster FQDN, and the host resolver does not resolve the short seat names (LIM-156)" -}}
{{- end -}}
{{- if .Values.global.sbi.tls.enabled -}}
{{- fail "amf.activeActive.smfSeatRouting on is refused with global.sbi.tls.enabled: the AMF certificate does not hold the seat names, so the SMF could not verify a seat (FIXME(LIM-156))" -}}
{{- end -}}
{{- $sts := $aa.statefulSetName | default "oai-amf-aa" -}}
{{- $hs := $aa.headlessServiceName | default "oai-amf-aa" -}}
{{- $seats := list -}}
{{- range $i := until $n -}}
{{- $seats = append $seats (printf "http://%s-%d.%s:8080" $sts $i $hs) -}}
{{- end }}
service: "http://oai-amf:8080"
seats: {{ join "," $seats | quote }}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  TNLA G1 (accelleran/cn5g-n2-front#68) and LIM-247: in multi-TNLA mode the logic (n2f)
  gets the holder's UDSF as N2F_UDSF_* (URI, LIM-146 fallback URI, TLS files, RPC
  timeout). In n2f that starts:
  - the NG-C image store: the gNBs' NG-C images, so an endpoint that gets an added TNLA
    for an instance another endpoint set up binds it from that image (MULTI-TNLA §5.3
    B1). An image write follows each NG Setup and RCU ACK (up to N2F_NGC_WRITE_BUDGET_MS,
    default 1000 ms), and a restarted logic holds until it has read the images
    (N2F_IMAGE_HOLD_MAX_MS);
  - the endpoint lease poll of the TNLA view (the peer endpoint leases
    n2front.{site}.seat-N, read only): a peer is advertised only while its lease is held,
    and again when it comes back. Without that view every peer counts as live: a peer was
    advertised before its endpoint served (LIM-245), and one that came back was never
    advertised again (LIM-247).
  The seat lease poll stays on N2F_SEAT_UDSF_* (multi needs n2front.seatWatch true, and
  N2F_SEAT_UDSF_URI wins over N2F_UDSF_* in n2f). The logic takes no lease. Never
  together with N2F_NGC_UDSF_*: n2f refuses both at once (exit 2). Context: root.
*/ -}}
{{- define "firecell-5gc.n2frontNgcStoreEnv" -}}
# N2 multi-TNLA (TNLA G1, LIM-247): the holder's UDSF for the NG-C image store and the endpoint lease poll.
- name: N2F_UDSF_URI
  value: {{ printf "%s://%s:%v" (ternary "https" "http" .Values.global.sbi.tls.enabled) (.Values.udsf.host | default .Values.udsf.serviceName | default "oai-udsf") (.Values.udsf.sbiPort | default 8080) | quote }}
{{- if .Values.global.sbi.tls.enabled }}
- name: N2F_UDSF_TLS_CA
  value: /etc/firecell/sbi-tls/ca.crt
{{- if .Values.global.sbi.tls.requireClientCert }}
- name: N2F_UDSF_TLS_CERT
  value: /etc/firecell/sbi-tls/tls.crt
- name: N2F_UDSF_TLS_KEY
  value: /etc/firecell/sbi-tls/tls.key
{{- end }}
{{- end }}
{{- with include "firecell-5gc.udsfFallbackUri" . }}
# LIM-146: as the holder's N2F_UDSF_FALLBACK_URI.
- name: N2F_UDSF_FALLBACK_URI
  value: {{ . | quote }}
{{- end }}
{{- with (.Values.n2front | default dict).udsfRpcTimeoutMs }}
- name: N2F_UDSF_RPC_TIMEOUT_MS
  value: {{ include "firecell-5gc.wholeNumber" . | quote }}
{{- end }}
{{- end -}}

{{- /*
  LIM-236: global.sbi.endpointFailover, the SBI client's dead-endpoint failover
  (cn5g-common-src fix/sbi-endpoint-failover; env contract from the SMF side):
  - enabled (default false): nothing rendered while off;
  - targets: the SBI targets that get a headless Service <service>-sbi-eps
    (clusterIP None, publishNotReadyAddresses false, the same selector as the
    ClusterIP SBI Service, the container ports): amf, smf, pcf, udm, udr, ausf,
    nssf, nef, udsf (default all; the NRF comes later);
  - clients: the NFs whose image carries the endpoints strategy. Only they get
    SBI_CLIENT_RETRY=endpoints, SBI_CLIENT_ENDPOINTS and
    SBI_CLIENT_CONNECT_TIMEOUT_MS: an image without it reads "endpoints" as
    invalid, i.e. off, which would drop global.sbi.clientRetry once. Every other
    NF keeps global.sbi.clientRetry as before. One of amf, ausf, udm, smf, pcf,
    udr, nef, nssf;
  - connectTimeoutMs (optional, 50-30000): SBI_CLIENT_CONNECT_TIMEOUT_MS. Unset
    (default): not rendered, the client's own connect timeout. It applies to every
    call of the client, its UDSF calls included, so a pool that times those
    calls itself leaves it unset;
  - endpointDownMs (optional, 1000-600000): SBI_CLIENT_ENDPOINT_DOWN_MS (the
    client skips a failed pod IP this long; unset: its default 10000).
  SBI_CLIENT_ENDPOINTS: comma-separated <authority>=<headless>:<container port>,
  for the short Service name and its FQDN (<name>.<ns>.svc.<clusterDomain>, default
  cluster.local; a URI with another domain matches no entry and keeps "once"), each
  SBI Service port (the authority as the NFs' URIs give it), the target the
  container port (a headless name resolves to pod IPs: no Service port remap;
  oai-udr 80 -> 8080).
*/ -}}
{{- define "firecell-5gc.sbiEpsAllTargets" -}}amf smf pcf udm udr ausf nssf nef udsf{{- end -}}
{{- define "firecell-5gc.sbiEpsAllClients" -}}amf ausf udm smf pcf udr nef nssf{{- end -}}

{{- /* The settings, checked: JSON {enabled, targets[], clients[], connectTimeoutMs, endpointDownMs}. Context: root. */ -}}
{{- define "firecell-5gc.sbiEpsSettings" -}}
{{- $c := dig "sbi" "endpointFailover" dict (.Values.global | default dict) | default dict -}}
{{- $on := $c.enabled | default false -}}
{{- if not (kindIs "bool" $on) -}}
{{- fail (printf "global.sbi.endpointFailover.enabled must be true or false, got %v" $on) -}}
{{- end -}}
{{- $allT := splitList " " (include "firecell-5gc.sbiEpsAllTargets" .) -}}
{{- $allC := splitList " " (include "firecell-5gc.sbiEpsAllClients" .) -}}
{{- $t := $allT -}}
{{- if hasKey $c "targets" -}}{{- $t = $c.targets | default list -}}{{- end -}}
{{- $cl := $c.clients | default list -}}
{{- range list (list "targets" $t $allT) (list "clients" $cl $allC) -}}
{{- $name := index . 0 -}}{{- $l := index . 1 -}}{{- $ok := index . 2 -}}
{{- if not (kindIs "slice" $l) -}}
{{- fail (printf "global.sbi.endpointFailover.%s must be a list of NF names, got %v" $name $l) -}}
{{- end -}}
{{- range $l -}}
{{- if not (has (toString .) $ok) -}}
{{- fail (printf "global.sbi.endpointFailover.%s: %q is not one of %s" $name (toString .) (join ", " $ok)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $ctn := "" -}}
{{- if and (hasKey $c "connectTimeoutMs") (ne (toString $c.connectTimeoutMs) "") -}}
{{- $ctn = include "firecell-5gc.wholeNumber" $c.connectTimeoutMs -}}
{{- if or (not $ctn) (lt (int64 $ctn) 50) (gt (int64 $ctn) 30000) -}}
{{- fail (printf "global.sbi.endpointFailover.connectTimeoutMs %v: a whole number 50-30000 (SBI_CLIENT_CONNECT_TIMEOUT_MS)" $c.connectTimeoutMs) -}}
{{- end -}}
{{- end -}}
{{- $dn := "" -}}
{{- if and (hasKey $c "endpointDownMs") (ne (toString $c.endpointDownMs) "") -}}
{{- $dn = include "firecell-5gc.wholeNumber" $c.endpointDownMs -}}
{{- if or (not $dn) (lt (int64 $dn) 1000) (gt (int64 $dn) 600000) -}}
{{- fail (printf "global.sbi.endpointFailover.endpointDownMs %v: a whole number 1000-600000 (SBI_CLIENT_ENDPOINT_DOWN_MS)" $c.endpointDownMs) -}}
{{- end -}}
{{- end -}}
{{- if $on -}}
{{- /* smf.hostNetwork: oai-smf has no selector (manual Endpoints on cni0), so a
       headless Service with its selector would not list the same address. */ -}}
{{- if and (has "smf" $t) (.Values.smf.hostNetwork | default false) -}}
{{- fail "global.sbi.endpointFailover.targets smf: smf.hostNetwork gives oai-smf manual Endpoints (no selector), which a headless Service cannot copy; leave smf out of targets" -}}
{{- end -}}
{{- /* The UDSF while node-local (global.sbi.nodeLocalServices udsf: internalTrafficPolicy
       Local, or trafficDistribution PreferSameNode): its lease clients must reach their
       own node's copy, then the LIM-146 fallback <serviceName>-cluster. A headless list
       would name every UDSF pod and the fallback name is not in it. */ -}}
{{- if and (has "udsf" $t) (include "firecell-5gc.sbiNodeLocal" (dict "root" . "nf" "udsf")) -}}
{{- fail "global.sbi.endpointFailover.targets udsf: the UDSF Service is node-local (global.sbi.nodeLocalServices udsf), and a headless list would send its clients to every UDSF pod, past their own node's copy and the LIM-146 fallback; leave udsf out of targets" -}}
{{- end -}}
{{- /* global.sbi.nodeLocalServices keeps a caller on its own node's copy; the
       headless list names every Ready pod, so the two would route differently. */ -}}
{{- $nl := dig "sbi" "nodeLocalServices" list (.Values.global | default dict) | default list -}}
{{- range $t -}}
{{- if has (toString .) $nl -}}
{{- fail (printf "global.sbi.endpointFailover.targets %s is also in global.sbi.nodeLocalServices: the headless list ignores internalTrafficPolicy Local, so the client would reach the copies on other nodes; use one or the other" (toString .)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $cd := toString ($c.clusterDomain | default "cluster.local") -}}
{{- if not (regexMatch "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$" $cd) -}}
{{- fail (printf "global.sbi.endpointFailover.clusterDomain %q: a DNS domain such as cluster.local (the FQDN form <service>.<namespace>.svc.<clusterDomain> in SBI_CLIENT_ENDPOINTS)" $cd) -}}
{{- end -}}
{{- dict "enabled" $on "targets" $t "clients" $cl "connectTimeoutMs" $ctn "endpointDownMs" $dn "clusterDomain" $cd | toJson -}}
{{- end -}}

{{- /* Whether the target nf gets its headless Service: "true" or "". Context: dict root nf. */ -}}
{{- define "firecell-5gc.sbiEpsTarget" -}}
{{- $s := include "firecell-5gc.sbiEpsSettings" .root | fromJson -}}
{{- if and $s.enabled (has .nf $s.targets) -}}true{{- end -}}
{{- end -}}

{{- /* The ClusterIP SBI Service of a target, its SBI Service ports and their
       container ports: JSON {name, enabled, ports: [[servicePort, containerPort]]}. Context: dict root nf. */ -}}
{{- define "firecell-5gc.sbiEpsTargetInfo" -}}
{{- $v := .root.Values -}}
{{- $nf := .nf -}}
{{- $name := printf "oai-%s" $nf -}}
{{- $en := (index $v $nf | default dict).enabled | default false -}}
{{- $ports := list (list 80 80) (list 8080 8080) -}}
{{- if eq $nf "udr" -}}
{{- $ports = list (list 80 8080) (list 8080 8080) -}}
{{- else if eq $nf "nssf" -}}
{{- $p1 := int64 $v.nssf.config.http1Port -}}{{- $p2 := int64 $v.nssf.config.http2Port -}}
{{- $ports = list (list $p1 $p1) (list $p2 $p2) -}}
{{- else if eq $nf "nef" -}}
{{- $p1 := int64 $v.nef.config.sbiPort -}}{{- $p2 := int64 $v.nef.config.sbiHttp2Port -}}
{{- $ports = list (list $p1 $p1) (list $p2 $p2) -}}
{{- else if eq $nf "udsf" -}}
{{- $name = $v.udsf.serviceName -}}
{{- $p := int64 $v.udsf.sbiPort -}}
{{- $ports = list (list 80 $p) (list $p $p) -}}
{{- end -}}
{{- dict "name" $name "enabled" $en "ports" $ports | toJson -}}
{{- end -}}

{{- /* SBI_CLIENT_ENDPOINTS over the enabled targets. Context: root. */ -}}
{{- define "firecell-5gc.sbiEpsEndpoints" -}}
{{- $root := . -}}
{{- $s := include "firecell-5gc.sbiEpsSettings" . | fromJson -}}
{{- $out := list -}}
{{- range $s.targets -}}
{{- $i := include "firecell-5gc.sbiEpsTargetInfo" (dict "root" $root "nf" (toString .)) | fromJson -}}
{{- if $i.enabled -}}
{{- $eps := printf "%s-sbi-eps" $i.name -}}
{{- range list $i.name (printf "%s.%s.svc.%s" $i.name $root.Values.global.namespace $s.clusterDomain) -}}
{{- $host := . -}}
{{- range $i.ports -}}
{{- $out = append $out (printf "%s:%d=%s:%d" $host (int64 (index . 0)) $eps (int64 (index . 1))) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $out | uniq | join "," -}}
{{- end -}}

{{- /* The SBI client env of an NF: with the failover on and nf in clients, the
       endpoints strategy; otherwise global.sbi.clientRetry as before on the NFs
       that had it (amf, ausf, udm, smf), nothing on the others. Context: dict root nf. */ -}}
{{- define "firecell-5gc.sbiClientEnv" -}}
{{- $s := include "firecell-5gc.sbiEpsSettings" .root | fromJson -}}
{{- if and $s.enabled (has .nf $s.clients) -}}
# SBI client dead-endpoint failover (global.sbi.endpointFailover, LIM-236)
- name: SBI_CLIENT_RETRY
  value: "endpoints"
- name: SBI_CLIENT_ENDPOINTS
  value: {{ include "firecell-5gc.sbiEpsEndpoints" .root | quote }}
{{- if $s.connectTimeoutMs }}
- name: SBI_CLIENT_CONNECT_TIMEOUT_MS
  value: {{ $s.connectTimeoutMs | toString | quote }}
{{- end }}
{{- if $s.endpointDownMs }}
- name: SBI_CLIENT_ENDPOINT_DOWN_MS
  value: {{ $s.endpointDownMs | toString | quote }}
{{- end }}
{{- else if has .nf (list "amf" "ausf" "udm" "smf") -}}
{{- include "firecell-5gc.sbiClientRetryEnv" .root -}}
{{- end -}}
{{- end -}}

{{- /* The headless Service <name>-sbi-eps of a target (LIM-236). selector: the
       ClusterIP SBI Service's selector, rendered by its own template (the same
       keys). Context: dict root nf selector. */ -}}
{{- define "firecell-5gc.sbiEpsService" -}}
{{- if include "firecell-5gc.sbiEpsTarget" (dict "root" .root "nf" .nf) -}}
{{- $i := include "firecell-5gc.sbiEpsTargetInfo" (dict "root" .root "nf" .nf) | fromJson }}
---
# LIM-236: the SBI client's endpoint list for {{ $i.name }} (SBI_CLIENT_ENDPOINTS): the
# Ready pods only, the same selector as {{ $i.name }}, the container port(s)
apiVersion: v1
kind: Service
metadata:
  name: {{ $i.name }}-sbi-eps
  namespace: {{ .root.Values.global.namespace }}
  labels:
    {{- include "firecell-5gc.labels" .root | nindent 4 }}
    app: {{ $i.name }}
    tier: core-network
    firecell.io/purpose: sbi-endpoints
spec:
  clusterIP: None
  publishNotReadyAddresses: false
  ports:
    {{- $seen := list }}
    {{- range $i.ports }}
    {{- $cp := int64 (index . 1) }}
    {{- if not (has $cp $seen) }}
    {{- $seen = append $seen $cp }}
    - name: sbi-{{ $cp }}
      port: {{ $cp }}
      targetPort: {{ $cp }}
      protocol: TCP
    {{- end }}
    {{- end }}
  selector:
    {{- .selector | nindent 4 }}
{{- end -}}
{{- end -}}
