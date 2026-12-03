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
checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
checksum/healthz: {{ include (print $.Template.BasePath "/healthz-configmap.yaml") . | sha256sum }}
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
initialDelaySeconds guess). failureThreshold x 1 s is the start-up budget
(default 60 s: the AMF/SMF writer-lease acquire budget is 30 s, plus the UDSF
restore). The probe reads the static file the sidecar publishes (busybox httpd),
so it runs no check per probe.
*/}}
{{- define "firecell-5gc.nfStartupProbe" -}}
startupProbe:
  httpGet:
    path: {{ .path | default "/health" }}
    port: {{ .healthPort | default 9090 }}
  periodSeconds: 1
  failureThreshold: {{ .failureThreshold | default 60 }}
  timeoutSeconds: 1
{{- end -}}

{{/*
Init container that waits for NRF to be ready.
*/}}
{{- define "firecell-5gc.waitForNrf" -}}
{{- if .Values.nrf.enabled -}}
- name: wait-for-nrf
  image: {{ .Values.global.busyboxImage | default (printf "%s/busybox:stable" .Values.global.imageRegistry) }}
  imagePullPolicy: {{ .Values.global.imagePullPolicy }}
  command:
    - /bin/sh
    - -c
    - |
      NRF_PORT="{{ .Values.nrf.sbiPort | default 8080 }}"
      NS="{{ .Values.global.namespace }}"
      echo "Waiting for NRF HTTP port ${NRF_PORT}..."
      until false; do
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
Sidecar that serves /health (default port 9090) with busybox httpd.
Runs /scripts/check.sh every 2 s; /health returns 200 if it exited 0, 404 otherwise.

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
  - the file is missing or unreadable: not Ready (fail closed).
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

Usage:
  {{- include "firecell-5gc.healthzSidecar" (dict "Values" .Values "nfName" "amf" "healthPath" "/namf-comm/v1/health") | nindent 8 }}
