{{/*
database.mode: the subscriber database strategy (single | pxc | external). Every DB client
(UDR, PCF, EIR, IMS, fc-acs-agent, the DB hooks) reaches the database as the Service mysql on
port 3306 in the release namespace, in every mode; a mode only changes what is behind that
name, so a mode switch changes no NF config.
- single: the chart's one-copy StatefulSet mysql (today's render).
- pxc: a Percona XtraDB Cluster (three data members, HAProxy in front), rendered as a
  PerconaXtraDBCluster object for the Percona Operator (a platform prerequisite).
- external: a database the site runs; the chart renders no DB server.
Empty (default): mysql.enabled decides, as before: true = single, false = external.
Refused: an unknown mode, and mode single with mysql.enabled false.
Context: root.
*/}}
{{- define "firecell-5gc.dbMode" -}}
{{- $db := .Values.database | default dict -}}
{{- $m := toString ($db.mode | default "") -}}
{{- $mysqlOn := eq (include "firecell-5gc.flag" (list (.Values.mysql | default dict).enabled true)) "true" -}}
{{- if eq $m "" -}}
{{- ternary "single" "external" $mysqlOn -}}
{{- else if not (has $m (list "single" "pxc" "external")) -}}
{{- fail (printf "database.mode %q is not a database strategy (single, pxc or external; empty = from mysql.enabled)" $m) -}}
{{- else if and (eq $m "single") (not $mysqlOn) -}}
{{- fail "database.mode single conflicts with mysql.enabled false: single is the chart's own MySQL (set mysql.enabled true, or database.mode external for a site database)" -}}
{{- else -}}
{{- $m -}}
{{- end -}}
{{- end -}}

{{/*
"true" when the chart owns the database (mode single or pxc): it renders mysql-secrets and the
init scripts, and its DB hooks load and upgrade the schema. "false" for external: the site
provides the Secret mysql-secrets (root-password, user, password) and the schema, as with
mysql.enabled false before. Context: root.
*/}}
{{- define "firecell-5gc.dbOwned" -}}
{{- ternary "true" "false" (has (include "firecell-5gc.dbMode" .) (list "single" "pxc")) -}}
{{- end -}}

{{/*
The database host and port the core NFs (UDR, PCF, EIR) connect to and wait for:
coreConfig.database.host (default mysql, the endpoint Service of every database.mode) and
coreConfig.database.port (default 3306). A site points them elsewhere only with a reason
(for example a database outside the cluster reached without the Service). Context: root.
*/}}
{{- define "firecell-5gc.dbHost" -}}
{{- .Values.coreConfig.database.host | default "mysql" -}}
{{- end -}}

{{- define "firecell-5gc.dbPort" -}}
{{- .Values.coreConfig.database.port | default 3306 -}}
{{- end -}}

{{/*
The PerconaXtraDBCluster name (database.pxc.clusterName, default firecell-db): a DNS label of
at most 22 characters (the operator refuses a longer name: clusterNameMaxLen, operator
pkg/apis/pxc/v1/pxc_types.go). Context: root.
*/}}
{{- define "firecell-5gc.pxcClusterName" -}}
{{- $n := toString (((.Values.database | default dict).pxc | default dict).clusterName | default "firecell-db") -}}
{{- if not (regexMatch "^[a-z]([-a-z0-9]*[a-z0-9])?$" $n) -}}
{{- fail (printf "database.pxc.clusterName %q must be a DNS label (lower case letters, digits and '-', starting with a letter)" $n) -}}
{{- end -}}
{{- if gt (len $n) 22 -}}
{{- fail (printf "database.pxc.clusterName %q has %d characters: the Percona Operator allows at most 22" $n (len $n)) -}}
{{- end -}}
{{- $n -}}
{{- end -}}

{{/*
The operator's users Secret of mode pxc (spec.secretsName): <clusterName>-secrets. Context: root.
*/}}
{{- define "firecell-5gc.pxcSecretsName" -}}
{{- printf "%s-secrets" (include "firecell-5gc.pxcClusterName" .) -}}
{{- end -}}

