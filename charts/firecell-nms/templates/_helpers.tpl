{{/*
Expand the name of the chart.
*/}}
{{- define "firecell-nms.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "firecell-nms.labels" -}}
helm.sh/chart: {{ include "firecell-nms.name" . }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/part-of: firecell-nms
{{- end }}

{{/*
In-cluster URLs of the chart's own Services. Names are fixed, not derived
from the release name, so other releases can rely on them.
*/}}
{{- define "firecell-nms.backend.url" -}}
{{- printf "http://nms-api.%s.svc.cluster.local:8080" .Release.Namespace }}
{{- end }}

{{- define "firecell-nms.victoriaMetrics.url" -}}
{{- printf "http://nms-victoria-metrics.%s.svc.cluster.local:8430" .Release.Namespace }}
{{- end }}

{{/*
A southbound 5GC URL: the value when set, else the NF's HTTP API in rbac.coreNamespace.
Usage: include "firecell-nms.backend.coreUrl" (list . "udr" "oai-udr")
*/}}
{{- define "firecell-nms.backend.coreUrl" -}}
{{- $root := index . 0 }}
{{- $key := index . 1 }}
{{- $service := index . 2 }}
{{- index $root.Values.backend.endpoints $key | default (printf "http://%s.%s.svc.cluster.local:8080" $service $root.Values.rbac.coreNamespace) }}
{{- end }}

{{/*
Read-only rules support bundles need in the core and the RAN namespace:
events, and the workloads with their rollout history (ReplicaSets) and
managedFields. Never Secrets.
*/}}
{{- define "firecell-nms.backend.supportReadRules" -}}
- apiGroups: [""]
  resources: ["events"]
  verbs: ["list"]
# An element's URL names a Service; where it is not named like its workload,
# its selector finds the element's pods.
- apiGroups: [""]
  resources: ["services"]
  verbs: ["get"]
- apiGroups: ["apps"]
  resources: ["deployments", "replicasets", "statefulsets", "daemonsets"]
  verbs: ["get", "list"]
{{- end }}

{{- define "firecell-nms.backend.secretName" -}}
{{- required "backend.existingSecret is required: name the Secret holding the backend credentials (see README)" .Values.backend.existingSecret }}
{{- end }}

{{/*
Secret-backed environment. The FIRECELL_NMS_NG_ prefix is the backend's own.
Usage: include "firecell-nms.backend.secretEnv" (list . (dict "DATABASE_URL" "database-url"))
*/}}
{{- define "firecell-nms.backend.secretEnv" -}}
{{- $root := index . 0 }}
{{- range $name, $key := index . 1 }}
- name: FIRECELL_NMS_NG_{{ $name }}
  valueFrom:
    secretKeyRef:
      name: {{ include "firecell-nms.backend.secretName" $root }}
      key: {{ $key }}
{{- end }}
{{- end }}

{{/*
O1 NETCONF login of the RAN elements (KI-026) from backend.o1.netconf.existingSecret,
keys username and password as in the firecell-du / firecell-cu Secret. Nothing
when unset. Both keys are required by default (backend.o1.netconf.optional:
false): a mistyped or missing Secret stops the pods (CreateContainerConfigError)
instead of leaving a Ready NMS on the lab login netconf/netconf. optional: true
keeps the pods (core, subscriber and alarm management) running without it, and
the backend then falls back to netconf/netconf.
*/}}
{{- define "firecell-nms.backend.o1NetconfEnv" -}}
{{- $o1 := .Values.backend.o1 | default dict -}}
{{- range $k := keys $o1 | sortAlpha }}
{{- if ne $k "netconf" }}
{{- fail (printf "backend.o1.%s: unknown key (known: netconf)" $k) }}
{{- end }}
{{- end }}
{{- $n := $o1.netconf | default dict -}}
{{- $known := list "existingSecret" "optional" }}
{{- range $k := keys $n | sortAlpha }}
{{- if not (has $k $known) }}
{{- fail (printf "backend.o1.netconf.%s: unknown key (known: %s)" $k (join ", " $known)) }}
{{- end }}
{{- end }}
{{- $optional := false }}
{{- if not (kindIs "invalid" $n.optional) }}
{{- if not (kindIs "bool" $n.optional) }}
{{- fail (printf "backend.o1.netconf.optional must be true or false (got %v)" $n.optional) }}
{{- end }}
{{- $optional = $n.optional }}
{{- end }}
{{- with $n.existingSecret }}
{{- if not (kindIs "string" .) }}
{{- fail (printf "backend.o1.netconf.existingSecret must be a string; quote it (got %v)" .) }}
{{- end }}
{{- range $e := $.Values.backend.extraEnv }}
{{- if and (kindIs "map" $e) (has $e.name (list "O1_NETCONF_USER" "O1_NETCONF_PASSWORD")) }}
{{- fail (printf "backend.extraEnv sets %s, which backend.o1.netconf.existingSecret also sets: remove it from extraEnv" $e.name) }}
{{- end }}
{{- end }}
- name: O1_NETCONF_USER
  valueFrom:
    secretKeyRef:
      name: {{ . | quote }}
      key: username
      optional: {{ $optional }}
- name: O1_NETCONF_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ . | quote }}
      key: password
      optional: {{ $optional }}
{{- end }}
{{- end }}

{{/*
Environment of every long-running backend process. The rest comes from the
nms-config ConfigMap.
*/}}
{{- define "firecell-nms.backend.env" -}}
{{- include "firecell-nms.backend.secretEnv" (list . (dict "DATABASE_URL" "database-url" "API_TOKENS_JSON" "api-tokens-json")) }}
{{- include "firecell-nms.backend.o1NetconfEnv" . }}
{{- with .Values.backend.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Rolls the backend pods when the rendered configuration changes: config and
endpoints both land in these ConfigMaps.
*/}}
{{- define "firecell-nms.backend.checksum" -}}
checksum/config: {{ include (print .Template.BasePath "/backend/configmap.yaml") . | sha256sum }}
{{- end }}

{{- define "firecell-nms.backend.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: 10001
runAsGroup: 10001
fsGroup: 10001
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{- define "firecell-nms.backend.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: ["ALL"]
{{- end }}

{{/*
Build a container image reference.
Usage: include "firecell-nms.image" (dict "global" .Values.global "image" .Values.front.image "name" "front.image")
global.imageRegistry replaces image.registry when set. digest, when set,
replaces the tag: registry/repository@digest.
*/}}
{{- define "firecell-nms.image" -}}
{{- $name := .name | default "image" -}}
{{- $img := .image | required (printf "firecell-nms: %s is required" $name) -}}
{{- if kindIs "string" $img -}}
{{- fail (printf "firecell-nms: %s must be a map with registry, repository and tag, not a full image string" $name) -}}
{{- end -}}
{{- $registry := .global.imageRegistry | default $img.registry | required (printf "firecell-nms: set %s.registry or global.imageRegistry" $name) -}}
{{- $repository := $img.repository | required (printf "firecell-nms: %s.repository is required" $name) -}}
{{- if $img.digest -}}
{{- printf "%s/%s@%s" $registry $repository $img.digest -}}
{{- else -}}
{{- $tag := $img.tag | required (printf "firecell-nms: %s.tag is required (or set %s.digest)" $name $name) -}}
{{- printf "%s/%s:%s" $registry $repository $tag -}}
{{- end -}}
{{- end -}}

{{- define "firecell-nms.backend.image" -}}
{{- include "firecell-nms.image" (dict "global" .Values.global "image" .Values.backend.image "name" "backend.image") -}}
{{- end -}}

{{/*
Init container that checks the schema against this image's migrations. It
waits while the database is unreachable and fails when the database is at a
revision this image does not know: a newer image migrated it, and the backend
only starts on exactly its own head. With untilHead it also waits until the
control plane has migrated to that head (API, worker); without it, it lets
the control plane go on to migrate.
Usage: include "firecell-nms.backend.schemaCheck" (dict "root" . "name" "wait-for-schema" "untilHead" true)
*/}}
{{- define "firecell-nms.backend.schemaCheck" -}}
- name: {{ .name }}
  image: {{ include "firecell-nms.backend.image" .root | quote }}
  imagePullPolicy: {{ .root.Values.global.imagePullPolicy }}
  command:
    - python
    - -c
    - |
      import os, sys, time
      from alembic.script import ScriptDirectory
      from nms_backend.platform.migrations import alembic_config, current_revision
      until_head = {{ if .untilHead }}True{{ else }}False{{ end }}
      script = ScriptDirectory.from_config(alembic_config("sqlite://"))
      head, url = script.get_current_head(), os.environ["FIRECELL_NMS_NG_DATABASE_URL"]
      def known(revision):
          try:
              return script.get_revision(revision) is not None
          except Exception:
              return False
      while True:
          try:
              current = current_revision(url)
          except Exception as exc:
              # The MySQL error number only: the message names the user and host.
              args = getattr(getattr(exc, "orig", None), "args", ())
              code = ", MySQL error %d" % args[0] if args and isinstance(args[0], int) else ""
              print("database unreachable (%s%s)" % (type(exc).__name__, code), flush=True)
              time.sleep(5)
              continue
          if current is not None and not known(current):
              sys.exit(
                  "database is at migration %s, ahead of this image (head %s). Roll forward "
                  "to the newer image, or downgrade the schema with the newer image first "
                  "(see the chart README)." % (current, head)
              )
          if current == head or not until_head:
              print("schema at %s, image head %s" % (current or "none", head), flush=True)
              break
          print("schema at %s, waiting for %s" % (current or "none", head), flush=True)
          time.sleep(5)
  securityContext:
    {{- include "firecell-nms.backend.containerSecurityContext" .root | nindent 4 }}
  env:
    {{- include "firecell-nms.backend.secretEnv" (list .root (dict "DATABASE_URL" "database-url")) | nindent 4 }}
  volumeMounts:
    - {name: tmp, mountPath: /tmp}
  resources:
    {{- toYaml .root.Values.backend.initResources | nindent 4 }}
{{- end }}

{{/*
What nms-api and nms-worker need to call fc-acs: its in-cluster URL and the
northbound token, mounted from the generated Secret fc-acs. Only with acs.enabled.
*/}}
{{- define "firecell-nms.acs.clientEnv" -}}
{{- if .Values.acs.enabled }}
- name: FIRECELL_NMS_NG_ACS_URL
  value: "http://fc-acs:8080"
- name: FIRECELL_NMS_NG_ACS_TOKEN_FILE
  value: /etc/firecell-nms/acs/northbound-token
{{- end }}
{{- end }}

{{- define "firecell-nms.acs.clientMount" -}}
{{- if .Values.acs.enabled }}
- {name: acs-token, mountPath: /etc/firecell-nms/acs, readOnly: true}
{{- end }}
{{- end }}

{{- define "firecell-nms.acs.clientVolume" -}}
{{- if .Values.acs.enabled }}
- name: acs-token
  secret:
    secretName: fc-acs
    items:
      - {key: northbound-token, path: northbound-token}
    defaultMode: 0440
{{- end }}
{{- end }}