*/}}
{{- define "firecell-5gc.healthzSidecar" -}}
{{- $healthPort := .healthPort | default 9090 }}
{{- $omitHealthzPort := .omitContainerPort | default false }}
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
        while true; do
          {{- if .leaseLabelsFile }}
          # W3H: _nh=1 when the labels file is readable and has no holder line.
          # A missing or unreadable file counts as the holder (fail closed).
          _nh=0
          if [ -r "${LEASE_LABELS_FILE}" ] && ! grep -Fqx "${LEASE_HOLDER_LINE}" "${LEASE_LABELS_FILE}"; then
            _nh=1
          fi
          # _ans=1: no answered file configured (as before), or it is at most 30 s
          # old (the last lease attempt was answered "held by another").
          _ans=1
          if [ -n "${STANDBY_ANSWERED_FILE:-}" ]; then
            _ans=0
            if [ -e "${STANDBY_ANSWERED_FILE}" ]; then
              _aa=$(( $(date +%s) - $(stat -c %Y "${STANDBY_ANSWERED_FILE}" 2>/dev/null || echo 0) ))
              if [ "${_aa}" -ge 0 ] && [ "${_aa}" -le 30 ]; then _ans=1; fi
            fi
          fi
          if sh /scripts/check.sh >/dev/null 2>&1; then
            echo OK > /tmp/www/.health && mv /tmp/www/.health /tmp/www/health
            echo OK > /tmp/www/.alive && mv /tmp/www/.alive /tmp/www/alive
            # /ready: healthy AND (not the holder and answered, OR the NF published the marker)
            if { [ "${_nh}" = 1 ] && [ "${_ans}" = 1 ]; } || { [ "${_nh}" = 0 ] && [ -e "${READY_FILE}" ]; }; then
              echo OK > /tmp/www/.ready && mv /tmp/www/.ready /tmp/www/ready
            else
              rm -f /tmp/www/ready
            fi
          else
            rm -f /tmp/www/health
            # /alive: a waiting or starting NF touches STANDBY_FILE (lease polls, restore)
            _age=999
            if [ -n "${STANDBY_FILE:-}" ] && [ -e "${STANDBY_FILE}" ]; then
              _age=$(( $(date +%s) - $(stat -c %Y "${STANDBY_FILE}" 2>/dev/null || echo 0) ))
            fi
            if [ "${_age}" -ge 0 ] && [ "${_age}" -le 30 ]; then
              echo OK > /tmp/www/.alive && mv /tmp/www/.alive /tmp/www/alive
            else
              rm -f /tmp/www/alive
            fi
            # /ready without /health: only a pod without the holder label, while alive
            # and while its last lease attempt was answered (standby answered file)
            if [ "${_nh}" = 1 ] && [ "${_ans}" = 1 ] && [ -e /tmp/www/alive ]; then
              echo OK > /tmp/www/.ready && mv /tmp/www/.ready /tmp/www/ready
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
              _age=$(( $(date +%s) - $(stat -c %Y "${STANDBY_FILE}" 2>/dev/null || echo 0) ))
            fi
            if [ "${_age}" -ge 0 ] && [ "${_age}" -le 30 ]; then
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
      exec busybox httpd -f -p {{ $healthPort }} -h /tmp/www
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
      readOnly: true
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
      cpu: 10m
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
{{- end }}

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
Init container that waits for MySQL to be ready.
HostNetwork IMS (Kamailio/Cx): set ims.mysqlHost to a node/external IP — ClusterIP
"mysql" is unreachable from hostNetwork pods.
*/}}
{{- define "firecell-5gc.waitForMysql" -}}
{{- $dbHost := .Values.ims.mysqlHost | default .Values.coreConfig.database.host | default "mysql" -}}
{{- $dbPort := .Values.coreConfig.database.port | default 3306 -}}
- name: wait-for-mysql
  image: {{ .Values.global.busyboxImage | default (printf "%s/busybox:stable" .Values.global.imageRegistry) }}
  imagePullPolicy: {{ .Values.global.imagePullPolicy }}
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
{{- if and $existing $existing.data (hasKey $existing.data .key) -}}
{{- index $existing.data .key | b64dec -}}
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
"true" when the chart renders the NMS SBI client certificate (Secret nms.sbiClientCert.secretName in
nms.namespace, templates/sbi-security/generated.yaml): global.sbi.tls on with source helm,
nms.sbiClientCert.enabled, and the NMS namespace exists (lookup). The Secret cannot be created in a
namespace that does not exist, and the core install must not fail for it: it is skipped, NOTES.txt
says so, and a helm upgrade after the NMS namespace exists renders it. helm template and a client
dry run cannot look up, so they never render it.
*/}}
{{- define "firecell-5gc.nmsSbiClientCertRendered" -}}
{{- $sbi := .Values.global.sbi -}}
{{- $c := (.Values.nms).sbiClientCert | default dict -}}
{{- if and $sbi.tls.enabled (eq $sbi.tls.source "helm") $c.enabled -}}
{{- if lookup "v1" "Namespace" "" (include "firecell-5gc.nmsNamespace" .) -}}
true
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
5.8.1), also its NRF profile fqdn. Unset or "": not written, the Node ID is the N4 IPv4 address (as before).
The SMF compares the Node ID with its upfs[].host / upf_pool[].host exactly, so the SMF side renders the
same string (firecell-5gc.upfPfcpHost); the SMF resolves it for N4, so it has to resolve to the UPF's N4
address. Only for the single UPF (not upf.instances[]), and upf.pfcpHost must be unset or the same string.
The UPF does not start on a value its PFCP encoder cannot carry, so the render fails first: 3 to 253
characters, labels of 1 to 63 letters, digits or '-' (not at either end), last label not all digits (so no
IPv4 address; IPv6 fails the character set). Called with the root values ($v).
*/}}
{{- define "firecell-5gc.upfPfcpNodeIdFqdn" -}}
{{- $f := toString (.upf.pfcpNodeIdFqdn | default "") -}}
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

{{/* dict: ctx (root), nf. The Service an NF's SBI certificate is issued for (its commonName). */}}
{{- define "firecell-5gc.sbiCertService" -}}
{{- if eq .nf "udsf" -}}
{{- .ctx.Values.udsf.serviceName | default "oai-udsf" -}}
{{- else if eq .nf "rx-n5-iwf" -}}
ims-rx-n5-iwf
{{- else -}}
{{- printf "oai-%s" .nf -}}
{{- end -}}
{{- end }}