{{/*
Check a node list of mode pxc (database.pxc.nodes, database.pxc.haproxy.nodes): empty, or exactly
`size` different names. dict: key (the values key, for the message), nodes, size. Renders nothing.
*/}}
{{- define "firecell-5gc.pxcCheckNodes" -}}
{{- $nodes := .nodes -}}
{{- if $nodes -}}
{{- if ne (len $nodes) (int .size) -}}
{{- fail (printf "%s has %d entries for %d pods: name one node per pod, or none" .key (len $nodes) (int .size)) -}}
{{- end -}}
{{- if ne (len (uniq $nodes)) (len $nodes) -}}
{{- fail (printf "%s names a node twice (%s): one pod per node" .key (join ", " $nodes)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
affinity of a PerconaXtraDBCluster component (spec.pxc.affinity / spec.haproxy.affinity), mode
pxc. With nodes: advanced = a required nodeAffinity to those kubernetes.io/hostname values and
a required pod anti-affinity per hostname on the component's operator labels, so each named
node runs exactly one pod. Without: the operator's antiAffinityTopologyKey per hostname.
dict: name (cluster), component (pxc | haproxy), nodes.
*/}}
{{- define "firecell-5gc.pxcAffinity" -}}
{{- if .nodes -}}
advanced:
  nodeAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      nodeSelectorTerms:
        - matchExpressions:
            - key: kubernetes.io/hostname
              operator: In
              values:
                {{- toYaml .nodes | nindent 16 }}
  podAntiAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      - labelSelector:
          matchLabels:
            app.kubernetes.io/name: percona-xtradb-cluster
            app.kubernetes.io/instance: {{ .name }}
            app.kubernetes.io/component: {{ .component }}
        topologyKey: kubernetes.io/hostname
{{- else -}}
antiAffinityTopologyKey: kubernetes.io/hostname
{{- end -}}
{{- end -}}

{{/*
database.mode pxc: "true" when the schema Job renders (hooks.enabled and
database.schemaJob.enabled, as before). Then every DB client and the post-flight check wait for
its completion row before they touch the database (firecell-5gc.waitForMysqlSql). Context: root.
*/}}
{{- define "firecell-5gc.dbSchemaJobOn" -}}
{{- $hooks := .Values.hooks | default dict -}}
{{- $sj := (.Values.database | default dict).schemaJob | default dict -}}
{{- if and (eq (include "firecell-5gc.dbMode" .) "pxc") ($hooks.enabled | default false) (eq (include "firecell-5gc.flag" (list $sj.enabled true)) "true") -}}
true
{{- else -}}
false
{{- end -}}
{{- end -}}

{{/*
"true" when the schema Job runs as a post-install/post-upgrade hook: only on the revision that
copies from mode single (database.migration.fromSingle; the clients are held at 0, so nothing
races the load, and the Job must run after the copy hook). On every other revision it is a
plain Job of the release, <fullname>-db-schema-r<revision>, created with the release objects:
the clients wait for its completion row, and a hook would only run after Helm's wait for those
clients (helm --wait, Flux), so they would never become Ready. Context: root.
*/}}
{{- define "firecell-5gc.dbSchemaJobHook" -}}
{{- $mig := (.Values.database | default dict).migration | default dict -}}
{{- include "firecell-5gc.flag" (list $mig.fromSingle false) -}}
{{- end -}}

{{/*
Init container wait-for-mysql of mode pxc (firecell-5gc.waitForMysql): waits until an SQL
statement is answered, not only until the port accepts. HAProxy accepts a TCP connection while
no member is Primary and Synced behind it, so nc -z would pass with no database. Root password
from mysql-secrets (MYSQL_PWD, not on the command line). With the schema Job
(firecell-5gc.dbSchemaJobOn) it then waits for the Job's completion row init-scripts in
firecell_meta.schema_init: a client that creates tables at start (EIR, PCF) never does so
before the init scripts are loaded, which the Job would take for a partial load.
dict: root, host, port.
*/}}
{{- define "firecell-5gc.waitForMysqlSql" -}}
{{- $root := .root -}}
- name: wait-for-mysql
  image: {{ $root.Values.mysql.imageOverride | default (printf "%s/%s" $root.Values.global.imageRegistry $root.Values.mysql.image) }}
  imagePullPolicy: {{ $root.Values.global.imagePullPolicy }}
  env:
    - name: MYSQL_PWD
      valueFrom:
        secretKeyRef:
          name: mysql-secrets
          key: root-password
  command:
    - /bin/sh
    - -c
    - |
      echo "Waiting for an SQL answer from MySQL ({{ .host }}:{{ .port }})..."
      until mysql -h "{{ .host }}" -P {{ .port }} -uroot -N -e "SELECT 1" >/dev/null 2>&1; do
        echo "MySQL not answering SQL, retrying in 1s..."
        sleep 1
      done
      {{- if eq (include "firecell-5gc.dbSchemaJobOn" $root) "true" }}
      echo "Waiting for the schema Job to load the schema (row init-scripts in firecell_meta.schema_init)..."
      until [ "$(mysql -h "{{ .host }}" -P {{ .port }} -uroot -N -e "SELECT COUNT(*) FROM firecell_meta.schema_init WHERE id='init-scripts'" 2>/dev/null)" = "1" ]; do
        echo "Schema not loaded yet, retrying in 2s..."
        sleep 2
      done
      {{- end }}
      echo "MySQL is ready!"
{{- end -}}

{{/*
Replicas of a database client (UDR, PCF, EIR, fc-acs-agent, the Kamailio CSCFs and the Cx
gateway): n, or 0 with database.holdClients (the revisions of a database migration: no client
writes while the data is copied, and a later helm upgrade does not start them again before the
values say so). dict: root, n.
*/}}
{{- define "firecell-5gc.dbClientReplicas" -}}
{{- if eq (include "firecell-5gc.flag" (list ((.root.Values.database | default dict).holdClients) false)) "true" -}}
0
{{- else -}}
{{- .n -}}
{{- end -}}
{{- end -}}

{{/*
The database address of the chart's own Jobs (schema, migration, post-flight): mysql in mode
single; in mode pxc the operator's writer Service <clusterName>-haproxy (port 3306 = the
writer, internalTrafficPolicy Cluster), so a Job reaches the database from any node. The
endpoint Service mysql is node-local in mode pxc, and a Job has no HAProxy on its node when it
lands on the RAN node or (the migration Job) follows the old volume. Context: root.
*/}}
{{- define "firecell-5gc.dbJobHost" -}}
{{- if eq (include "firecell-5gc.dbMode" .) "pxc" -}}
{{- printf "%s-haproxy" (include "firecell-5gc.pxcClusterName" .) -}}
{{- else -}}
mysql
{{- end -}}
{{- end -}}

{{/*
PXC-HAPROXY-ENV-F1: Secret <cluster>-haproxy-env, the HAProxy env of the PXC cluster
(spec.haproxy.envVarsSecret): the server line options of every data member and the health
check timeout. Kept (helm.sh/resource-policy keep) like the PerconaXtraDBCluster itself, and
also rendered outside database.mode pxc while that cluster object still exists
(database/pxc-haproxy-env.yaml): before, a switch between single and pxc created or deleted
it, and each time the operator rolled both HAProxy pods (W2 migration cut mid-copy, 15 Dec).
Usage: include "firecell-5gc.pxcHaproxyEnvSecret" .
*/}}
{{- define "firecell-5gc.pxcHaproxyEnvSecret" -}}
{{- $hap := ((.Values.database | default dict).pxc | default dict).haproxy | default dict -}}
apiVersion: v1
kind: Secret
metadata:
  name: {{ include "firecell-5gc.pxcClusterName" . }}-haproxy-env
  namespace: {{ .Values.global.namespace }}
  labels:
    {{- include "firecell-5gc.labels" . | nindent 4 }}
  annotations:
    # Kept on uninstall and on a mode switch, as the cluster object that references it: a
    # delete and re-create rolls both HAProxy pods (PXC-HAPROXY-ENV-F1).
    helm.sh/resource-policy: keep
type: Opaque
stringData:
  # Server line options of every data member in each HAProxy (operator haproxy_add_pxc_nodes.sh)
  # and the timeout of one health check (operator haproxy_check_pxc.sh).
  HA_SERVER_OPTIONS: {{ $hap.serverOptions | default "resolvers kubernetes check inter 1000 rise 3 fall 2 weight 1 on-marked-down shutdown-sessions" | quote }}
  HA_CONNECTION_TIMEOUT: {{ toString ($hap.checkTimeoutSeconds | default 1) | quote }}
{{- end -}}

{{/*
MYSQL-ZOMBIE-CONN-F1: database.waitTimeoutSeconds, the server's wait_timeout and
interactive_timeout (seconds) in mode single (mysqld arguments) and pxc (configuration,
[mysqld]). A client pod lost with its node leaves its connections open on the server until
this timeout (MySQL default 28800 s = 8 h), towards max_connections. Unset or empty: nothing
rendered (the server default). A whole number 60-28800. The DB clients reconnect after the
server closes an idle connection (UDR heartbeat ping + background reconnect, PCF pool ping
before reuse, EIR read retry on a new connection, NMS SQLAlchemy pool_pre_ping, IMS
cx-gateway); Kamailio db_mysql pings every 300 s (ping_interval default), so keep the value
well above 300 (for example 900) to avoid reconnect churn.
Usage: include "firecell-5gc.dbWaitTimeout" . -> "" or the number.
*/}}
{{- define "firecell-5gc.dbWaitTimeout" -}}
{{- $v := (.Values.database | default dict).waitTimeoutSeconds -}}
{{- if not (or (kindIs "invalid" $v) (eq (toString $v) "")) -}}
{{- $n := include "firecell-5gc.wholeNumber" $v -}}
{{- if or (not $n) (lt (int64 $n) 60) (gt (int64 $n) 28800) -}}
{{- fail (printf "database.waitTimeoutSeconds %v: a whole number of seconds 60-28800 (wait_timeout / interactive_timeout)" $v) -}}
{{- end -}}
{{- $n -}}
{{- end -}}
{{- end -}}
