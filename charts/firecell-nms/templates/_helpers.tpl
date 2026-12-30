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
The Secret with the NMS's private O1 NETCONF key (key private-key), or nothing when the
NMS has no key (backend.o1.netconf.key.source none). Also checks backend.o1.
*/}}
{{- define "firecell-nms.backend.o1KeySecretName" -}}
{{- $o1 := .Values.backend.o1 | default dict -}}
{{- range $k := keys $o1 | sortAlpha }}
{{- if ne $k "netconf" }}
{{- fail (printf "backend.o1.%s: unknown key (known: netconf)" $k) }}
{{- end }}
{{- end }}
{{- $n := $o1.netconf | default dict -}}
{{- $known := list "defaultFallback" "existingSecret" "hostKeyStore" "key" "optional" }}
{{- range $k := keys $n | sortAlpha }}
{{- if not (has $k $known) }}
{{- fail (printf "backend.o1.netconf.%s: unknown key (known: %s)" $k (join ", " $known)) }}
{{- end }}
{{- end }}
{{- $key := $n.key | default dict -}}
{{- if not (kindIs "map" $key) }}
{{- fail (printf "backend.o1.netconf.key must be a map with source and existingSecret (got %v)" $key) }}
{{- end }}
{{- range $k := keys $key | sortAlpha }}
{{- if not (has $k (list "existingSecret" "source")) }}
{{- fail (printf "backend.o1.netconf.key.%s: unknown key (known: existingSecret, source)" $k) }}
{{- end }}
{{- end }}
{{- $source := $key.source | default "helm" -}}
{{- if not (has $source (list "helm" "existingSecret" "none")) }}
{{- fail (printf "backend.o1.netconf.key.source must be helm, existingSecret or none (got %v)" $source) }}
{{- end }}
{{- if and $key.existingSecret (not (kindIs "string" $key.existingSecret)) }}
{{- fail (printf "backend.o1.netconf.key.existingSecret must be a string; quote it (got %v)" $key.existingSecret) }}
{{- end }}
{{- if and $key.existingSecret (ne $source "existingSecret") }}
{{- fail (printf "backend.o1.netconf.key.existingSecret is set, but key.source is %s: set key.source to existingSecret" $source) }}
{{- end }}
{{- if eq $source "helm" -}}
nms-o1-netconf-key
{{- else if eq $source "existingSecret" -}}
{{- required "backend.o1.netconf.key.existingSecret is required when key.source is existingSecret" $key.existingSecret -}}
{{- end -}}
{{- end }}