{{/*
dict: ctx (root), nf. The DNS names of an NF's SBI certificate (a YAML list): the Service in its
short and namespace forms. The NFs dial the UDSF by udsf.host (shared config nfs.udsf.host), which
may differ from the Service name: it must be in the certificate too.
*/}}
{{- define "firecell-5gc.sbiCertDnsNames" -}}
{{- $ns := .ctx.Values.global.namespace -}}
{{- $svc := include "firecell-5gc.sbiCertService" . -}}
{{- $names := list $svc -}}
{{- if and (eq .nf "udsf") .ctx.Values.udsf.host (ne .ctx.Values.udsf.host $svc) -}}
{{- $names = append $names .ctx.Values.udsf.host -}}
{{- end -}}
{{- range $n := $names }}
- {{ $n }}
- {{ $n }}.{{ $ns }}
- {{ $n }}.{{ $ns }}.svc
- {{ $n }}.{{ $ns }}.svc.cluster.local
{{- end }}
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
Usage (pod spec at indent 6):
  {{- include "firecell-5gc.placement" (dict "root" $ "nf" $.Values.amf "indent" 6) }}
  {{- include "firecell-5gc.placement" (dict "root" $ "nf" (dig "pcscf" dict $.Values.ims) "parent" $.Values.ims "indent" 6) }}
*/}}
{{/*
Warm standby (fast-recovery Q4, WS-6): the NF values with one more REQUIRED
podAntiAffinity term on kubernetes.io/hostname for its own pods (app label),
added to the NF's affinity (or, when it has none, global.affinity), so the
two replicas never share a node. Input: dict root, nf, app. Output: YAML of
the NF values, to pass to firecell-5gc.placement as nf.
*/}}
{{- define "firecell-5gc.warmStandbyPlacementNf" -}}
{{- $nf := deepCopy (.nf | default dict) -}}
{{- $aff := dict -}}
{{- if and (hasKey $nf "affinity") $nf.affinity -}}
{{- $aff = deepCopy $nf.affinity -}}
{{- else if .root.Values.global.affinity -}}
{{- $aff = deepCopy .root.Values.global.affinity -}}
{{- end -}}
{{- $paa := get $aff "podAntiAffinity" | default dict -}}
{{- $req := get $paa "requiredDuringSchedulingIgnoredDuringExecution" | default list -}}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app" .app)) -}}
{{- $_ := set $paa "requiredDuringSchedulingIgnoredDuringExecution" (append $req $term) -}}
{{- $_ := set $aff "podAntiAffinity" $paa -}}
{{- $_ := set $nf "affinity" $aff -}}
{{- toYaml $nf -}}
{{- end -}}

{{- define "firecell-5gc.placement" -}}
{{- $sources := list (.nf | default dict) (.parent | default dict) (.root.Values.global | default dict) -}}
{{- $out := dict -}}
{{- range $key := list "nodeSelector" "tolerations" "affinity" "topologySpreadConstraints" -}}
{{- $found := false -}}
{{- range $src := $sources -}}
{{- if and (not $found) (kindIs "map" $src) (hasKey $src $key) (not (kindIs "invalid" (index $src $key))) -}}
{{- $found = true -}}
{{- with (index $src $key) }}{{- $_ := set $out $key . -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $out }}{{- toYaml $out | nindent (int .indent) }}{{- end -}}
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
{{- fail "amf.n2Address.enabled (N2D-1) needs amf.n2Address.cidr, the N2 address with its prefix length (e.g. 192.168.30.158/24)" -}}
{{- end -}}
{{- if not (regexMatch "^(0|[1-9][0-9]{0,2})(\\.(0|[1-9][0-9]{0,2})){3}/[0-9]{1,2}$" $cidr) -}}
{{- fail (printf "amf.n2Address.cidr (N2D-1) must be an IPv4 address with its prefix length, a.b.c.d/nn (e.g. 192.168.30.158/24), octets without leading zeros, got %q" $cidr) -}}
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
        _up=""; _rest=""
        read -r _up _rest < /proc/uptime
        _f=0
        case "${_up}" in *.*) _f=${_up#*.} ;; esac
        _f="${_f}000"; _f=${_f%"${_f#???}"}
        to_int "${_up%%.*}"; _sec=${_int}
        to_int "${_f}"
        _now=$(( _sec * 1000 + _int ))
      }
      # read_deadline: _dl = the deadline in NF_LEASE_HB_FILE (one line,
      # CLOCK_BOOTTIME ms). Missing or unparsable: 0. read returns 1 on a
      # last line without a newline but still sets _raw.
      read_deadline() {
        _raw=""
        [ -r "${NF_LEASE_HB_FILE}" ] && read -r _raw < "${NF_LEASE_HB_FILE}" 2>/dev/null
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
      if ! read -r _chk _rest < /proc/uptime || ! ip -4 addr show dev "${N2_IFACE}" >/dev/null 2>&1; then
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
