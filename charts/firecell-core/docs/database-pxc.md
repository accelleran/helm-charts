# Subscriber database across servers: `database.mode pxc`

Status: chart support written, **not run on a cluster**. Every timing below is an estimate until
the lab procedures in section 6 replace it with measurements.

## 1. What the modes are

`database.mode` is the subscriber database strategy. Every database client (UDR, PCF, EIR,
fc-acs-agent, the Kamailio CSCFs and the Cx gateway, the DB hooks) reaches the database as the
Service `mysql`, port 3306, in the release namespace, in every mode. A mode changes only what is
behind that name, so a mode switch changes no NF configuration and no NF image.

| Mode | Behind `mysql:3306` | Who owns the schema | Copies |
|---|---|---|---|
| `single` (default; `mysql.enabled: true`) | the StatefulSet `mysql` (one pod, node-local volume) | the chart: init scripts on an empty volume, pre-upgrade Job | 1 |
| `pxc` | the Percona Operator's HAProxy pods of the cluster `database.pxc.clusterName` | the chart: schema Job after install and upgrade | 3 (or 5) |
| `external` (`mysql.enabled: false`) | an ExternalName or an EndpointSlice to `database.external.host` (nothing without a host) | the site | the site's |

New strategies (for example Group Replication) are new values of `database.mode`; the NF
templates do not change.

## 2. How `pxc` works

- **Members.** `database.pxc.size` (3) data members, each a full copy and a vote. A majority (2 of
  3) is a Primary Component and takes writes. A member that cannot see a majority goes
  non-Primary and refuses queries (`ERROR 1047`), so a cut-off member can never take a write that
  the others do not see.
- **Placement.** `database.pxc.nodes` names one node per member: a required nodeAffinity to these
  nodes and a required pod anti-affinity per hostname. With `database.pxc.pinOrdinals` the chart
  creates each member's data claim `datadir-<clusterName>-pxc-<n>` with
  `volume.kubernetes.io/selected-node: nodes[n]`, so member n always runs on `nodes[n]`. The
  members tolerate the RAN taint and stay bound to their node when it is lost (node-local volume).