{{/*
O1 NETCONF login of the NMS on the RAN elements: the key file, or a password Secret
(backend.o1.netconf.existingSecret, keys username and password) when the NMS has no key.
The backend does not try a password while it has a usable key, so a password next to a key
is refused here: the elements that expect it would refuse the NMS.
*/}}
{{- define "firecell-nms.backend.o1NetconfEnv" -}}
{{- $keySecret := include "firecell-nms.backend.o1KeySecretName" . -}}
{{- $n := (.Values.backend.o1 | default dict).netconf | default dict -}}
{{- $optional := include "firecell-nms.backend.o1Optional" . | eq "true" }}
{{- if and $keySecret $n.existingSecret }}
{{- fail "backend.o1.netconf.existingSecret names a password, but the NMS logs in with its key and does not try a password: set backend.o1.netconf.key.source to none to keep the password, or remove existingSecret (see the README, O1 NETCONF Login)" }}
{{- end }}
{{- $owned := list }}
{{- if $n.existingSecret }}{{ $owned = concat $owned (list "O1_NETCONF_USER" "O1_NETCONF_PASSWORD") }}{{ end }}
{{- if $keySecret }}{{ $owned = append $owned "O1_NETCONF_KEY_FILE" }}{{ end }}
{{- if not (kindIs "invalid" $n.defaultFallback) }}{{ $owned = append $owned "O1_NETCONF_DEFAULT_FALLBACK" }}{{ end }}
{{- if $n.hostKeyStore }}{{ $owned = append $owned "O1_NETCONF_HOSTKEY_STORE" }}{{ end }}
{{- range $e := $.Values.backend.extraEnv }}
{{- if kindIs "map" $e }}
{{- if has $e.name $owned }}
{{- fail (printf "backend.extraEnv sets %s, which backend.o1.netconf also sets: remove it from extraEnv" $e.name) }}
{{- end }}
{{- if and $keySecret (eq $e.name "O1_NETCONF_PASSWORD") }}
{{- fail "backend.extraEnv sets O1_NETCONF_PASSWORD, but the NMS logs in with its key and does not try a password: set backend.o1.netconf.key.source to none to keep the password, or remove O1_NETCONF_PASSWORD (see the README, O1 NETCONF Login)" }}
{{- end }}
{{- end }}
{{- end }}
{{- with $n.existingSecret }}
{{- if not (kindIs "string" .) }}
{{- fail (printf "backend.o1.netconf.existingSecret must be a string; quote it (got %v)" .) }}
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
{{- if $keySecret }}
- name: O1_NETCONF_KEY_FILE
  value: /etc/firecell-nms/o1-netconf-key/private-key
{{- end }}
{{- if not (kindIs "invalid" $n.defaultFallback) }}
{{- if not (kindIs "bool" $n.defaultFallback) }}
{{- fail (printf "backend.o1.netconf.defaultFallback must be true or false (got %v)" $n.defaultFallback) }}
{{- end }}
- name: O1_NETCONF_DEFAULT_FALLBACK
  value: {{ $n.defaultFallback | quote }}
{{- end }}
{{- if not (kindIs "invalid" $n.hostKeyStore) }}{{ if not (kindIs "string" $n.hostKeyStore) }}
{{- fail (printf "backend.o1.netconf.hostKeyStore must be a string, db or tmp; quote it (got %v)" $n.hostKeyStore) }}
{{- end }}{{ end }}
{{- with $n.hostKeyStore }}
{{- if not (has . (list "db" "tmp")) }}
{{- fail (printf "backend.o1.netconf.hostKeyStore must be db or tmp (got %v)" .) }}
{{- end }}
- name: O1_NETCONF_HOSTKEY_STORE
  value: {{ . | quote }}
{{- end }}
{{- end }}

{{/*
"true" when backend.o1.netconf.optional is true (refused unless a boolean), else "false".
*/}}
{{- define "firecell-nms.backend.o1Optional" -}}
{{- $n := ((.Values.backend.o1 | default dict).netconf | default dict) -}}
{{- if kindIs "invalid" $n.optional -}}false
{{- else if not (kindIs "bool" $n.optional) -}}
{{- fail (printf "backend.o1.netconf.optional must be true or false (got %v)" $n.optional) -}}
{{- else -}}{{ $n.optional }}
{{- end -}}
{{- end }}

{{/*
The mount of the NMS's private O1 NETCONF key. A named Secret (key.source existingSecret) that
is missing, or has no private-key, keeps the pods in ContainerCreating unless
backend.o1.netconf.optional is true. The file is root-owned with the pod's fsGroup, so 0440 lets
the backend user read it and nobody else.
*/}}
{{- define "firecell-nms.backend.o1KeyMount" -}}
{{- if include "firecell-nms.backend.o1KeySecretName" . }}
- {name: o1-netconf-key, mountPath: /etc/firecell-nms/o1-netconf-key, readOnly: true}
{{- end }}
{{- end }}

{{- define "firecell-nms.backend.o1KeyVolume" -}}
{{- with include "firecell-nms.backend.o1KeySecretName" . }}
- name: o1-netconf-key
  secret:
    secretName: {{ . | quote }}
    optional: {{ include "firecell-nms.backend.o1Optional" $ }}
    items:
      - {key: private-key, path: private-key}
    defaultMode: 0440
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
Where the optional alarm webhook token Secret is mounted. The file is root-owned
with the pod's fsGroup (10001), so 0440 lets the backend user read it and nobody else.
*/}}
{{- define "firecell-nms.backend.alarmWebhookTokenDir" -}}/var/run/secrets/nms/alarm-webhook{{- end }}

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
{{- if (.Values.acs | default dict).enabled }}
- name: FIRECELL_NMS_NG_ACS_URL
  value: "http://fc-acs:8080"
- name: FIRECELL_NMS_NG_ACS_TOKEN_FILE
  value: /etc/firecell-nms/acs/northbound-token
{{- end }}
{{- end }}

{{/*
The core's SBI client certificate for the NMS (Secret backend.sbi.clientCertSecret, written by
firecell-core), mounted optional: the backend always follows it (TLS with it, cleartext without).
Whether a cleartext core is accepted is the NMS setting FIRECELL_NMS_NG_SBI_POLICY, not a value.
*/}}
{{- define "firecell-nms.backend.sbiMount" -}}
- {name: sbi-tls, mountPath: /etc/firecell/sbi-tls, readOnly: true}
{{- end }}

{{- define "firecell-nms.backend.sbiVolume" -}}
- name: sbi-tls
  secret:
    secretName: {{ required "backend.sbi.clientCertSecret is required" (dig "sbi" "clientCertSecret" "sbi-tls-nms" .Values.backend) }}
    optional: true
    defaultMode: 0440
    items:
      - {key: ca.crt, path: ca.crt}
      - {key: tls.crt, path: tls.crt}
      - {key: tls.key, path: tls.key}
{{- end }}

{{- define "firecell-nms.acs.clientMount" -}}
{{- if (.Values.acs | default dict).enabled }}
- {name: acs-token, mountPath: /etc/firecell-nms/acs, readOnly: true}
{{- end }}
{{- end }}

{{- define "firecell-nms.acs.clientVolume" -}}
{{- if (.Values.acs | default dict).enabled }}
- name: acs-token
  secret:
    secretName: fc-acs
    items:
      - {key: northbound-token, path: northbound-token}
    defaultMode: 0440
{{- end }}
{{- end }}

{{/*
Spread of a stateless NMS workload over the servers (LLD-MGMT-PLANE-HA M1, MG-2, MG-18).
spread "preferred" (default): what the chart rendered before this key (nms-api keeps its
preferred anti-affinity; nms-worker and nms-front get none). spread "required": never two
pods of the same Deployment revision on one server (matchLabelKeys pod-template-hash leaves
the previous revision out, so a rolling update can surge on a two-server site).
dict keys: root, app, keep (render the old preferred block when not required).
*/}}
{{- define "firecell-nms.spreadAffinity" -}}
{{- $s := toString (.root.Values.spread | default "preferred") -}}
{{- if not (has $s (list "preferred" "required")) -}}
{{- fail (printf "spread must be preferred or required (got %q)" $s) -}}
{{- end -}}
{{- if and (eq $s "required") (not (semverCompare ">=1.33-0" .root.Capabilities.KubeVersion.Version)) -}}
{{- fail (printf "spread \"required\" needs Kubernetes 1.33 or later (matchLabelKeys in pod affinity is GA there; an older API server can drop the field silently, and a rolling update on a two-server site then cannot place its surge pod); this cluster is %s" .root.Capabilities.KubeVersion.Version) -}}
{{- end -}}
{{- if eq $s "required" }}
affinity:
  podAntiAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      - topologyKey: kubernetes.io/hostname
        labelSelector:
          matchLabels:
            app: {{ .app }}
        matchLabelKeys:
          - pod-template-hash
{{- else if .keep }}
affinity:
  podAntiAffinity:
    preferredDuringSchedulingIgnoredDuringExecution:
      - weight: 100
        podAffinityTerm:
          topologyKey: kubernetes.io/hostname
          labelSelector:
            matchLabels:
              app: {{ .app }}
{{- end }}
{{- end }}

{{/*
PodDisruptionBudget minAvailable 1 for a workload with 2 or more replicas, only with
spread "required" (default renders as before). dict keys: root, app, replicas.
*/}}
{{- define "firecell-nms.spreadPdb" -}}
{{- if and (eq (toString (.root.Values.spread | default "preferred")) "required") (ge (int .replicas) 2) }}
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ .app }}
  namespace: {{ .root.Release.Namespace }}
  labels:
    {{- include "firecell-nms.labels" .root | nindent 4 }}
    app: {{ .app }}
spec:
  minAvailable: 1
  {{- /* unready pods may always be evicted: a drain never hangs while the workload is
         unready anyway (for example while the NMS database is down) */}}
  unhealthyPodEvictionPolicy: AlwaysAllow
  selector:
    matchLabels:
      app: {{ .app }}
{{- end }}
{{- end }}