- **One writer.** Each HAProxy sends writes to member 0 first and to the others only as backups,
  and only to a member that is Primary and Synced (the operator's health check). The check runs
  every 1 s with a 1 s timeout (`database.pxc.haproxy.serverOptions`, `checkTimeoutSeconds`): a
  member that stops answering is marked down after about 2 s and its sessions are closed. With
  the operator defaults (every 10 s, 10 s timeout) that takes up to about 20 s.
- **Node-local access.** The Service `mysql` selects the HAProxy pods with
  `internalTrafficPolicy: Local`: a client uses the HAProxy on its own node. One HAProxy runs on
  each node with database clients (`database.pxc.haproxy.nodes`); a client on a node without one
  has no database, so the clients must be placed on those nodes (NOTES says so). The chart's own
  Jobs (schema, migration, post-flight) use the operator's writer Service `<clusterName>-haproxy`
  (policy Cluster) instead, so they work from any node.
- **Galera timers.** `evs.suspect_timeout` 3 s, `evs.inactive_timeout` 10 s, gcache 1G
  (`database.pxc.configuration`). SST donor order member 2, then member 1 (`sstDonors`), so the
  writer is not the donor while another member can be.
- **Schema.** The Job `<release>-db-schema-r<revision>` waits for SQL, loads the
  init scripts into an empty database and then writes the completion row `init-scripts` in
  `firecell_meta.schema_init`, creates `mysql.user`, runs the same upgrade steps as the
  pre-upgrade Job of mode single, and fails if a base table without a PRIMARY KEY is left
  (`strictModeCheck`). Tables without the completion row (a load that stopped half way) fail
  the Job with what to drop; a partial schema is never taken for a complete one.
  Every client with a wait-for-mysql init container (see Clients) and the post-flight check
  wait for that completion row before they touch the database: the EIR and the PCF create
  tables at start, which before the load the Job would take for a partial load.
  So that this wait cannot block Helm's wait for the clients (`helm --wait`, Flux), the Job is a
  plain object of the release, one per revision (Helm deletes the previous one), created with
  the cluster object; only on the copy revision (`database.migration.fromSingle`, clients held
  at 0) is it the post-install/post-upgrade hook `<release>-db-schema`, after the copy hook.
- **Clients.** In mode `pxc` the wait-for-mysql init containers (UDR, PCF, EIR, fc-acs-agent, the
  Cx gateway and the S-CSCF) wait for an answer to `SELECT 1`, not for an open port (HAProxy
  accepts connections while no member is behind it), and then, with the schema Job, for its
  completion row.
- **Kept objects.** The cluster object, its users Secret and the data claims carry
  `helm.sh/resource-policy: keep`: an uninstall or a switch back to `single` does not delete them.
  Helm leaves a kept object as it is, with its label `app.kubernetes.io/managed-by: Helm` and its
  annotations `meta.helm.sh/release-name` / `meta.helm.sh/release-namespace`, and on install
  and upgrade it takes over an existing object whose label and annotations name the same
  release and namespace (Helm `pkg/action/validate.go`, `existingResourceConflict` /
  `checkOwnership`). So a switch back to `pxc`, or a new install under the same release name in
  the same namespace, finds the cluster, its users and its data again. A release under another
  name is refused ("exists and cannot be imported into the current release"): this guards the
  data; to hand them over, change those annotations on the objects, or delete them (the data
  claims hold the data) on purpose.

## 3. Platform prerequisite

The Percona Operator 1.20.0 (CRDs `pxc.percona.com/v1`), installed by the platform (galaxy
`firecell-6-flux`, stage `pxc-operator`) and watching the release namespace. The chart refuses
mode `pxc` when the API is absent. A node-local provisioner that honours
`volume.kubernetes.io/selected-node` (the k3s `local-path` does) must be able to create a volume
on every member's node, the RAN node included.

## 4. Failure behaviour (expected)

Writer = member 0 on fc-ha-a; HAProxy on fc-ha-a and fc-ha-b.

| Fault | Database | Clients |
|---|---|---|
| fc-ha-a lost | b + c = 2 of 3, Primary after about the suspect timeout (3 s); the HAProxy on b marks member 0 down in about 2 s and moves writes to the next member | NFs on a are gone with a; NFs on b see a write gap of about 4-8 s |
| fc-ha-b lost | a + c = 2 of 3, Primary; writes on member 0 block for about the suspect timeout | NFs on a: one 503 per request in flight, then normal |
| fc-ha-c lost | a + b = 2 of 3, as b lost | as b lost |
| fc-ha-a cut off (partition) | a = 1 of 3: non-Primary, refuses; b + c Primary | NFs on a lose the database (fail closed) |
| two servers lost | the survivor = 1 of 3: non-Primary, refuses | outage until a second member is back; never forced without the runbook |
| member 0 back (Synced) | each HAProxy moves writes back on its own clock (`rise 3`): for about 1-3 s two members may take writes in the one Primary Component (`ERROR 1213` possible at COMMIT, no divergence) | one retry or one error per transaction in that window |

## 5. Switching fc-ha from `single` to `pxc` (window, control plane down)

The data is MBs; the window is dominated by the pod stops and starts (about 30 min planned).
Registered UEs keep their PDU sessions (the database is not on the user plane); registrations
fail during the window.

**Before the window (read only):**

1. Operator ready: `kubectl get crd perconaxtradbclusters.pxc.percona.com` and the operator pod
   Running in firecell-core.
2. Images pullable on fc-ha-a, fc-ha-b and fc-ha-c (`crictl pull` of the PXC and HAProxy images).
3. Tables without a PRIMARY KEY on mysql-0, all schemas:
   `SELECT t.table_schema, t.table_name FROM information_schema.tables t LEFT JOIN information_schema.table_constraints c ON c.table_schema=t.table_schema AND c.table_name=t.table_name AND c.constraint_type='PRIMARY KEY' WHERE t.table_type='BASE TABLE' AND t.table_schema NOT IN ('mysql','sys','information_schema','performance_schema') AND c.constraint_name IS NULL;`
   The PCF ODB tables are keyed by the pre-upgrade Job (W1). Any other table listed (for example
   Kamailio's `version`) stops the migration: decide first (add a key, or the lab-only interim
   with `pxc_strict_mode=PERMISSIVE` and `sql_require_primary_key=OFF` in
   `database.pxc.configuration`).
4. Record the row counts of every table on mysql-0 (kept with the run's evidence).

**W1** (`database.mode: single`, `database.holdClients: true`, `hooks.postFlight.enabled: false`):
the pre-upgrade Job adds the missing PCF keys while the clients still run, then the clients go
to 0. mysql-0 keeps running. Check: no UDR, PCF, EIR, fc-acs-agent, CSCF or Cx gateway pod left.

**W2** (`database.mode: pxc` with `examples/values-fc-ha-pxc.yaml`, `database.holdClients: true`,
`database.migration.fromSingle: true`, `hooks.postFlight.enabled: false`): the StatefulSet
`mysql` is deleted (its claim `mysql-data-mysql-0` stays), the cluster starts, then:
- `<release>-db-migrate` copies every schema and account from the kept volume and verifies row
  counts and checksums on every member, each read after a causal read (`wsrep_sync_wait=1`) so a
  member still applying the load is not read in its older state (its log ends with `[db-migrate] OK`).
  It creates the accounts before the dump (the definers of views and routines exist) and applies
  their grants after the load (a table or routine grant needs its object). An account already on
  the cluster from a failed earlier run is kept, so a retry works while the cluster has no table of
  the source schemas. A grant on a table, column or routine that no longer exists on the source
  stops the Job before anything is copied: REVOKE it on mysql-0 first;
- the hook `<release>-db-schema` finds the schema, runs the upgrade steps and the key check.
Check: `kubectl get pxc` ready, members `datadir-...-pxc-0/1/2` bound on fc-ha-a/b/c, HAProxy on
fc-ha-a and fc-ha-b, the two Jobs succeeded. A failed Job is kept: read its log. The upgrade
fails with it, and nothing has written to the cluster except the Job.

**W3** (`database.holdClients: false`, `database.migration.fromSingle: false`, post-flight back
on): the clients start against `mysql` (the SQL wait passes only with a Primary member behind
HAProxy). Run the attach probe and the write probe (section 6.1).

**Rollback** (before or after W3): a revision with `database.mode: single` and
`database.holdClients: false`. The StatefulSet comes back on its kept claim with the data of the
window start. Writes made on the cluster after W3 are lost unless dumped back by hand. The
cluster object stays (kept); delete it by hand when it is no longer wanted. The done row of the
copy carries a fingerprint of the source (row counts and checksums): a later switch after the
single database changed refuses until the old copy (its schemas and `firecell_meta.migration`)
is dropped on the cluster, and never takes the old copy for the new one.

**Switching to `external` with a DNS host** from `single` or `pxc`: the Service `mysql` becomes
an `ExternalName`, which Kubernetes cannot do in place (immutable `clusterIP`). The upgrade
refuses while the live Service is a ClusterIP; with the clients held, delete it once
(`kubectl -n <ns> delete service mysql`) and upgrade again. An IPv4 host needs no such step.

## 6. Lab procedures (written, not run)

Node faults use the black-hole method of the HA test plan (revert timer armed first, then DROP
on every interface except SSH and the gateway, then `k3s-killall.sh`); graceful reboots where
the case says so. Only the lab owner runs them, with the user's go.

### 6.1 Probes and counters (all cases)

- **Write probe:** one pod on fc-ha-a and one on fc-ha-b, each 10 INSERT/s through `mysql:3306`
  into `firecell_meta.probe (node VARCHAR(16), seq BIGINT, at DATETIME(3), PRIMARY KEY (node, seq))`;
  each logs every statement with its latency and its error code. Write gap = the longest time
  between two acknowledged INSERTs of one prober.
- **Attach probe:** UERANSIM registration + PDU session every 5 s; the phones on the .26 gNB.
- **Member state, every 1 s on every member** (`kubectl exec` with `SHOW STATUS`):
  `wsrep_cluster_status`, `wsrep_cluster_size`, `wsrep_cluster_conf_id`, `wsrep_local_state`,
  `wsrep_flow_control_paused`.
- **Writer seen by each HAProxy:** `SELECT @@hostname` through each prober every 1 s.
- **Split-brain counter, "two primary components = 0":** for each 1 s interval, group the
  members by the `wsrep_cluster_conf_id` they report with `wsrep_cluster_status = Primary` (one
  group = one primary component), and map each acknowledged probe write to the component of the
  member that took it (`@@hostname` of that connection). The interval counts when probe writes
  were acknowledged in two different components. The counter must be **0** in every case. A
  member cut off from the others may still report its old Primary view until the Galera timers
  evict it (up to `evs.inactive_timeout`, 10 s); that alone does not count, because its commits
  cannot be certified and none is acknowledged. Record those seconds apart (stale-view time).
- **Client counters:** `1213`, `1047`, `2013`, `2006` and 503 counts in the UDR, PCF and EIR logs;
  UDR restarts; SQN per probe UE strictly increasing (no reuse).

### 6.2 Quorum rules to confirm

| Members up and connected | Expected | Check |
|---|---|---|
| 3 of 3 | Primary, writes on member 0 | `wsrep_cluster_size` 3 on all |
| 2 of 3 | Primary on both, writes continue after the suspect timeout | `wsrep_cluster_size` 2 on both, probe writes acknowledged |
| 1 of 3 (the other two lost or cut off) | non-Primary, every query refused with 1047, no write accepted | probe errors 1047 only, 0 acknowledged writes on that side |
| 1 of 3, then a second member returns | Primary again with 0 manual steps | `wsrep_cluster_size` 2, writes resume |
| all 3 stopped, then started | the operator's `autoRecovery` starts from the member with the highest seqno | 3 Synced with no manual bootstrap, row counts as before |

Forcing a single member to Primary (`pc.bootstrap`) is a runbook step that needs proof the other
members are dead and the user's go; it is never part of these cases.

### 6.3 Cases

| ID | Case | Pass |
|---|---|---|
| N3-L0 | config check after W3 | 3 members Synced, Primary on all; member 0 on fc-ha-a, 1 on fc-ha-b, 2 on fc-ha-c; HAProxy on fc-ha-a and fc-ha-b only; `SELECT @@hostname` through both = member 0; `pxc_strict_mode` ENFORCING; 0 base tables without a PRIMARY KEY; data members `qosClass: Guaranteed`; `innodb_buffer_pool_size`, `max_connections`, `temptable_max_ram`, `wsrep_sst_donor` as configured; row counts equal to the W1 record; the IMS pods reach `mysql` |
| N3-L1 | migration on fc-ha (W1-W3 above) | both Jobs succeeded; checksums equal on all members; attach and write probes OK after W3; window length recorded |
| N3-L2 | fc-ha-a lost (black-hole; later a graceful reboot) | survivors Primary ≤ 7 s; prober on b back ≤ 8 s; split-brain counter 0; 0 UDR/PCF/EIR restarts on b; after the revert, member 0 Synced by IST ≤ 60 s; failback: both HAProxy on member 0 within 5 s of each other, `1213` counted |
| N3-L3 | fc-ha-b lost | prober on a: gap ≤ 6 s; no client error beyond one per request in flight; member 1 back by IST |
| N3-L4 | fc-ha-c lost | as N3-L3; SST/IST time of member 2 recorded |
| N3-L5 | fc-ha-a cut off from b and c (partition, a stays up) | member 0 non-Primary ≤ 7 s, refuses (1047); prober on a: 0 writes acknowledged after the cut; every write acknowledged before the cut is on member 1; split-brain counter 0; after the heal, checksums equal on all members |
| N3-L6 | two lost: c, then a (both black-holed) | member 1 non-Primary, refuses: fail closed as designed; after both reverts, Primary again with 0 manual steps; no committed row lost |
| N3-L7 | back-to-back: a lost, a back and Synced, then b lost; then a lost again before it is Synced | first pair: both survived as N3-L2/N3-L3; second: record whether the cluster stays Primary (joiner counted) or fails closed, and the time from a's return to Synced (the unsafe window) |
| N3-L8 | HAProxy pod killed on fc-ha-a, then on fc-ha-b | clients on the other node: 0 failed writes; clients on the affected node back ≤ 5 s; flapping of the 1 s check under load recorded |
| N3-L9 | rollback rehearsal (on a copy of the lab values) | `database.mode: single` brings mysql-0 back on its claim with the W1 row counts |

Results go to the run's evidence with the probe logs, the member samples and the HAProxy logs.