{{/*
JWT-mode environment of the API container (backend.auth). Empty when off.
*/}}
{{- define "firecell-nms.backend.authEnv" -}}
{{- $auth := .Values.backend.auth | default dict }}
{{- if $auth.enabled }}
{{- if .Values.backend.config.trustGatewayHeaders }}
{{- fail "backend.auth.enabled and backend.config.trustGatewayHeaders cannot both be on: the API validates the Zitadel token instead of believing the gateway headers" }}
{{- end }}
- name: FIRECELL_NMS_NG_OIDC_ISSUER_URL
  value: {{ required "backend.auth.issuer is required when backend.auth.enabled" $auth.issuer | quote }}
- name: FIRECELL_NMS_NG_OIDC_IDS_DIR
  value: /etc/firecell-nms/oidc/ids
- name: FIRECELL_NMS_NG_OIDC_INTROSPECTION_KEY_FILE
  value: /etc/firecell-nms/oidc/introspection/key.json
- name: FIRECELL_NMS_NG_OIDC_INTROSPECTION_CACHE_SECONDS
  value: {{ $auth.introspection.cacheSeconds | quote }}
{{- if $auth.caBundle.existingSecret }}
- name: FIRECELL_NMS_NG_OIDC_CA_FILE
  value: /etc/firecell-nms/oidc/ca/{{ $auth.caBundle.key }}
{{- end }}
- name: FIRECELL_NMS_NG_OP_REVEAL_MAX_AUTH_AGE_SECONDS
  value: {{ $auth.opRevealMaxAuthAgeSeconds | quote }}
{{- $um := $auth.userManagement }}
{{- if $um.enabled }}
- name: FIRECELL_NMS_NG_ZITADEL_API_URL
  value: {{ $um.apiUrl | default $auth.issuer | quote }}
- name: FIRECELL_NMS_NG_ZITADEL_SERVICE_ACCOUNT_KEY_FILE
  value: /etc/firecell-nms/oidc/user-manager/key.json
{{- end }}
{{- else if dig "userManagement" "enabled" false $auth }}
{{- fail "backend.auth.userManagement.enabled needs backend.auth.enabled" }}
{{- end }}
{{- end }}

{{/*
Mounts and volumes for backend.auth, API container only.
*/}}
{{- define "firecell-nms.backend.authMounts" -}}
{{- $auth := .Values.backend.auth | default dict }}
{{- if $auth.enabled }}
- {name: oidc-ids, mountPath: /etc/firecell-nms/oidc/ids, readOnly: true}
- {name: oidc-introspection, mountPath: /etc/firecell-nms/oidc/introspection, readOnly: true}
{{- if $auth.caBundle.existingSecret }}
- {name: oidc-ca, mountPath: /etc/firecell-nms/oidc/ca, readOnly: true}
{{- end }}
{{- if $auth.userManagement.enabled }}
- {name: oidc-user-manager, mountPath: /etc/firecell-nms/oidc/user-manager, readOnly: true}
{{- end }}
{{- end }}
{{- end }}

{{- define "firecell-nms.backend.authVolumes" -}}
{{- $auth := .Values.backend.auth | default dict }}
{{- if $auth.enabled }}
- name: oidc-ids
  configMap:
    name: {{ required "backend.auth.configMap.name is required when backend.auth.enabled" $auth.configMap.name }}
    defaultMode: 0444
    optional: true
- name: oidc-introspection
  secret:
    secretName: {{ required "backend.auth.introspection.existingSecret is required when backend.auth.enabled" $auth.introspection.existingSecret }}
    defaultMode: 0440
    items:
      - {key: key.json, path: key.json}
{{- if $auth.caBundle.existingSecret }}
- name: oidc-ca
  secret:
    secretName: {{ $auth.caBundle.existingSecret }}
    defaultMode: 0444
    items:
      - {key: {{ $auth.caBundle.key }}, path: {{ $auth.caBundle.key }}}
{{- end }}
{{- if $auth.userManagement.enabled }}
- name: oidc-user-manager
  secret:
    secretName: {{ required "backend.auth.userManagement.existingSecret is required when backend.auth.userManagement.enabled" $auth.userManagement.existingSecret }}
    defaultMode: 0440
    items:
      - {key: key.json, path: key.json}
{{- end }}
{{- end }}
{{- end }}
