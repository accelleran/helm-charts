# firecell-core

![Version: 0.3.0](https://img.shields.io/badge/Version-0.3.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 1.0.0](https://img.shields.io/badge/AppVersion-1.0.0-informational?style=flat-square)

Firecell 5G Core Network (AMF, SMF, UPF, NRF, UDR, UDM, AUSF, PCF, MySQL, IMS Kamailio+Cx (Asterisk optional))

## 1. Architectural Role
The **Firecell Core** Helm chart deploys the 3GPP Release 16 5G Core Network stack. It operates in fully standalone mode with zero mandatory external runtime dependencies on RAN or NMS.

### 1.1 Stack Components
- **Control Plane (CP):**
  - **AMF** (`oai-amf`): Access and Mobility Management Function handling NGAP (SCTP 38412) and NAS signaling.
  - **SMF** (`oai-smf`): Session Management Function managing PDU sessions, IP allocation, and UPF interaction.
  - **NRF** (`oai-nrf`): Network Function Repository Function providing service registration and discovery.
  - **UDR** (`oai-udr`): Unified Data Repository storing subscriber data and policies.
  - **UDM** (`oai-udm`): Unified Data Management handling subscriber credentials and profile generation.
  - **AUSF** (`oai-ausf`): Authentication Server Function executing 5G-AKA authentication.
  - **PCF** (`oai-pcf`): Policy Control Function managing QoS rules and policy decisions.
  - **EIR** (`oai-eir`): Equipment Identity Register verifying PEI/IMEI status (`eir.enabled`).
  - **NEF** (`oai-nef`): Network Exposure Function (`nef.enabled`).
  - **NSSF** (`oai-nssf`): Network Slice Selection Function (optional, `nssf.enabled`).
  - **NWDAF** (`firecell-nwdaf`): Network Data Analytics Function (optional, `nwdaf.enabled`, section 3.14).
- **User Plane (UP):**
  - **UPF** (`oai-upf`): User Plane Function handling GTP-U packet forwarding (UDP 2152) and DNN routing (supports multi-instance and UPF HA pairs/takeover).
  - **Ext-DN** (`ext-dn`): External Data Network simulation container providing uplink routing and Internet connectivity.
- **Persistence & Storage:**
  - **MySQL Database** (`mysql`): StatefulSet storing 3GPP subscriber credentials, PCF policies, and provisioning records. Initialized automatically via SQL scripts in `sql/`.
- **Support & Agents:**
  - **FC-ACS-Agent** (`fc-acs-agent`): Auto-Configuration Server agent for TR-069 management.
  - **UDSF** (`udsf`): Unstructured Data Storage Function with Redis backend (`standalone`, `external`, or `sentinel-sidecar` / `statefulset`).
  - **N2 Front** (`cn5g-n2-front`): Optional SCTP N2 proxy/router in front of per-seat active-active AMF (`n2front.enabled`).
  - **IMS**: Kamailio P/I/S-CSCF + Cx-on-UDR by default (`ims.engine=kamailio`, `ims.cxGateway.cxSot=udr`). Asterisk-only opt-in: `examples/values-ims-asterisk.yaml`.

## 2. Standalone Atomic Lifecycle
The chart incorporates built-in Kubernetes job hooks to guarantee atomic lifecycle management (installation, upgrade, rollback, uninstallation):

- **Pre-Flight Check (`pre-install`, `pre-upgrade`):**
  - Verifies host kernel modules (specifically `sctp`).
  - Verifies network interfaces, IP availability, and cluster storage classes.
  - Aborts immediately if prerequisites are not satisfied, preventing partial or broken installs.
- **Post-Flight Verification (`post-install`, `post-upgrade`):**
  - Verifies MySQL connectivity, table schemas (`AuthenticationSubscription`), and database version seeding.
  - Confirms all Core NFs reach `Ready` status within timeouts.
  - Verifies SCTP NGAP listening state (port 38412) and GTP-U listening state (port 2152).
  - Validates end-to-end control-plane and data-path viability.
  - If any verification step fails, exits non-zero to trigger Helm's `--rollback-on-failure` automatic rollback.
- **Post-Delete Cleanup (`post-delete`):**
  - Reaps dangling ephemeral resources while respecting PVC retention policies.

## 3. Quick Start & Installation

MetalLB is **optional**. The chart ships `templates/metallb-pool.yaml` only when `network.metallb.enabled` is true (for AMF/ACS LoadBalancer VIPs toward an off-cluster gNB). Set `network.metallb.enabled: false` (and typically `network.amfServiceType: ClusterIP` or hostNetwork UPF paths) when the cluster has no MetalLB.

### 3.1 Prerequisites
1. Ensure the `sctp` kernel module is loaded on Kubernetes nodes:
   ```bash
   sudo modprobe sctp
   ```
2. Pre-create the container registry secret in the target namespace (e.g. `firecell-core`):
   ```bash
   kubectl create namespace firecell-core
   kubectl create secret docker-registry dockerhub-regcred \
     --docker-server=https://index.docker.io/v1/ \
     --docker-username=<USERNAME> \
     --docker-password=<TOKEN> \
     --namespace firecell-core
   ```
3. To try a cn5g **PR build from GHCR** instead of the Hub defaults, layer
   [`examples/values-images-ghcr.yaml`](examples/values-images-ghcr.yaml) and set
   `global.pkgVersion` to the PR tag (`pr-<NUMBER>`):
   ```bash
   helm upgrade --install firecell-core ./charts/firecell-core \
     --namespace firecell-core \
     -f examples/values-images-ghcr.yaml \
     --set global.pkgVersion=pr-<NUMBER> \
     --rollback-on-failure --timeout 15m
   ```
   That overlay points `imageRegistry` at `ghcr.io/accelleran` and expects a
   `ghcr-regcred` pull secret (`--docker-server=ghcr.io`).

### 3.2 Atomic Installation
Deploy the chart with `--rollback-on-failure` and an appropriate timeout:
```bash
helm install --repo https://accelleran.github.io/helm-charts firecell-core firecell-core \
  --namespace firecell-core \
  --rollback-on-failure \
  --timeout 15m
```

### 3.3 Atomic Upgrade
Upgrades will automatically roll back to the previous release if post-flight verification detects any regression:
```bash
helm upgrade --repo https://accelleran.github.io/helm-charts firecell-core firecell-core \
  --namespace firecell-core \
  --rollback-on-failure \
  --timeout 15m
```

#### Upgrading from an earlier chart version (0.1.0, 0.2.0)
Check these before `helm upgrade`. Each one changes what an existing install gets.
- **IMS addresses.** `ims.{pcscf,icscf,scscf,cxGateway}.ip` have no defaults any more; an install that relied on `192.168.31.205`–`.208` must set them. Without `ims.pcscf.ip` or `coreConfig.ims.pcscfIpv4` the SMF gives UEs no IPv4 P-CSCF (`0.0.0.0`), and the chart prints a warning.
- **Database.** With the chart's MySQL, the pre-upgrade Job `<release>-db-upgrade` (`hooks.dbUpgrade`) widens the callback URI columns of older schemas to `varchar(255)`, creates `MbsSubscriptionData`, creates the SIM lock table `OperatorSpecificData`, creates the two `SliceDnnPolicyDecision` tables (new in 0.3.0; with their keys, before an older PCF image creates them without one) and adds `PRIMARY KEY (<object id columns>, index)` to the 12 PCF ODB container tables (`*_PccRuleIds`, `PccRuleODB_Ref*`) that older schemas created without one (Percona XtraDB Cluster strict mode refuses DML on tables without a primary key; `hooks.dbUpgrade.pcfPrimaryKeys: false` skips only this step). If one of these tables holds two rows with the same key, the Job stops before it adds any primary key (the URI widening, `MbsSubscriptionData`, `OperatorSpecificData` and the SliceDnn tables have run by then), names the tables in its log and deletes nothing. The Helm upgrade then fails; the failed Job is kept, so `kubectl -n <namespace> logs job/<release>-db-upgrade` shows the tables. Remove the extra rows, then upgrade again. Its statements change nothing on a database that already has them. With an external database, a Percona XtraDB Cluster or `hooks.dbUpgrade.enabled=false`, run the same changes by hand: `sql/oai_db-5mbs.sql`, `sql/oai_db-sim-lock.sql`, the URI `ALTER TABLE`s in `templates/hooks/pre-upgrade-db.yaml`, and `sql/upgrade/pcf-odb-primary-keys.sql` (plain SQL, run step by step: the two SliceDnn tables when missing (`sql/upgrade/pcf-slicednn-tables.sql`), list, duplicate check, then the keys; on Percona XtraDB Cluster add the keys before ENFORCING is turned on, through one writer, and use a maintenance window, because each `ALTER TABLE` holds all cluster writes while it runs).
- **SIM lock table.** A UDM with SIM lock support (accelleran/cn5g-udm#53) reads the UE's operator-specific data from the UDR (accelleran/cn5g-udr#56) before every authentication. Without the table `OperatorSpecificData` the UDR answers 500 and the UDM refuses the authentication, so no UE can register. A UE without a row counts as unlocked. With the chart's MySQL, a fresh install gets the table from the init scripts and an upgrade from the pre-upgrade Job, before the NFs change. The post-flight Job (`hooks.postFlight`) also creates it when missing, after the NFs have started: this covers an install over a kept MySQL volume and an upgrade with `hooks.dbUpgrade.enabled` false. Until then no UE registers. In every other case create the table before that UDM starts: with an external database, a Percona XtraDB Cluster, `hooks.enabled` false, or both Jobs off, run `sql/oai_db-sim-lock.sql` by hand (`CREATE TABLE IF NOT EXISTS`, so subscriber data is kept). `helm install` and `helm upgrade` print a warning when no step of the chart reaches the database: on an upgrade when neither Job runs, on an install when the post-flight Job does not run (the init scripts skip a kept volume).
- **SIM lock: table, then UDR, then UDM.** When the images are upgraded one by one, keep this order. With the new UDR and the old UDM a lock is stored but not enforced; with the old UDR and the new UDM every SIM counts as unlocked. Lock SIMs only after both are upgraded. SIM lock needs `coreConfig.database.type: mysql`: with another database type the new UDM refuses every registration.
- **SBI TLS and OAuth2 are on** (`global.sbi.tls.enabled`, `global.sbi.oauth2.enabled`). Turning TLS on in a running core needs a maintenance window in which the UEs register again. An NMS from firecell-nms 0.2.2 or older provisions over cleartext HTTP/1.1 without a token, so a core it manages needs both set to `false`. Turn them on after that NMS is upgraded, which comes last: see *Upgrades and Rollbacks* in the [`firecell-nms`](../firecell-nms) README.
- **EIR and NEF are enabled** (`eir.enabled`, `nef.enabled`). Set them to `false` to keep the earlier set of NFs.
- **Ciphering preference.** The AMF now prefers NEA2, NEA1, then NEA0 (`coreConfig.amf.supportedEncryptionAlgorithms`). Earlier it offered NEA0 first.
- **UE-AMBR default** (`coreConfig.amf.ueAmbrDefault`) is 10 Gbps. It applies when neither the PCF nor the subscription gives one; `"1 Gbps"` restores the AMF default.
- **AMF and UPF Services.** `oai-amf` and `oai-upf<suffix>` are now always ClusterIP Services and carry the management port; the outside address moves to a new Service. For the AMF it is `oai-amf-external` (SBI and NGAP, type `amf.serviceType` / `network.amfServiceType`), for the UPF `oai-upf<suffix>-n3` (GTP-U and PFCP, type `upf.serviceType`), each with the same address annotations as before. On the upgrade Helm turns the old Service into a ClusterIP Service, which frees the address, and then creates the new one, which takes it; N2 and N3 to that address can stop while the load balancer moves it (no loss was seen with MetalLB in L2 mode; a rollback moves it back the same way), so upgrade in a maintenance window. The new Service keeps the address only when it is pinned: `network.amfExternalIP` and `network.upfExternalIP` / `upf.instances[].n3IP`, which the chart writes as the MetalLB or Cilium address annotation. Pin it before the upgrade, or expect a new address (with the Cilium provider and no `network.amfExternalIP` the AMF address comes from the pool) and update the gNBs and peers that use it. A Service named `oai-amf-external` or `oai-upf<suffix>-n3` that exists outside the release (older site manifests used `oai-amf-external`) makes the upgrade fail with "exists and cannot be imported": delete it, or adopt it by adding the label `app.kubernetes.io/managed-by: Helm` and the annotations `meta.helm.sh/release-name` and `meta.helm.sh/release-namespace`. Anything outside the chart that reads the address from `oai-amf` or `oai-upf<suffix>` must read the new Service; this includes the Cilium L2 announcement lease, whose name follows the Service (`cilium-l2announce-<namespace>-oai-amf` becomes `cilium-l2announce-<namespace>-oai-amf-external`). With the type `NodePort` the new Service gets new node ports (Kubernetes allocates them when it creates the Service): read them from `oai-amf-external` or `oai-upf<suffix>-n3` after the upgrade and update the gNBs and peers that use them. With the type `ClusterIP` nothing changes.
- **Headless N2 Service** (`amf.headlessN2.enabled`) is now on by default, except with the N2 front or `amf.n2Address`: the chart renders Service `oai-amf-n2`, the address firecell-cu's default `amf.addr` points at. If a Service of that name was created outside Helm, `helm upgrade` fails with "exists and cannot be imported into the current release". Adopt it first (label `app.kubernetes.io/managed-by=Helm`, annotations `meta.helm.sh/release-name` and `meta.helm.sh/release-namespace`), or set `amf.headlessN2.enabled: false` to keep it unmanaged. If that Service is not headless (`clusterIP` is not `None`), Helm cannot change it: delete it before the upgrade (a short N2 gap for gNBs that use it). A release whose active-active seats use `amf.activeActive.headlessServiceName: oai-amf-n2` must set `amf.headlessN2.enabled: false` (that name is immutable, and the render fails on the clash). With `helm upgrade --reuse-values`, or a values file that sets `amf.headlessN2.enabled: false` (for example a copy of an older `values.yaml`), it stays off and the CU's default `amf.addr` still fails: drop that line, or upgrade with `--reset-then-reuse-values`.
- **UPF SNAT** (`upf.enableSnat`, default `true`) now also applies to the Multus UPF. A Kamailio IMS DNN needs it `false`, plus a route back to the UE subnet (`ims.upfN6Gateway`).

### 3.4 IMS (Kamailio default) / Asterisk option
Default IMS is **Kamailio** P/I/S-CSCF + Cx gateway (`CX_SOT=udr`). MySQL init applies `sql/ims_subscribers.sql` and `sql/cx_scscf_binding.sql`.

1. Ensure hostNetwork IPs for P/I/S-CSCF and Cx exist on the node (defaults `.205–.208`).
2. Build/import `kamailio-ims` and `ims-cx-gateway` images (or set `imageOverride` to GHCR/local tags).
3. Leave `ims.mysqlHost` empty to use `mysql.<ns>.svc.cluster.local` (works with hostNetwork when ClusterIP DNS is reachable). Override only for external MySQL. `ims.mysqlPort` sets its port when it is not 3306 (for example a MySQL proxy): the CSCF and Cx gateway pods get `MYSQL_PORT`, and the wait-for-mysql init of the Cx gateway (and of the S-CSCF with the Cx gateway on) checks that port; a value outside 1-65535 fails the render. The UDR, PCF and fc-acs-agent waits check `coreConfig.database.host`, the host they connect to (before, `ims.mysqlHost` when set).
   With an external MySQL (`mysql.enabled: false`) or `ims.credentials.existingSecret`, the IMS pods mount the site's Secrets as password files, and cn5g-ims stops on an empty one. With the Kamailio IMS on, the chart refuses a root password that is empty or only newlines (`mysql.rootPassword`, `coreConfig.database.password` or the live `mysql-secrets`) and explicit `ims.credentials.*DbPassword` values that are only newlines; at install and upgrade it also refuses a found site `mysql-secrets` (`mysql.enabled: false`) without a non-empty `root-password`, or an existing IMS Secret without non-empty `kamailio-db-password` (and `cx-db-password` with the Cx gateway). `helm template` cannot look Secrets up, so it does not check the site Secrets.

**Asterisk-only** (disables Kamailio/Cx) — layer last:
```bash
helm upgrade --install firecell-core ./charts/firecell-core \
  --namespace firecell-core \
  -f examples/values-ims-asterisk.yaml \
  --rollback-on-failure --timeout 15m
```

### 3.4 Uninstallation
```bash
helm uninstall firecell-core --namespace firecell-core
```

UPF HA items (`upf.instances[].ha`): the post-delete hook leaves their nodes alone (the macvlans are the host's). On each `ha.nodes` node these stay and are removed by hand or by galaxy: the BPF pins under `ha.pinRoot` (the hook's own `/sys/fs/bpf/oai-upf*` clean-up runs on the `upf.nodeSelector` node, so pins under the default pin root go there if that is an HA node), the agent state under `upf.ha.agent.stateHostPath` (its relocated mark keeps the service addresses off on a reinstall until a give-back), the N6 policy rule, table and gateway route (a later install replaces them), and any VIP the agent left on the active node's macvlans (a reinstall's address clean-up removes it).

With `mysql.keepSecretOnUninstall: true`, the Secrets `mysql-secrets` and `ims-db-credentials` stay after `helm uninstall`. A new install under the same release name and namespace takes them over; delete them first to install under another release name.

### 3.5 NMS Access
With `nms.rbac` (the default), the chart grants ServiceAccounts `nms` and `nms-control-plane` of the [`firecell-nms`](../firecell-nms) release in `nms.namespace` (default `firecell-nms`) what the NMS needs in this namespace:

- RoleBinding `<release>-nms` to the firecell-nms chart's ClusterRole `nms-core-<nms namespace>`: reads of pods and their logs, events, and Deployments, ReplicaSets, StatefulSets and DaemonSets; ConfigMaps (read and the intent writes).
- Role and RoleBinding `<release>-nms-lifecycle`: get, patch and update on `deployments` and `deployments/scale` for the NF Deployments this release renders (`oai-amf`, `oai-smf`, `oai-pcf`, `oai-udr`, `oai-udm`, `oai-nrf`, `oai-ausf`, `udsf.serviceName`, `oai-upf<suffix>` per UPF instance, and `oai-upf<suffix>-takeover` for a UPF HA takeover item), so the NMS can restart, stop and start them.

The NMS and the core can be installed in either order: the bindings grant nothing until the NMS's ServiceAccount and ClusterRole exist.

**SMF MnS port.** With `networkPolicies.enabled` and `smf.enabled`, the SMF gets its own NetworkPolicy `smf-mns`, and `cp-isolation` leaves it out. This does not depend on `smf.fcaps.enabled`: an FCAPS-built SMF image serves its MnS on the pod IP, port 9091, even with `smf.fcaps.enabled` false. Port 9091 is open only to pods of `nms.namespace` whose `app` label is in `networkPolicies.smfMnsClientApps` (default `nms-api`, `nms-worker`, `nms-control-plane`, the firecell-nms backends that call NF MnS). With `networkPolicies.allowNmsNamespace` false or an empty `smfMnsClientApps`, port 9091 is closed to all pods. Every other SMF port keeps what `cp-isolation` admits: the same sources on every other TCP port (two `endPort` ranges around 9091) and on every UDP and SCTP port, plus SCTP 38412 from anywhere (with the AMF on) and TCP 7547 from anywhere (with `fcAcsAgent`), as in `cp-isolation`. Limitations:
- The SMF serves its MnS on 9091 only (it reads no port from the chart), so `smf.fcaps.enabled` with another `smf.fcaps.mnsPort` fails the render, with or without network policies. An existing release with a custom `smf.fcaps.mnsPort` must set it back to 9091 before it can upgrade.
- A NetworkPolicy does not apply to a host-network pod. With `smf.hostNetwork: true` the policy is not rendered and the install notes warn that 9091 on the SMF's SBI address (`smf.sbiInterface`, default `cni0`, or the FCAPS MnS interface when one is set) is not limited to the NMS.
- The policy filters pod traffic only. Traffic from a node host and traffic on Multus interfaces (the SMF N4 macvlan) are outside it.
- ICMP to the SMF pod is no longer admitted (`cp-isolation` admits all protocols; this policy lists TCP, UDP and SCTP).
- Port ranges need a CNI that supports `endPort`. Cilium translates it (the firecell-6 stack).

**Certificate of the platform monitor.** `nms.platformMonitorCert.enabled` (on by default) makes a certificate for `firecell-platform-monitor` with the chart's CA and writes it into the NMS namespace as Secret `sbi-tls-platform-monitor` (`tls.crt`, `tls.key`, `ca.crt`), like the NMS's `sbi-tls-nms`: only with `global.sbi.tls.source: helm`, only when that namespace exists, and kept by an upgrade. The Secret has no effect until the monitor mounts it. Then the monitor serves its MnS port 9091 over mutual TLS, as the NFs do. Go in this order, because the monitor refuses cleartext on 9091 as soon as it has the files, and a cleartext probe there then restarts its pod again and again:
1. Upgrade the NMS to a version that speaks TLS to the MnS of the NFs.
2. Upgrade the monitor image, move its probes to the health port 9093 and open 9093 on its Service.
3. Mount the Secret at `/etc/firecell/sbi-tls` in the monitor. Steps 2 and 3 can be one change of its Deployment.

With `source: certManager`, let the Issuer `sbi-ca` sign it in the core namespace, then copy the Secret into the NMS namespace as the [`firecell-nms`](../firecell-nms) README shows for `sbi-tls-nms`, again after each renewal (the monitor reads the files at start, so restart it then). The names below are for the NMS namespace `firecell-nms`; `source: secrets` needs the same names and usages:

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: sbi-tls-platform-monitor
  namespace: firecell-core
spec:
  secretName: sbi-tls-platform-monitor
  commonName: firecell-platform-monitor
  dnsNames:
    - firecell-platform-monitor
    - firecell-platform-monitor.firecell-nms
    - firecell-platform-monitor.firecell-nms.svc
    - firecell-platform-monitor.firecell-nms.svc.cluster.local
  duration: 8760h
  renewBefore: 720h
  privateKey:
    algorithm: ECDSA
    size: 256
  usages:
    - client auth
    - server auth
  issuerRef:
    name: sbi-ca
    kind: Issuer
```

**MnS port of the other control-plane NFs.** With `networkPolicies.enabled`, each enabled AUSF, UDM, UDR, PCF, NRF, EIR, NEF, UDSF and NWDAF gets its own NetworkPolicy `<nf>-mns` (for example `udm-mns`), the same as `smf-mns`, and `cp-isolation` leaves it out. The MnS port 9091 (fixed in the NFs, which read no port from the chart; another `<nf>.fcaps.mnsPort` is refused) is open only to pods of `nms.namespace` whose `app` label is in `networkPolicies.nfMnsClientApps` (default `nms-api`, `nms-worker`, `nms-control-plane`). With `networkPolicies.allowNmsNamespace` false or an empty `nfMnsClientApps`, the MnS port is closed to all pods. Every other port keeps what `cp-isolation` admits, and the `smf-mns` limitations above apply (pod traffic only, no ICMP, `endPort`). The UPF is outside these policies.

Every install and upgrade also writes ConfigMap `<release>-release-info` (label `firecell.io/release-info: "true"`) in the release namespace, for the NMS support bundles and drift checks, since the NMS reads no Helm release Secret. `release.json` holds the release, namespace, chart (`<name>-<version>`), appVersion, revision, render time (`renderedAt`, UTC), a SHA-256 digest of the values (`valuesDigest`) and the image of every container the chart renders (`images`, keyed `<workload>/<container>`, taken from the rendered pods themselves). `history.json` keeps up to 20 earlier `release.json` records, newest first, read back from the live ConfigMap with `lookup`; it starts empty after `helm template` or a client-side dry run. Neither holds any values content or anything from a Secret. `helm rollback` reapplies the stored manifest of the target revision, so the record and its history roll back with it.

### 3.6 Active-active seats list (AD-130)
`amf.activeActive.seats` is the one list of per-seat AMF seats, in seat order: the index is the position, and each entry has a `pointer` (the seat's AMF Pointer, a quoted string of 2 hex digits 00-3F, unique) and an optional `address` (the seat's N2 address for the N2 front: `host[:port]`, `[IPv6]:port`, or a list on one port, unique across seats; leave it out or null for the default `<statefulSetName>-<index>.<headlessServiceName>.<namespace>.svc.<clusterDomain>:38412`). Seat 0 must keep `coreConfig.amf.amfPointer`. From it the chart renders ConfigMap `oai-amf-aa-seats` with `AMF_AA_SEAT_POINTERS` (for every AMF seat, for example `01,02,03`) and `N2F_SEATS` (for the N2 front, for example `0:01:<addr>,1:02:<addr>`), so the two cannot drift. Limits:
- All addresses of one seat must use one port: the N2 front takes the port of the first address and ignores the others, so the render fails on mixed ports. Two seats with the same address also fail.
- At most 32 seats (0-31): the AMF refuses seats above `kMaxUsableSeat` 31 (accelleran/cn5g-amf#273) until it raises that cap, after the NGAP codec fix accelleran/cn5g-common-src#141. The render fails above 32.
- With `--set`, write pointers that look like numbers (`10`, `20`) with `--set-string`, or the render refuses them as not a string.
- With `seats` empty (the default) nothing is rendered. With `seats` set and `amf.activeActive.enabled` false, only the ConfigMap is rendered and no workload reads it; §3.7 describes the workloads that do.

### 3.7 Per-seat AMF and N2 front workloads (AD-152, draft)
Both are off by default; with them off the render is the same as without these keys.
- `amf.activeActive.enabled` (needs `seats`) renders the AMF as StatefulSet `statefulSetName` (default `oai-amf-aa`) instead of Deployment `oai-amf`: one pod per seat (replicas = number of seats), `podManagementPolicy: Parallel`, `updateStrategy: RollingUpdate`, the same pod spec and labels (`app: oai-amf`). Headless Service `headlessServiceName` (`clusterIP: None`, `publishNotReadyAddresses: true`, SCTP 38412, the SBI ports and MnS 9091) is its `serviceName` and gives each seat its default N2 address `<statefulSetName>-<n>.<headlessServiceName>.<namespace>.svc`; Service `oai-amf` stays over all seats. Each seat gets `AMF_ACTIVE_ACTIVE=true`, `AMF_AA_SEAT_POINTERS` from ConfigMap `oai-amf-aa-seats`, `STATEFULSET_NAME` and `AMF_INSTANCE_NAME` (the pod name), no `NF_SEAT`; the AMF takes its seat from the ordinal in its hostname. `AMF_AA_SEAT0_INSTANCE_ID` and `AMF_AA_SEAT0_INSTANCE_NAME` are written only when `seat0InstanceId` and `seat0InstanceName` are set (FIXME(L3-A1): read by the AMF identity PR, not yet). The shared AMF config keeps its one served GUAMI with `coreConfig.amf.amfPointer`, which is seat 0's pointer. Readiness probes read `/ready` when `amf.readyMarker.enabled` is true and `/health` otherwise; startup and liveness stay on `/health`.
- The render fails with `amf.warmStandby.enabled`, `amf.n2Address.enabled` (N2D-1), `amf.headlessN2.serviceName` equal to `headlessServiceName`, `headlessServiceName` `oai-amf`, and `amf.fcaps.intentMode` pvc (one ReadWriteOnce claim for all seats). With the UDSF on (`udsf.enabled` or `coreConfig.amf.enableUdsf` yes, the defaults) it also fails unless `amf.activeActive.preview` is true (per-seat UDSF leases and records are in `cn5g-amf` RC03, while the chart preview gate remains in place).
- `n2front.enabled` (needs `amf.activeActive.enabled` and Kubernetes 1.28 or later) renders StatefulSet `n2-front` (`replicas` front endpoints, default 2; `podManagementPolicy: Parallel`; `updateStrategy: OnDelete`; hard pod anti-affinity on `kubernetes.io/hostname`), PodDisruptionBudget `n2-front` (`maxUnavailable: 1`), ConfigMap `n2-front-ext-addrs` and one macvlan NetworkAttachmentDefinition `<nadNamePrefix>-<i>` per entry of `n2front.network.masterInterfaces` (1 or 2, IPAM none), attached as `net1`/`net2`. Each pod runs containers `sctp-holder` (`n2f-sctp-holder`) and `n2f` (`n2f`), sharing an emptyDir at `/run/n2f` (`medium: Memory`, `sizeLimit: 16Mi`; `N2F_HOLDER_SOCK=/run/n2f/holder.sock`). `n2f` runs as `runAsUser`/`runAsGroup` (non-root, no capabilities). `sctp-holder` runs as UID 0 with group `runAsUser`, only `NET_ADMIN` (drop ALL; plus `NET_RAW` when `n2front.compat.addrs` is set), `allowPrivilegeEscalation: false`, a read-only root filesystem and seccomp `RuntimeDefault` (AD-203): for a non-root UID `capabilities.add` only sets the bounding set, so the address add would fail. It gets `N2F_HOLDER_PEER_UID` (`runAsUser`), the only peer it accepts on its socket. Both get `N2F_SITE`, `N2F_ENDPOINT_ID` (the ordinal, from the pod label `apps.kubernetes.io/pod-index`), `N2F_AMF_NAME`, `N2F_PLMN` (`coreConfig.mcc`-`coreConfig.mnc`), `N2F_AMF_REGION_ID` (`coreConfig.amf.amfRegionId`), `N2F_AMF_SET_ID` (`coreConfig.amf.amfSetId` converted from hex to decimal), `N2F_SEATS` from ConfigMap `oai-amf-aa-seats`, `N2F_EXT_PORT`, `N2F_HOLDER_MAX_ASSOCS` and the timer values. `N2F_EXT_ADDRS` differs per endpoint: `n2front.extAddrs[i]` is written to key `i` of ConfigMap `n2-front-ext-addrs`, and a short shell start line in each container reads its own key before it execs the binary. There is no Service for N2 and no probe; the headless Service `n2-front` carries only the MnS port (N2-10, below). The render fails without the image, with an empty or invalid `site` or `amfName`, with `extPort` outside 1-65535, with 0 or more than 2 `masterInterfaces`, with `replicas` outside 1-255, with `holderMaxAssocs` below 2 x seats + 1, or with `extAddrs` not one list of 1-2 numeric addresses per endpoint.
- Still pending (tracked as follow-ups): a published default image (GHCR `cn5g-n2-front`; `n2front.image.repository` and `tag` are required); the startup probe (holder socket present and `n2f` connected) and the liveness probe (the logic heartbeat, accelleran/cn5g-n2-front#8: no probe may depend on the lease-gated SCTP listener). The fronts stay off the RAN witness node with `n2front.nodeSelector`, or with `ha.placement.mode: spread` through the core node label `ha.placement.coreNodeLabel`.
- **Preview gate:** `n2front.enabled` requires `n2front.preview: true` until the front has run with a real gNB on a cluster. `n2front.probes.startup` / `.liveness` / `.logicLiveness` (default off) add a startup probe on both containers, a liveness probe on sctp-holder (holder stats file) and one on n2f (logic heartbeat file, needs an n2-front image with `N2F_LOGIC_HEARTBEAT_MS`); no probe depends on the lease-gated SCTP listener or the N2 address.
- **N2 path:** with the front on, Service `oai-amf` is `ClusterIP` with no NGAP port, and `amf.headlessN2` is off by default and refused when set to true: N2 goes only through the front to the seats' headless DNS (the post-flight hook checks NGAP on the headless Service). With A-A on and the front off, `oai-amf` keeps today's N2 path, and the headless `oai-amf-n2` lists only Ready seats: `publishNotReadyAddresses` is false unless `amf.headlessN2.publishNotReadyAddresses` is set, also with an explicit `amf.headlessN2.enabled: true` (an install that had it true before now drops a starting or draining seat from the N2 DNS answer).
- **Restarts:** the seats and the front read the seat lists (and the front its addresses) once at start; the pod templates carry `checksum/aa-seats` (and `checksum/n2front-ext-addrs`), so a change restarts the seats; the front (`OnDelete`) takes it at its next pod deletion.
- **Switching:** turning `amf.activeActive.enabled` on or off replaces the running AMF (Deployment `oai-amf` ↔ StatefulSet): every NGAP association resets, and the old AMF and seat 0 briefly share the AMF Pointer while the old pod terminates. `headlessServiceName` cannot be changed later: a StatefulSet's `serviceName` is immutable, so `helm upgrade` fails.
- **Seat DNS (AD-199-upd2):** the headless Service `headlessServiceName` publishes not-Ready seats too (a draining seat stays reachable for the N2 front until its drain ends) and carries port `mns` 9091. The NMS reads a seat's MnS at `<statefulSetName>-<n>.<headlessServiceName>.<namespace>.svc:9091`. Nothing uses the headless Service name itself as an SBI target.
- **AMF MnS policy (AD-199-upd2):** with network policies on, the AMF (the seats or the single-AMF Deployment) has its own NetworkPolicy `amf-mns` and `cp-isolation` leaves `oai-amf` out: 9091 only from `nms.namespace` pods whose `app` is in `networkPolicies.amfMnsClientApps`; every other port keeps the `cp-isolation` sources. The AMF serves its MnS on 9091 only, so another `amf.fcaps.mnsPort` fails the render.
- **AMF stop budget:** the AMF pods (Deployment or seats) render `terminationGracePeriodSeconds` from `amf.terminationGracePeriodSeconds`. Empty (the default) derives it: the Kubernetes default 30, or the AMF's SIGTERM stop budget below rounded up to whole seconds, whichever is larger. A value that is set is used as it is, and the render refuses one below the AMF's SIGTERM stop up to its UDSF lease release, using the bounds in the AMF and common-library code (amf 7a84ab22, cs f3259619): with `amf.warmStandby` first the holder label removal (at most 1.5 s), then the HTTP/2 stop 3 s + 1.5 s, the UDSF write flush 5 s, the NRF deregistration 1 s, and one lease call bounded by `coreConfig.httpRequestTimeoutMs` with A-A off or by at most 2.5 s on the seats (the TTL/6 cap at the default 15 s TTL). Without the UDSF the flush and the lease call drop out. With A-A off and the UDSF, an `httpRequestTimeoutMs` above 19500 (18000 with `amf.warmStandby`) gives a derived grace above 30 s. **Upgrade:** an install with a larger `httpRequestTimeoutMs` renders the longer derived grace; one that sets `amf.terminationGracePeriodSeconds` below the budget is refused with the value to use. The HTTP/1 server shutdown at the start of the stop has no bound of its own and is not counted. If the kubelet killed the AMF before the release, the lease would free only at its expiry, so a peer or the front would adopt later. The bounds are code constants: re-check them on each AMF pin bump.
- **A-A site (AD-337b):** the AMF and SMF seat leases carry a site, `amf.<site>.seat-<n>` and `smf.<site>.seat-<n>`. The chart renders `NF_SITE` on the AMF and SMF seats from `amf.activeActive.site`, else `site0` (the NFs' default). The value must be 1-32 characters `a-z`, `0-9` and `-` (cs `udsf/nf_seat.cpp`).
  - **N2 front:** keeps `N2F_SITE` = `n2front.site`. With the front on, that must equal `amf.activeActive.site` (or `site0` when it is empty), because the front looks for the AMF seat leases under its own site. A difference is refused.
  - **Changing the site renames the seat leases**, and nothing adopts the old lease's records yet. A renamed AMF seat restores none of them. A renamed SMF seat keeps its sessions in memory, but cannot write their records until the old lease's expiry plus the adoption grace. After that, only a write that carries the record's generation (If-Match) takes a record over; any other write is refused with 428. An SMF that restores only its own records (restore by owner) skips them. So drain the AMF and SMF seats before you change `amf.activeActive.site`. The chart cannot see the running site, so it does not refuse a change.
  - **Upgrade:** a release with the front on and `n2front.site` other than `site0` but no `amf.activeActive.site` now fails to render. That config never worked: the front looked for seat leases the AMF never took (`n2f-seat-leases-missing`). Drain the seats, then set both keys to the same value.
- **Switch guard (L1, AD-202):** the render fails while the other AMF kind still exists in the cluster (Deployment `oai-amf` when turning A-A on, the seat StatefulSet when turning it off). The make-before-break move from the single-AMF Deployment to the seats (R-1, PLAN-HA-SWITCH §2a) is not built yet: it needs the AMF migration rule and a chart step that keeps the Deployment until seat 0 has taken over. Until then: a maintenance window (`amf.enabled: false` first; this stops the AMF service and does not meet R-1), or `amf.activeActive.allowDirectSwitch` (preview). Until accelleran/ocudu#1090 lands, the gNB re-runs NG Setup towards the N2 front anyway, so this one-time move is the short-window R-1 exception of AD-186(c). `helm rollback` skips the check. The check reads the cluster (`lookup` of the AMF Deployment, StatefulSet and pods), so `helm template` and client-side dry runs never run it, and the identity that renders the release (for example the Flux helm-controller ServiceAccount) needs get/list on deployments, statefulsets and pods in the core namespace; without it the render errors.
- **UDSF cas-on (AD-201):** with A-A or the front on (or `udsf.casAllowed`), every UDSF replica gets `UDSF_CAS_ALLOWED=true`. The mode itself is a one-time step per site, after all replicas run with it: `udsf mode cas-on --replicas <N>` inside a UDSF pod. It needs Redis 7 or later and durable writes: AOF with `appendfsync always` (single Redis), or `min-replicas-to-write` ≥ 1 with `UDSF_WAIT_MS` > 0 (HA). Order: casAllowed, then cas-on, then A-A on; the reverse to switch off. FIXME(AD-201): the chart does not yet run it as a post-install Job or set the Redis durability.
- **NMS (L2):** the lifecycle Role grants get, patch and update on the StatefulSets, without `scale`: their replica counts follow the seat list and `n2front.extAddrs`.
- **N2 front, N2-6a:** the holder gets `NET_ADMIN` (effective as UID 0, AD-203), `N2F_HOLDER_PEER_UID`, `POD_UID`, `N2F_UDSF_URI` (the UDSF Service, https with the SBI CA when SBI TLS is on, plus the front's own certificate `<secretPrefix>-n2-front` when client certificates are required) and `N2F_EXT_IFACES`; `n2front.extAddrs` entries are `address/prefix`. The front needs `udsf.enabled`; the UDSF must run in cas-on mode: the chart sets `UDSF_CAS_ALLOWED` on the UDSF when the front is on, and the mode switch itself (`udsf mode cas-on`) is the manual step above until the chart runs it (FIXME(AD-201)). `n2front.site` is 1-32 characters `a-z0-9-`.
- **N2 front, N2-10 (accelleran/cn5g-n2-front#34, AD-286):** the `n2f` container serves the front's FCAPS MnS (read-only ProvMnS, alarms, PM) on port 9091 (`ports: mns`), with `POD_IP` from `status.podIP` and `N2F_MNS` from `n2front.mns.enabled` (default on). In Kubernetes the MnS starts only when its listen host equals `POD_IP`; without `POD_IP` it stays off and N2 is still served. With SBI TLS on, `n2f` mounts the front's SBI certificate (Secret `<secretPrefix>-n2-front`) too, so an image with MnS TLS (accelleran/cn5g-n2-front#55) answers only mutual TLS there: upgrade the NMS first. The chart does not set `FCAPS_MNS_LISTEN_HOST`, `FCAPS_MNS_ROOT` or `FCAPS_MNS_ADVERTISE_HOST` (operator overrides). The headless Service `n2-front` (`clusterIP: None`, port `mns` 9091/TCP, no port with `n2front.mns.enabled` false, `publishNotReadyAddresses: true`) is also the StatefulSet's governing Service. `sctp-holder` writes `holder-stats.json` into `/run/n2f` every `n2front.holderStatsMs` (`N2F_HOLDER_STATS_MS`, 1000-60000; empty: the holder default) and `n2f` reads it. n2-front has no writable CM in this release; `FCAPS_CM_DATASTORE` points into the pod's emptyDir and holds nothing. With network policies on, the front has its own NetworkPolicy `n2-front-mns` and `cp-isolation` leaves `n2-front` out: 9091/TCP only from `nms.namespace` pods whose `app` is in `networkPolicies.n2frontMnsClientApps` (and only with `allowNmsNamespace` and `n2front.mns.enabled`), SCTP on any port only from the AMF seat pods (the seats' packets on the internal associations the front opens; the CNI must support SCTP), nothing else. The front pods never use the host network (no value sets it, and a chart test checks it): the MnS bind rule cannot tell a host-network pod, so AD-286 holds only by this construction. Limitation: NetworkPolicy does not cover the Multus N2 paths; the bind rule keeps the MnS off them.
- **N2 front, compatibility address (N2-6c, AD-283):** `n2front.compat.adoptionGraceMs` (`N2F_UDSF_ADOPTION_GRACE_MS`) defaults to the adoption grace this chart gives its UDSF (2000, or `udsf.redis.sentinel.adoptionGraceMs` on a Sentinel site). An explicit value must equal it: after the role-lease release the holder keeps the address for G_holder − 850 ms while a successor may take it after G_udsf, so a larger value lets two fronts hold the address and a smaller one leaves a gap. Only when `udsf.host` names another UDSF may it differ, and it is then required (that UDSF's `UDSF_ADOPTION_GRACE_MS`). With compat on, v4-mapped IPv6 addresses are refused in `compat.addrs` and `extAddrs`, in any zero spelling, as the holder refuses them since accelleran/cn5g-n2-front#33. IPv6 entries in `extAddrs` and `compat.addrs` must be in an RFC 4291 §2.2 text form: 8 groups of 1-4 hex digits, or at most 7 with one `::`. A dotted IPv4 tail (`::ffff:a.b.c.d`, `64:ff9b::a.b.c.d`) is refused. Limitation: the duplicate checks compare the address text, so two spellings of one IPv6 address pass the render.
- **N2 front, probe and image hold (AD-375):** `n2front.rcuProbe` (`N2F_RCU_PROBE`, 0 or 1), `n2front.probeVerify` (`N2F_PROBE_VERIFY`, 0 or 1) and `n2front.imageHoldMaxMs` (`N2F_IMAGE_HOLD_MAX_MS`, 100-5000) go to the `n2f` container only, and only when set; empty keeps the n2f defaults (1, 0, 2000), so the default render is unchanged. Set `rcuProbe: 0` for AMF images without accelleran/cn5g-amf#274 (no RAN CONFIGURATION UPDATE probe), and `probeVerify: 1` once the AMF images send an AMF CONFIGURATION UPDATE on every RCU bind (A-6b). A value out of range fails the render, because n2f would not start with it. A set `imageHoldMaxMs` must also be below `holdUnreachableMs` and `holdNoSeatMs` (an empty hold counts as the n2f default 6000). That rule is checked only when `imageHoldMaxMs` is set, so a release with a short hold and no image hold renders as before; the default 2000 is not checked against the holds (neither n2f nor the chart does), so with a hold of 2000 or less set `imageHoldMaxMs` below it. The three values are numbers: a quoted value is refused. `probeVerify` has no effect with `rcuProbe: 0`, where no seat joins by the probe.

### 3.8 SMF seats (AD-214, draft)
- `smf.activeActive.enabled` (default off; needs `preview` and the UDSF) runs the SMF as StatefulSet `oai-smf-aa` (`replicas` seats, default 1; `podManagementPolicy: Parallel`; RollingUpdate, one seat at a time) instead of Deployment `oai-smf`. Off, the Deployment is rendered exactly as before. `replicas` 2-32 run several seats; they need a cn5g-smf image that gates seat >= 1 on the UDSF `ownerMarker` (accelleran/cn5g-smf#281); with an older image seats >= 1 stay not Ready. `smf.activeActive.upfHoldS` (`SMF_AA_UPF_HOLD_S`, 0-86400 s, unset by default) sets the UPF hold the SMF asks for a lost seat's sessions. The seat drain (S-5) is not built, so `preview` stays required. `smf.activeActive.mpas` (`SMF_AA_MPAS`, default `false`) should stay `false` until P3. The non-HA 1-seat profile is a separate change (PLAN-HA-SWITCH §8).
- **Services:** the headless governing Service `oai-smf-aa` (`publishNotReadyAddresses: true`; ports http 8080, n4 8805/UDP, mns 9091) gives each seat its FQDN `oai-smf-aa-<n>.oai-smf-aa.<namespace>.svc.<clusterDomain>`: the PFCP Node ID of seats 1 and up (seat 0 keeps today's), the host of its seat-channel URI and its MnS address for the NMS. Service `oai-smf` stays the Ready-only set-level SBI Service; nothing uses the headless name as an SBI target. `smf.location_api_root` and `SMF_AA_SBI_SET_URI` are `<scheme>://oai-smf.<namespace>.svc.<clusterDomain>:8080`; a different `coreConfig.smf.locationApiRoot` is refused.
- **Seat env** (read by `cn5g-smf`): `SMF_ACTIVE_ACTIVE`, `STATEFULSET_NAME`, `NF_SITE` (from `amf.activeActive.site`, else `site0`), `SMF_AA_NODE_ID_DOMAIN`, `SMF_AA_SBI_SET_URI` (drain target), `SMF_SET_ID` (`set<setId>.smfset.5gc.mnc<MNC>.mcc<MCC>`, both 3 digits), `SMF_ADVERTISE_NF_SET` (keep false until the NRF slice, LLD-SBI §9), `SMF_AA_MPAS` (when `mpas: true`), `SMF_AA_UPF_HOLD_S` (when `upfHoldS` is set), `SMF_AA_DRAIN_TIMEOUT_S`, and the file markers `NF_READY_FILE`, `NF_DRAIN_FILE`, `NF_DRAINED_FILE`.
- **Drain, grace, and readiness:** readiness is `test -f $NF_READY_FILE` every second (the SMF removes the file at drain step 1). `preStop` creates `NF_DRAIN_FILE` and waits for `NF_DRAINED_FILE`, at most `drainTimeoutS` + 5 s; the kubelet sends SIGTERM (the normal shutdown, which releases the seat lease) after it. `terminationGracePeriodSeconds` is `drainTimeoutS` + 5 + `ceil(smf.shutdownDrainBudgetMs / 1000)` + 5 (150 s at the defaults); a smaller override is refused. On the single-SMF Deployment (`oai-smf`), `smf.terminationGracePeriodSeconds` (default 30) and `smf.shutdownDrainBudgetMs` (empty = SMF default 20000 ms) enforce `budget + 5000 <= terminationGracePeriodSeconds * 1000`. Until S-5 the SMF never writes `NF_DRAINED_FILE`, so stopping a seat takes the full preStop wait.
- **N4:** one seat may use the Multus static N4 address (`smf.n4IP`; seat 0 keeps it). More than one seat with it is refused until GS-22 / S-D13 is decided (tracked as a follow-up). More than one seat on the pod network needs `n4NoMasquerade: true`: the site asserts that SMF → UPF N4 traffic is not masqueraded (the UPF N4 subnet is excluded from SNAT, a galaxy change, AD-204). With SNAT, a seat's CP F-SEID is not the source address of its PFCP association, and the UPF deletes the sessions moved to that seat at the drain (AD-190-upd).
- **Seat 0 and the old names:** the existing headless Service `oai-smf-pfcp` resolves to every seat when the seats are on, so anything configured with that name reaches any seat; each seat sets up its own PFCP associations. Nothing in the chart dials it.
- **Refused:** `smf.hostNetwork`, `smf.fcaps.intentMode` pvc, `headlessServiceName` oai-smf, more than 32 seats, a bad `setId`.
- **Switch:** the render fails while the other kind still exists (Deployment `oai-smf` or one of its pods for A-A on; the seat StatefulSet or one of its pods for A-A off), as for the AMF (AD-202). The make-before-break migration to seat 0 (LLD-SMF-SEATS-DELTA §3.8) is not built yet: use a maintenance window (`smf.enabled: false` first, which stops the SMF and does not meet R-1) or `smf.activeActive.allowDirectSwitch` (preview). The check reads the cluster (`lookup`), so `helm template` never runs it, and the rendering identity needs get/list on deployments, statefulsets and pods.
- **Also with the seats:** a preferred pod anti-affinity on `kubernetes.io/hostname` (one seat per node when the nodes have room, as the AMF seats; added to `smf.affinity` or `global.affinity`); PodDisruptionBudget `oai-smf-aa` (`maxUnavailable: 1`; the AMF seats get the same, `oai-amf-aa`); every UDSF replica gets `UDSF_CAS_ALLOWED=true` (AD-201); the NMS lifecycle Role may get, patch and update StatefulSet `oai-smf-aa` (no `scale`: the seat count follows `replicas`); the SMF SBI certificate also lists every seat's FQDN (AD-181), and a change of those names re-issues that one certificate (Secret annotation `firecell.io/sbi-dns-names`). FIXME(limitation): one certificate and key for all seats; with `global.sbi.tls.source` secret the site adds the seat names.

### 3.9 N2 address on the AMF pod (N2D-1, `amf.n2Address`)
With `amf.n2Address.enabled`, the gNB reaches the AMF at one address (`amf.n2Address.cidr`, e.g. `192.0.2.158/24`) on the AMF pod itself, not on a Service. The chart renders the NetworkAttachmentDefinition `amf.n2Address.nadName` (macvlan on `amf.n2Address.masterInterface`, mode `amf.n2Address.mode`, IPAM none) and attaches it to the AMF pods as `net1`, without an address; with warm standby both pods get it. The AMF adds the address on `net1` only while it holds the UDSF writer lease `amf-control-plane` (ARP probes first, gratuitous ARPs after) and removes it before its lease deadline. The `n2-addr-guard` sidecar removes it once that deadline has passed (an AMF that hangs or crash-loops) and never adds it. The AMF container gets `NET_ADMIN` and `NET_RAW` (address, ARP probes, gARP), the guard `NET_ADMIN` only; nothing runs privileged or on the host network. Service `oai-amf` becomes `ClusterIP` with the SBI (and MnS) ports only, and the post-flight hook skips its NGAP endpoint check.

- Needs: the UDSF; Multus with the macvlan plugin on every node that can run the AMF; the parent NIC under the same name on those nodes, on the N2 L2 segment; AMF images with the lease-gated N2 address (FIXME: link the cn5g-amf PR). An older AMF image does not start: its config validation reads the address of net1 before it holds the lease, and net1 has none.
- The render fails with `amf.headlessN2.enabled` set to true or the N2 front (`n2front.enabled`). Left unset, the headless N2 Service is simply not rendered.
- Keep the address out of `network.metallb.cp.poolRange`, Cilium LB-IPAM pools and node-level keepalived.
- Limits: `net1` bypasses Cilium NetworkPolicy; in macvlan bridge mode a gNB on the AMF's own node cannot reach the address.
- Needs `amf.readyMarker.enabled` and `coreConfig.httpRequestTimeoutMs` below 30000: the AMF binds NGAP only with the lease, so readiness comes from the ready marker, and the startup and liveness probes read `/alive` (as with warm standby), so an AMF waiting for the lease during a UDSF outage is not restarted.
- RAN charts: firecell-cu's default `amf.addr` is the headless Service `oai-amf-n2`, which this mode refuses. Set the CU's AMF address to `amf.n2Address.cidr`'s address.

### 3.10 UDSF Redis client modes and StatefulSet layout (`udsf.redis`)
`udsf.redis.mode` selects how the UDSF connects to Redis:
- **`standalone` (default):** in-chart `udsf-redis` Deployment, Service, and optional PVC (`udsf.redis.persistence`, AOF with `always` or `everysec`).
- **`external`:** single master-only Redis outside the chart at `udsf.redis.external.host`:`udsf.redis.port` (optional AUTH via `udsf.redis.auth.existingSecret`).
- **`sentinel-sidecar`:** an HAProxy sidecar inside the UDSF pod on `127.0.0.1:<port>` (HTTP `/ready` monitor on `udsf.redis.sentinel.sidecar.monitorPort`, default `8405`) that forwards only to the backend in `udsf.redis.sentinel.instances` reporting `role:master`. Requires `udsf.redis.sentinel.writeFenceAcknowledged: true`, and configures `UDSF_ADOPTION_GRACE_MS` (`adoptionGraceMs`, minimum 4500 ms or 3000 ms with `sendBasedRenewSchedule: true`), `UDSF_WAIT_MS` (`waitMs`), and `UDSF_NFWIDE_DURABLE` (`nfWideDurable`).

**Store profile (`udsf.store.mode`, unset by default):** one name for the store strategy, mapped onto the keys above and below: `single` (one data copy: the standalone Redis, or the StatefulSet with `instances: 1`, `durability: a`), `sentinel` (`layout: statefulset`, `instances: 3`, `durability: b`, `failover: true`, `templateRevision: 2`, `udsf.replicas` 2 or more, `cmInRedis: true`), `external` (`layout: standalone` with `mode: external` or `sentinel-sidecar`); `cluster` is reserved and refused. The profile does not set the keys: the render fails on any key that disagrees and names it, so a profile never skips a W-4 step (set `sentinel` at U5; leave it unset during U1-U4). Unset, the render is as before.

**StatefulSet layout (W-4a, `udsf.redis.layout: statefulset`, draft):**
With `udsf.redis.layout: statefulset` the chart runs the UDSF Redis as StatefulSet `udsf-redis` (Valkey 9.1.4, pinned by digest) instead of the `udsf-redis` Deployment (LLD-REDIS-HA v0.3.11 §9.7, W-4 design rev 5). The default, `standalone`, renders as before.

- **Objects:** the StatefulSet (`instances` 1 or 3, one copy per node, PVCs `data-udsf-redis-<n>` with `persistentVolumeClaimRetentionPolicy` Retain on delete and scale-down; not lab-checked); the per-instance Services `udsf-redis-<n>` (`publishNotReadyAddresses`); the PDB with 3 copies; the ConfigMaps `udsf-redis-agent-r<templateRevision>` (immutable), `udsf-redis-seed`, `udsf-redis-knobs` and `udsf-redis-w4-state`. Every pod has the `sentinel` and `ha-agent` native sidecars; the UDSF reaches the primary on 127.0.0.1 through the HAProxy sidecar of `udsf.redis.mode` sentinel-sidecar.
- **Steps:** each release changes one of `layout`, `instances`, `durability` (`a` → `b-redis` → `b`, one step at a time), `failover`, `appendfsync` and `templateRevision`. The render compares the values with the live `udsf-redis-w4-state` ConfigMap and refuses more than one change. The cut-over from the standalone Deployment is its own release with `instances: 1`, and the move back to `standalone` is refused (the standalone Redis would start empty). The cut-over also starts empty: the new store has no UDSF contexts, so the NFs' lease renewals get 409, the NFs demote and restart and the UEs register again (LLD-REDIS-HA §8.9). Do it in a maintenance window. The `udsf-redis-converge` pre-upgrade hook applies `min-replicas-to-write`, `min-replicas-max-lag` and `appendfsync` with `CONFIG SET` + `CONFIG REWRITE`, so no step restarts the primary. Before the first `min-replicas-to-write 1`, the hook checks that both replicas are online. The hook runs only in a release that changes `durability` or `appendfsync`, so a copy that is down fails only such a step, not other upgrades.
- **No `helm rollback` across a step:** the way back is the opposite step as a forward release. A Flux HelmRelease that carries a step sets `spec.upgrade.remediation: {retries: 0, remediateLastFailure: false}` explicitly.
- **Sentinel failover (U5, stage 0):** `failover: true` needs `instances: 3`, `durability: b`, `templateRevision: 2` (the stage-0 agent, set at U1 or as its own release U4b) and an upgrade from U4. The pre-upgrade hook `udsf-redis-sentinel-on` adds the `udsf` monitor on the three Sentinels (quorum 2, `down-after-milliseconds` 2000, `failover-timeout` 10000, `parallel-syncs` 1); `failover: false` again (D2) runs `udsf-redis-sentinel-off` (`SENTINEL REMOVE`), which needs `udsf-redis-0` as the primary. Agent revision 2 announces each copy at its Service ClusterIP, joins the primary the Sentinels name (checked with `ROLE`), and never restarts a copy the Sentinels name as primary: it holds it down until Sentinel fails over. Without a Sentinel monitor it decides as revision 1 (ordinal 0 primary). Stage 0 limits (FIXME(limitation)): every restart of the primary, a roll included, is a failover (write gap about 1.5-6.6 s); with one node already down that failover leaves no replica, so writes answer `NOREPLICAS` until the restarted copy has synced; a full stop holds every copy until `udsf.redis.coldStart.force` names the newest copy (runbook; remove it afterwards); no planned moves (LLD-REDIS-HA §8.5). `udsf.redis.auth` is refused with this layout.
- **Needs:** Kubernetes ≥ 1.32 (native sidecars stable from 1.33) and a default StorageClass. `durability: b` needs `udsf.redis.sentinel.writeFenceAcknowledged: true` (the UDSF build runs WAIT, RH-7).
- **UDSF ×2 and the Redis ports:** with `udsf.replicas` above 1 the UDSF pods get a required anti-affinity term on `kubernetes.io/hostname` (one per node, added to `udsf.affinity` or `global.affinity`). `udsf.redis.networkPolicy.enabled` (off by default, needs `networkPolicies.enabled`) renders NetworkPolicy `udsf-redis`: ports 6379, 26379 and 6390 of the in-chart Redis only from the UDSF pods, the `udsf-redis` pods, the chart's Redis Jobs and `udsf.redis.networkPolicy.extraFrom`; `cp-isolation` then leaves the `udsf-redis` pods out. Recommended with `udsf.redis.layout: statefulset`.
- **`udsf.casOnJob`:** an optional post-install/post-upgrade Job that runs `udsf mode cas-on --replicas <n>`. It first checks every copy for `udsf-meta:migration-lock`, and it never passes `--force`.
- **NRF activeActive and cas-on (`udsf.casOnConfirmed`):** the NRF with `nrf.activeActive.storeCas` `enforced` (the default) stops after about 11 s while the UDSF is cas-off. Helm, and a Flux HelmRelease, run the cas-on Job only after the new pods are Ready, so it cannot switch the mode in the release that turns NRF activeActive on: that release would fail and roll back. Turn it on in two releases: first `udsf.casAllowed: true` with `udsf.casOnJob.enabled: true` (or `udsf mode cas-on` by hand; cas-on is refused unless every UDSF replica runs with `UDSF_CAS_ALLOWED`) with the NRF unchanged; then NRF activeActive with `udsf.casOnConfirmed: true`. Without the ack the render fails with these steps.

### 3.11 Fast-recovery readiness and warm standby (`readyMarker`, `warmStandby`)
- **Start-up budget (`startupProbe`):** each core NF's startup probe asks every second (`periodSeconds: 1`), so its `failureThreshold` is the budget in seconds, and the kubelet restarts an NF that is not up within it. `startupProbe.failureThreshold` (default 60) applies to every NF; the SMF has its own default of 120 (writer-lease wait, UDSF restore and NRF registration) and the UPF 180, used when larger. `startupProbe.nf.<nf>` (keys `amf`, `ausf`, `eir`, `nef`, `nrf`, `nssf`, `pcf`, `smf`, `udm`, `udr`, `udsf`, `upf`; any other key is refused) sets one NF's budget and wins over both. Whole seconds 1..3600. A Deployment reports a failed rollout after its `progressDeadlineSeconds` (600 s by default and for the UPF, 1200 s for the SMF), so a budget above that lets a slow start be reported as failed before the kubelet gives up on it.
- **`amf.readyMarker.enabled` / `smf.readyMarker.enabled`** (default `false`): the NF writes `NF_READY_FILE` only while it has completed UDSF restore and holds its writer lease. The `healthz` sidecar's `/ready` endpoint gates pod readiness on both listener checks and this marker (while startup and liveness stay on `/health`, or `/alive` when warm standby or `amf.n2Address` is enabled).
- **`amf.warmStandby.enabled` / `smf.warmStandby.enabled`** (default `false`): runs 2 replicas on distinct nodes (required pod anti-affinity, `RollingUpdate` `maxSurge: 0` / `maxUnavailable: 1`, `minReadySeconds: 40`). One replica holds the UDSF single-writer lease and must label its own pod `firecell.io/lease=holder` (plus `pod-deletion-cost: 1000`); the Services select `firecell.io/lease=holder`, while the standby touches `NF_STANDBY_FILE` and `NF_STANDBY_ANSWERED_FILE` so `/alive` keeps it Ready. Enforced by a `ValidatingAdmissionPolicy` (`v1`, requires Kubernetes ≥ 1.30). Requires `udsf.enabled`, `readyMarker.enabled`, `coreConfig.httpRequestTimeoutMs < 30000`, and for the SMF `smf.hostNetwork: false` (mutually exclusive with `amf.activeActive.enabled` / `smf.activeActive.enabled`).
  - **Routing.** Services `oai-amf` and `oai-amf-n2` (AMF) and `oai-smf` and `oai-smf-pfcp` (SMF) select `app: oai-<nf>` plus `firecell.io/lease: holder`, so each has one endpoint: the pod that holds the lease and carries the label. With warm standby `oai-amf-n2` sets `publishNotReadyAddresses: false` unless `amf.headlessN2.publishNotReadyAddresses` is set. Both pods are Ready (the waiting pod's `/ready` answers like `/alive`), so Ready does not show which pod serves; the label does: `kubectl -n <namespace> get pods -l app=oai-amf -L firecell.io/lease`. A pod with a stale label but no ready marker is not Ready and gets no traffic.
  - **Who sets the label.** The NF patches its own pod as ServiceAccount `oai-<nf>-lease` (rendered with warm standby, with a Role for pods `get`/`list`/`patch`, its RoleBinding, and a ValidatingAdmissionPolicy that allows only the label `firecell.io/lease` with value `holder` and the annotation `controller.kubernetes.io/pod-deletion-cost` with value `"1000"`, only on pods of that NF). The chart passes `POD_NAME`, `POD_NAMESPACE`, `NF_LEASE_LABEL` and `NF_LEASE_SELECTOR`. The AMF image of `integration/v6.x-rc-03` does this: it labels itself after its ready marker, strips the label from other AMF pods, re-checks every 5 s, and on SIGTERM or lease loss clears the marker, removes its label (at most 1.5 s), then releases the lease. When the label has not settled for 5 s it raises the alarm `amf-lease-holder-label-failed` (major) and retries every 2 s. Service `oai-amf` then has no endpoint, so read the AMF log (`holder label not settled`, `cannot set the holder label`) as well as the alarm. A pod whose own label keeps failing keeps the lease, so the standby cannot take over: fix RBAC, the admission policy or the API server, or delete that pod, which hands the lease over.
  - **SMF image floor.** SMF warm standby needs an SMF image that sets the holder label: `integration/v6.x-rc-03` from 16cb57b2 on (accelleran/cn5g-smf#279, merged 10 Dec 2026), with the alarm `smf-lease-holder-label-failed` (major). The SMF labels only with the UDSF on and seats off; otherwise it only removes a stale label of its own pod. An older SMF image (up to b8b8cb2a) takes the lease and publishes its ready marker but never labels its pod, so Service `oai-smf` has no endpoint once the old SMF pod is gone and no new PDU session can be set up (lab rollout of 9 Dec 2026). Keep `smf.warmStandby.enabled` false with such an image. SMF warm standby with the new image has not been run in the lab yet (as of 10 Dec 2026).
  - **SMF Location apiRoot.** With the UDSF on (`udsf.enabled` or `coreConfig.smf.enableUdsf` yes) and no SMF seats, the chart writes `smf.location_api_root: <scheme>://oai-smf:8080` (https with `global.sbi.tls.enabled`) when `coreConfig.smf.locationApiRoot` is empty, for one SMF pod and for warm standby (accelleran/helm-charts#2041, merged 10 Dec 2026); an explicit value wins, and seats keep their set URI. Before, the SMF put its pod IP in the Location of each SM context and the AMF kept it in its UDSF record; after an SMF pod replace, the next AMF restart sent the UP activation of UEs with two or more PDU sessions to the dead pod IP (a 23 s data stall in the lab on 9 Dec 2026). The AMF now also reselects the SMF on that path and waits about 2.1 s for the answers (accelleran/cn5g-amf#319, merged 10 Dec 2026). SM contexts created before the upgrade keep their stored address until the UE sets them up again or the AMF reselects once. The SMF certificate must carry `oai-smf`: the `helm` and `certManager` sources do; with `global.sbi.tls.source` `secrets` check it (`gen-sbi-certs.sh -p oai-` gives it), or set `coreConfig.smf.locationApiRoot` to a name the certificate carries. The upgrade changes the shared config, so it rolls the SMF pod.
  - **Entering warm standby (`amf.warmStandby.switchMode` / `smf.warmStandby.switchMode`, WS-F3, default `immediate`).** How the Services move to the holder label when warm standby is switched on. `immediate`: at that apply; entering from one instance, the old pod holds the writer lease without the label until the rollout stops it, so the Service has no endpoint meanwhile (fc-ha, 10 Dec: AMF ~2 min, SMF ~1.5 min). `holderFirst`: a pre-upgrade hook Job (`templates/hooks/warm-standby-switch.yaml`) labels the NF's single Ready, not terminating pod `firecell.io/lease=holder` when no pod carries the label; that pod serves until it stops and a standby takes the lease and moves the label (about 1-2 s). The Job does nothing when a holder label exists, the NF has more than one pod, or the pod already runs with the NF's lease ServiceAccount `oai-<nf>-lease` (a warm standby pod: it labels itself when it holds the lease, so a lone standby is never labelled holder); it logs every API error and exits 0; its image is `hooks.postFlight.apiImage`, else the MySQL image (curl), and it must be pullable on the nodes, because a hook pod that cannot run fails the upgrade. Like the other lifecycle hooks it renders only with `hooks.enabled`; with `hooks.enabled: false`, `holderFirst` acts as `immediate`.
  - **Standby files and the `healthz` sidecar (WS-F4).** A sidecar that reads standby files (AMF, SMF and NSSF warm standby, AMF `n2Address`) has a 50m CPU limit (10m for the others) and reads a file's mtime before the clock, counting up to 5 s in the future as fresh; older than 30 s or more than 5 s in the future is stale. With the earlier 10m limit and clock-first order the sidecar on fc-ha was throttled in about 88 % of its CPU periods, one 1 s pass took 3-4 s, the computed age came out -1 or -2 s, and standby pods flapped 2/2 to 1/2 on `Readiness probe failed: 404` (11 Dec 2026). Changing to this chart rolls those pods once.
  - **Leaving warm standby (on to off, and rollbacks).** This chart renders both `serviceAccountName` and the deprecated `serviceAccount` on `oai-amf` and `oai-smf` (and the seat StatefulSets) in every mode: `default` without warm standby and with seats, `oai-<nf>-lease` with warm standby (accelleran/helm-charts#2038, merged 10 Dec 2026). Charts before it (up to 3cb9e251, and c941c157) rendered `serviceAccountName` only with warm standby; the API server fills the name back from the deprecated field when a patch removes only the name, so a revision with warm standby off, or a rollback to one (including a Flux remediation after a failed upgrade), left the Deployment on the deleted ServiceAccount `oai-<nf>-lease`: the ReplicaSets fail with `error looking up service account <namespace>/oai-<nf>-lease: serviceaccount "oai-<nf>-lease" not found` and no AMF or SMF pod is created (70.5 min AMF and SMF outage on a lab site on 9 Dec 2026). A rollback to a revision rendered by such an older chart re-applies that chart's stored manifest, so it can still get stuck. Switch on in two revisions: first this chart with warm standby off and the values otherwise unchanged, wait for Ready; then warm standby on, so that an automatic rollback of the second step lands on a release of this chart. The on/off upgrade and rollback with this chart have not been run in the lab yet (as of 10 Dec 2026); its unit tests cover the rendered fields only.
  - **One-time recovery of a stuck site.** Check which fields are left, remove the ones that name `oai-<nf>-lease` (a JSON patch `remove` fails on an absent path, so the loop below is for the case seen on the lab, both fields on both Deployments), then re-apply the intended revision (from the NMS, `helm upgrade`, or `flux reconcile helmrelease -n <namespace> <release>`) until the release is Ready. The pods start at once under the namespace `default` ServiceAccount, as without warm standby.
    ```sh
    kubectl -n <namespace> get deploy oai-amf oai-smf -o jsonpath='{range .items[*]}{.metadata.name} {.spec.template.spec.serviceAccountName} {.spec.template.spec.serviceAccount}{"\n"}{end}'
    for d in oai-amf oai-smf; do
      kubectl -n <namespace> patch deploy "$d" --type=json -p '[{"op":"remove","path":"/spec/template/spec/serviceAccountName"},{"op":"remove","path":"/spec/template/spec/serviceAccount"}]'
    done
    ```
  - **Active-active needs no label.** With seats (`amf.activeActive.enabled`, `smf.activeActive.enabled`) every Ready seat serves; Service `oai-amf` and Service `oai-smf` select `app` only, and the N2 front routes NGAP to the owning seat and learns seat liveness from the UDSF seat leases. Seats and warm standby are refused together.
  - **Outside Kubernetes (Docker).** The NF sets the label only with the four variables above and a reachable Kubernetes API (`KUBERNETES_SERVICE_HOST`), so outside Kubernetes nothing steers traffic to the lease holder: run one instance of each NF.

### 3.12 SBI NF high availability (`<nf>.ha.mode`)
- **One key per NF** (AD-550): `<nf>.ha.mode` is `none` (default; also `off` or unset), `activeActive` or `warmStandby`, for the modes the chart supports per NF: UDM, AUSF, EIR `none | activeActive`; NSSF `none | warmStandby | activeActive`; NRF `none | activeActive`; UDR, PCF, NEF `none`. Any other mode fails the render, as does `amf.ha.mode` or `smf.ha.mode` (the AMF and SMF keep `warmStandby` and `activeActive` seats, §3.11). The keys are commented examples in `values.yaml`, so the default render and `valuesDigest` are unchanged. Helpers: `templates/_nf-ha.tpl`.
- **activeActive.** `<nf>.ha.replicas` Ready replicas (default 2, 2-8) behind the NF's Service. UDM, AUSF, EIR, NSSF: no lease and no UDSF; each replica is its own NF instance at the NRF (the NMS shows one instance per replica) and the consumers keep calling the Service name; a pod loss costs only that pod's requests in flight. NRF: one NRF instance on the shared UDSF store, the same as `nrf.activeActive.enabled` (NRF-7, with the expiry owner NRF-5); `nrf.ha.replicas`, when set, replaces `nrf.activeActive.replicas` (1-8).
- **Spread.** `<nf>.ha.spread: required` (default; the NRF: `preferred`) adds a required pod anti-affinity on `kubernetes.io/hostname`: never two copies on one node, so on a two-server core one copy per server, and RollingUpdate `maxSurge: 0` / `maxUnavailable: 1` (the new pod takes the node the old one leaves). More replicas than nodes stay Pending. While a server is down its copy stays Pending, and the NF runs on the other copy until the server returns. `preferred`: the same term as preferred (copies may share a node). With `ha.placement.mode: spread` (§4.2) the core nodeAffinity applies on top.
- **Disruption budget and node loss.** PodDisruptionBudget `oai-<nf>` with `maxUnavailable: 1` (`templates/ha/nf-ha-pdb.yaml`; the NRF keeps `templates/nrf/pdb.yaml`, the NSSF warm standby `minAvailable: 1`). Node-loss class (`ha.nodeLoss`): `stateless` for activeActive, `fenced` for warmStandby and for the NRF with 2 or more replicas.
- **Refused.** activeActive with more than one replica and `<nf>.fcaps.intentMode: pvc` (one ReadWriteOnce claim); AUSF activeActive with `global.sbi.tls.enabled` (with TLS the 5g-aka confirmation link names the Service, so the confirmation can reach the replica that has no authentication context; without TLS it names the creating pod).
- **Aliases.** `nssf.warmStandby.enabled` is `nssf.ha.mode: warmStandby` and `nrf.activeActive.enabled` is `nrf.ha.mode: activeActive`; the other keys of those blocks keep their meaning. Setting both with different modes fails the render.
- **Limits.** After a node loss the lost pods stay in the Service endpoints until Kubernetes marks the node NotReady (about 40-50 s with the k3s defaults): meanwhile part of the new connections fail, and a request on a reused keep-alive connection to a lost pod can wait up to `coreConfig.httpRequestTimeoutMs`. A registration also needs the UDR, which keeps one copy with this chart. Example values: `examples/values-sbi-ha.yaml`.
### 3.13 Subscriber database strategy (`database.mode`)
`database.mode` is `single` (default, the StatefulSet `mysql`; empty = from `mysql.enabled`), `pxc` (a three-member Percona XtraDB Cluster through the Percona Operator, a platform prerequisite) or `external` (the site's database; it provides `mysql-secrets` and the schema). Every database client reaches the database as the Service `mysql:3306` in every mode, so a mode switch changes no NF configuration. In `pxc` the chart renders the `PerconaXtraDBCluster` (`database.pxc`: one member per node in `nodes`, the members' data claims pinned to their node, HAProxy on `haproxy.nodes` with a 1 s health check, Galera timers, kept on uninstall), the operator's users Secret with the root password of `mysql-secrets`, the endpoint Service on the HAProxy pods (`internalTrafficPolicy: Local`), and the post-install/post-upgrade schema Job `<release>-db-schema-r<revision>` (the hook `<release>-db-schema` only on the copy revision); the clients' wait-for-mysql waits for an SQL answer and then for the Job's completion row. `database.holdClients` keeps every database client at 0 replicas and `database.migration.fromSingle` copies the single database into the cluster on the switch revision (`<release>-db-migrate`). The switch procedure, the failure behaviour and the lab procedures are in `docs/database-pxc.md`; `examples/values-fc-ha-pxc.yaml` is the fc-ha end state.

### 3.14 NWDAF (`nwdaf.enabled`)
Off by default. With it on, the chart adds the Deployment and Service `firecell-nwdaf`, its certificate `sbi-tls-nwdaf` and its NF instance ID, and lets it work with the rest:

- **It restarts the AMF, SMF and UPF once.** They get `FCAPS_MNS_TLS_CLIENTS=firecell-nms=admin,firecell-nwdaf=pm-reader`: the NWDAF may read their counters on port 9091 and nothing else. They need images that know the `pm-reader` role; an older one ignores the list and answers the NWDAF with 403.
- **Network policies.** `amf-mns` and `smf-mns` admit the NWDAF on port 9091. The NWDAF has its own policy `nwdaf-mns`: its port 9091 is open to the NMS backends only.
- **The platform monitor** (deployed outside this chart) needs the same variable from whoever deploys it. The NWDAF asks it for CPU and memory use at `firecell-platform-monitor` in `nms.namespace` (`nwdaf.config.platformMonitor`). Without a monitor set this to `""`: the load is then the work of a function only.
- **Radio cells.** The NMS can report the use of each radio cell every minute, which the NWDAF needs to say how congested the cells are. Three steps: turn on the radio feed in the NMS, set `nwdaf.config.nmsAddress` to the name of its Service (`nms-api.<namespace of the NMS>.svc.cluster.local`, port `nwdaf.config.nmsPort`), and turn on the analytics in the NMS. Needs `global.sbi.tls.enabled`, and images of both that know it. The NMS chart opens this port to the core namespace; its reports come to port 8443 of the NWDAF, which needs `networkPolicies.allowNmsNamespace` (the default).
- **Port 8443, HTTPS with mutual TLS.** The functions, the platform monitor and the NMS post their measurement reports there, to the address of the pod. The NWDAF takes a report only with the certificate of the function it subscribed to. (It follows `global.sbi.tls.enabled`, like the other ports.) With `networkPolicies.enabled` it is open to the core namespace, to a host-network UPF on another node (Cilium), and to the monitor and the NMS only with `networkPolicies.allowNmsNamespace` (the default).
- **Its other settings** (which analytics, capacities, tracking areas) are parameters in the NMS, not values of this chart.
- **The NF instance ID** is made once and kept in ConfigMap `firecell-nwdaf-instance`, also after an uninstall. A GitOps tool that renders with `helm template` cannot look it up and would make a new one at every sync: set `nwdaf.instanceId` there.
- **One instance.** It keeps its samples in memory; after a restart it collects them again.
- **History.** `nwdaf.history.persistence.enabled` gives the NWDAF a volume (PVC `firecell-nwdaf-history`) for its five-minute history. Two switches: the volume here, the history itself in the NMS (`historyEnabled`, off by default). Switched on in the NMS without the volume, the NWDAF keeps no history and raises the alarm `nwdaf-history`. `helm uninstall`, or switching the volume off, deletes the claim, and with most StorageClasses the history with it. Known limits: the chart runs one NWDAF pod, and only one may write the history. It cannot prevent a second one after a manual `kubectl scale`, or while a node that lost contact with the cluster still runs the old pod.
- **HTTP/2 only:** it needs `global.sbi.tls.enabled` or `coreConfig.httpVersion: 2`.
- **Certificates.** `global.sbi.tls.source` `helm` and `certManager` make its certificate. With `secrets`, make Secret `<secretPrefix>-nwdaf` from the same CA, with the common name `firecell-nwdaf` (the functions know it by that name) and the DNS names of its Service.

## 4. Configuration Parameters
The following table lists the configurable parameters of the Firecell Core chart and their default values.

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| amf.activeActive.allowDirectSwitch | bool | `false` | AD-152 L1, AD-202: allow turning `enabled` on or off in one release (preview). By default the render fails while the other kind (Deployment oai-amf, or the seat StatefulSet) still exists: in one apply the old AMF pod runs its grace period next to the starting seats, all matching the AMF Services. The make-before-break migration (R-1) is not built yet; until then use a maintenance window (`amf.enabled: false` first, which stops the AMF service and does not meet R-1) or this switch. `helm rollback` skips the check. |
| amf.activeActive.clusterDomain | string | `"cluster.local"` | AD-130: the cluster DNS domain of the default seat addresses. |
| amf.activeActive.enabled | bool | `false` | AD-152: run the AMF as StatefulSet `statefulSetName`, one pod per seat (replicas = number of seats, podManagementPolicy Parallel), with headless Service `headlessServiceName`, instead of Deployment `oai-amf`; Service `oai-amf` stays over all seats. Needs `seats`. Refused with `amf.warmStandby.enabled`, `amf.n2Address.enabled`, `amf.fcaps.intentMode` pvc, and with the UDSF on unless `preview`. Every seat gets AMF_ACTIVE_ACTIVE, AMF_AA_SEAT_POINTERS (ConfigMap oai-amf-aa-seats), STATEFULSET_NAME and AMF_INSTANCE_NAME (the pod name). The shared AMF config keeps one served GUAMI with `coreConfig.amf.amfPointer` (= seat 0). |
| amf.activeActive.headlessServiceName | string | `"oai-amf-aa"` | AD-130: the headless Service of the per-seat AMF StatefulSet, used for the default seat addresses. AD-152: rendered with `enabled` (clusterIP None, publishNotReadyAddresses false, SCTP 38412 and the SBI ports); must differ from `oai-amf` and from `amf.headlessN2.serviceName`. publishNotReadyAddresses true (AD-199-upd): the N2 front re-resolves a seat at every reconnect, and a draining, not-Ready seat must stay reachable until its drain ends. It cannot be changed later for the same `statefulSetName` (a StatefulSet's serviceName is immutable, so `helm upgrade` fails). |
| amf.activeActive.adoptionGraceMs | int | `nil` | AMF_UDSF_ADOPTION_GRACE_MS on every seat: the UDSF's UDSF_ADOPTION_GRACE_MS (2000-60000), which the AMF cannot read from the UDSF and uses for its park hold cap (TTL + G + 1 s). Empty: this chart's UDSF value on a Sentinel or statefulset Redis layout (udsf.redis.sentinel.adoptionGraceMs), else not rendered (the AMF default 2000, the cn5g-udsf default). Required when the seats use the UDSF (udsf.enabled or coreConfig.amf.enableUdsf yes) and udsf.host names another UDSF (not this chart's UDSF Service): that UDSF's UDSF_ADOPTION_GRACE_MS; the render fails without it. |
| amf.activeActive.leaseTtlSeconds | int | `nil` | AMF_UDSF_LEASE_TTL_SECONDS on every seat: the seat lease TTL, a whole number 3-15 s (renewed every TTL/3). A lost seat becomes adoptable TTL + the UDSF's adoption grace after its last renew, so a shorter TTL shortens the time its UEs wait; it also leaves less room for a slow UDSF or a Redis failover before a healthy seat loses its lease. Empty: not rendered, the AMF default 15. |
| amf.activeActive.preview | bool | `false` | AD-152: render the per-seat AMF with the UDSF on (udsf.enabled or coreConfig.amf.enableUdsf yes). The AMF has the seat leases (amf.<site>.seat-<n>) and lazy and bulk adoption; the seats (with the new GUTI after an adoption behind `reguti`) are not lab-tested, so seat mode is not for production. Without preview the render fails. |
| amf.activeActive.reguti | string | `""` | AMF_AA_REGUTI on every seat (A-G4, amf_reguti_strategy.hpp): none (today: an adopted UE keeps the lost seat's GUTI), cuc (a CONFIGURATION UPDATE COMMAND with a new GUTI after adoption and a new GUTI in every mobility and periodic Accept) or nextRegistration (no CUC; the new GUTI at the next registration). Empty: not rendered, the AMF default none. |
| amf.activeActive.seat0InstanceId | string | `""` | AD-152: AMF_AA_SEAT0_INSTANCE_ID for every seat, written only when set. FIXME(L3-A1): read by the AMF identity PR (not yet). |
| amf.activeActive.seat0InstanceName | string | `""` | AD-152: AMF_AA_SEAT0_INSTANCE_NAME for every seat, written only when set. FIXME(L3-A1): read by the AMF identity PR (not yet). |
| amf.activeActive.seats | list | `[]` | AD-130 seats, in seat order (index = position, 0-31). Each entry: `pointer`, the seat's AMF Pointer, exactly 2 hex digits 00-3F as a quoted string, unique; seat 0 must be `coreConfig.amf.amfPointer`. Optional `address`: the seat's N2 address(es) for the front, host[:port] or [IPv6]:port, or a list on one port, unique across seats (default `<statefulSetName>-<index>.<headlessServiceName>.<namespace>.svc.<clusterDomain>:38412`). At most 32 seats until the AMF raises kMaxUsableSeat 31 (accelleran/cn5g-amf#273; codec fix accelleran/cn5g-common-src#141). With `--set`, use `--set-string` for pointers like 10. |
| amf.activeActive.site | string | `""` | AD-337b: the site of the AMF and SMF seat leases (amf.<site>.seat-<n>, smf.<site>.seat-<n>), NF_SITE on the seats, 1-32 characters a-z, 0-9 and -. Empty: site0, the NFs' default. With the N2 front on, n2front.site must equal it. Changing it renames the seat leases, and nothing adopts the old lease's records yet: a renamed AMF seat restores none of them; a renamed SMF seat keeps its sessions in memory but cannot write their records until the old lease's expiry plus the adoption grace, after which only a write carrying the record's generation (If-Match) takes a record over (any other write gets 428), and an SMF that restores only its own records skips them. Drain the AMF and SMF seats first. Upgrade: a release with the front on and n2front.site other than site0 but no amf.activeActive.site now fails to render (that config never worked: the front looked for seat leases the AMF never took, n2f-seat-leases-missing); drain the seats, then set both keys to the same value. |
| amf.activeActive.statefulSetName | string | `"oai-amf-aa"` | AD-130: the per-seat AMF StatefulSet name, used for the default seat addresses (the AMF reads its seat from the hostname <statefulSetName>-<n>). AD-152: also the StatefulSet's name and its STATEFULSET_NAME env; a DNS label of at most 52 characters. |
| amf.command[0] | string | `"/openair-amf/bin/oai_amf"` |  |
| amf.command[1] | string | `"-c"` |  |
| amf.command[2] | string | `"/openair-amf/etc/config.yaml"` |  |
| amf.command[3] | string | `"-o"` |  |
| amf.configMountPath | string | `"/openair-amf/etc/config.yaml"` |  |
| amf.enabled | bool | `true` |  |
| amf.fcaps.datastore.file | string | `"cm.json"` |  |
| amf.fcaps.datastore.mountPath | string | `"/openair-amf/state"` |  |
| amf.fcaps.datastore.size | string | `"128Mi"` |  |
| amf.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| amf.fcaps.enabled | bool | `true` |  |
| amf.fcaps.intentConfigMap.name | string | `"oai-amf-cm-intent"` |  |
| amf.fcaps.intentConfigMap.optional | bool | `true` |  |
| amf.fcaps.intentMode | string | `"configmap"` |  |
| amf.fcaps.mnsPort | int | `9091` |  |
| amf.fcaps.seedConfigPath | string | `"/openair-amf/etc/config.yaml"` |  |
| amf.headlessN2.enabled | bool | unset (on unless `n2front.enabled` or `amf.n2Address.enabled`) |  |
| amf.headlessN2.serviceName | string | `"oai-amf-n2"` |  |
| amf.image | string | `"cn5g-amf"` |  |
| amf.imageOverride | string | `""` |  |
| amf.imageTag | string | `""` |  |
| amf.n2Address.cidr | string | `""` | N2D-1: the N2 address with its prefix length, a.b.c.d/nn (e.g. 192.0.2.158/24). Required when enabled. The AMF gets it as N2_ADDR_CIDR. |
| amf.n2Address.enabled | bool | `false` | N2D-1: put the N2 address on the AMF pod (macvlan net1), added and removed by the AMF under the UDSF writer lease. Needs AMF images with the lease-gated N2 address (FIXME: link the cn5g-amf PR); an older AMF image does not start (its config validation reads the address of net1 before it holds the lease, and net1 has none). Off: the chart renders as without this block. |
| amf.n2Address.garpCount | int | `3` | N2D-1: gratuitous ARPs the AMF sends after it adds the address (N2_GARP_COUNT, at 0/50/200 ms). 1 or more. |
| amf.n2Address.gateway | string | `""` | N2D-1: optional next hop for N2 traffic off the address's subnet (N2_GATEWAY; the AMF adds a policy route). Empty: no route, the gNBs are on the subnet. |
| amf.n2Address.guard.image | string | `""` | N2D-1 guard sidecar image (busybox sh and ip). Empty: global.busyboxImage. |
| amf.n2Address.guard.intervalMs | int | `250` | N2D-1 guard sidecar n2-addr-guard: how often it compares the lease deadline the AMF writes with the clock, in ms (50 to 1000). |
| amf.n2Address.guard.resources | object | `{"limits":{"cpu":"50m","memory":"16Mi"},"requests":{"cpu":"5m","memory":"4Mi"}}` | N2D-1 guard sidecar resources. Each interval it forks sleep, and ip and grep whenever the deadline has passed (always on a standby pod, which holds no lease), so a few processes per interval; the CPU limit leaves room for that, so CFS throttling does not delay a removal. |
| amf.n2Address.masterInterface | string | `""` | N2D-1: parent NIC of the macvlan net1, on the N2 L2 segment. It must have this name on every node that can run the AMF. Required when enabled. |
| amf.n2Address.mode | string | `"bridge"` | N2D-1: macvlan mode of net1 (bridge, private, vepa or passthru). In bridge mode a node cannot reach its own macvlan children, so a gNB on the AMF's node cannot reach the address. |
| amf.n2Address.nadName | string | `"oai-amf-n2"` | N2D-1: name of the NetworkAttachmentDefinition for net1. |
| amf.n2Address.probeCount | int | `3` | N2D-1: ARP probes (RFC 5227 style, 100 ms apart) the AMF sends before it adds the address; any reply means another pod still holds it, and the AMF does not add it (N2_PROBE_COUNT). 1 or more. |
| amf.ports[0].containerPort | int | `80` |  |
| amf.ports[0].name | string | `"sbi"` |  |
| amf.ports[0].protocol | string | `"TCP"` |  |
| amf.ports[1].containerPort | int | `8080` |  |
| amf.ports[1].name | string | `"http"` |  |
| amf.ports[1].protocol | string | `"TCP"` |  |
| amf.ports[2].containerPort | int | `38412` |  |
| amf.ports[2].name | string | `"ngap"` |  |
| amf.ports[2].protocol | string | `"SCTP"` |  |
| amf.priorityClassName | string | `"firecell-prio-crit"` |  |
| amf.readyMarker.enabled | bool | `false` |  |
| amf.resources.limits.cpu | string | `"4000m"` |  |
| amf.resources.limits.memory | string | `"4Gi"` |  |
| amf.resources.requests.cpu | string | `"1000m"` |  |
| amf.resources.requests.memory | string | `"1Gi"` |  |
| amf.serviceType | string | `""` |  |
| amf.terminationGracePeriodSeconds | string | `""` | terminationGracePeriodSeconds of the AMF pods (Deployment or A-A seats). The AMF's SIGTERM stop up to its UDSF lease release takes up to: the holder label removal 1.5 s (amf.warmStandby only) + HTTP/2 stop 4.5 s + UDSF flush 5 s + NRF deregistration 1 s + one lease call (A-A off: coreConfig.httpRequestTimeoutMs; A-A on: at most 2.5 s), the flush and the lease call only with the UDSF. Empty (the default): derived, the Kubernetes default 30 or that sum rounded up to whole seconds, whichever is larger. A number: used as it is, and the render refuses one below the sum, since the kubelet would kill the AMF before the release and the lease would free only at its expiry. |
| amf.warmStandby.enabled | bool | `false` |  |
| amf.warmStandby.minReadySeconds | int | `40` |  |
| amf.warmStandby.readinessFailureThreshold | int | `2` |  |
| amf.warmStandby.switchMode | string | `"immediate"` | WS-F3 (HLD W-12): how the Services move to the holder label when warm standby is switched on. immediate: at this apply (entering from one instance, the old pod holds the lease without the label until the rollout stops it: no endpoint meanwhile, fc-ha 10 Dec AMF ~2 min). holderFirst: a pre-upgrade hook Job labels the single Ready pod firecell.io/lease=holder when no pod carries the label, so it serves until a standby takes the lease (templates/hooks/warm-standby-switch.yaml; image hooks.postFlight.apiImage, else the MySQL image). Needs hooks.enabled: with hooks.enabled false holderFirst acts as immediate. |
| amf.warmStandby.takeoverReadyGraceS | int | `0` | WS1-F1: seconds (0..30) a standby that was Ready and has just become the lease holder stays Ready, with its ready marker published, while the sidecar's check.sh still fails (fc-ha 12 Dec: the new holder dropped out of the endpoints for ~3 s right after takeover, so SBI calls to it failed). 0 (default): no grace, the sidecar renders as before. A holder without the marker is never kept Ready. |
| ausf.command[0] | string | `"/openair-ausf/bin/oai_ausf"` |  |
| ausf.command[1] | string | `"-c"` |  |
| ausf.command[2] | string | `"/openair-ausf/etc/config.yaml"` |  |
| ausf.command[3] | string | `"-o"` |  |
| ausf.configMountPath | string | `"/openair-ausf/etc/config.yaml"` |  |
| ausf.enabled | bool | `true` |  |
| ausf.fcaps.datastore.file | string | `"cm.json"` |  |
| ausf.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| ausf.fcaps.datastore.size | string | `"128Mi"` |  |
| ausf.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| ausf.fcaps.enabled | bool | `true` |  |
| ausf.fcaps.intentConfigMap.name | string | `"oai-ausf-cm-intent"` |  |
| ausf.fcaps.intentConfigMap.optional | bool | `true` |  |
| ausf.fcaps.intentMode | string | `"configmap"` |  |
| ausf.fcaps.mnsPort | int | `9091` |  |
| ausf.fcaps.seedConfigPath | string | `"/openair-ausf/etc/config.yaml"` |  |
| ausf.image | string | `"cn5g-ausf"` |  |
| ausf.imageOverride | string | `""` |  |
| ausf.imageTag | string | `""` |  |
| ausf.ports[0].containerPort | int | `80` |  |
| ausf.ports[0].name | string | `"sbi"` |  |
| ausf.ports[0].protocol | string | `"TCP"` |  |
| ausf.ports[1].containerPort | int | `8080` |  |
| ausf.ports[1].name | string | `"http"` |  |
| ausf.ports[1].protocol | string | `"TCP"` |  |
| ausf.priorityClassName | string | `"firecell-prio-normal"` |  |
| ausf.resources.limits.cpu | string | `"2000m"` |  |
| ausf.resources.limits.memory | string | `"2Gi"` |  |
| ausf.resources.requests.cpu | string | `"500m"` |  |
| ausf.resources.requests.memory | string | `"512Mi"` |  |
| coreConfig.amf.amPolicy.enabled | bool | `false` |  |
| coreConfig.amf.amfPointer | string | `"01"` |  |
| coreConfig.amf.amfRegionId | string | `"01"` |  |
| coreConfig.amf.amfSetId | string | `"001"` |  |
| coreConfig.amf.callTrace | object | `{}` |  |
| coreConfig.amf.edrx | object | `{}` |  |
| coreConfig.amf.eir.enabled | bool | `true` |  |
| coreConfig.amf.eir.enforcementMode | string | `"permissive"` |  |
| coreConfig.amf.emergencySupport | bool | `false` |  |
| coreConfig.amf.enableIms | string | `"yes"` |  |
| coreConfig.amf.enableNssf | string | `""` |  |
| coreConfig.amf.enableSimpleScenario | string | `"no"` |  |
| coreConfig.amf.enableSmfSelection | string | `"no"` |  |
| coreConfig.amf.enableUdsf | string | `"yes"` |  |
| coreConfig.amf.handover.sourceReleaseDelayMs | int | `1000` |  |
| coreConfig.amf.name | string | `"OAI-AMF"` |  |
| coreConfig.amf.nasTimers.t3512Min | int | `50` |  |
| coreConfig.amf.nid | string | `""` |  |
| coreConfig.amf.npn | object | `{}` |  |
| coreConfig.amf.paging.fanoutMultiGnb | bool | `true` |  |
| coreConfig.amf.redcap | object | `{}` |  |
| coreConfig.amf.relativeCapacity | int | `30` |  |
| coreConfig.amf.releaseAllPduSessions | string | `"no"` |  |
| coreConfig.amf.rrcInactiveAssistance | bool | `true` |  |
| coreConfig.amf.sbiCallbackUseHost | bool | `true` |  |
| coreConfig.amf.statisticsTimerInterval | int | `20` |  |
| coreConfig.amf.supportedEncryptionAlgorithms[0] | string | `"NEA2"` |  |
| coreConfig.amf.supportedEncryptionAlgorithms[1] | string | `"NEA1"` |  |
| coreConfig.amf.supportedEncryptionAlgorithms[2] | string | `"NEA0"` |  |
| coreConfig.amf.supportedIntegrityAlgorithms[0] | string | `"NIA2"` |  |
| coreConfig.amf.ueAmbrDefault.downlink | string | `"10 Gbps"` |  |
| coreConfig.amf.ueAmbrDefault.uplink | string | `"10 Gbps"` |  |
| coreConfig.database.connectionTimeout | int | `10` |  |
| coreConfig.database.generateRandom | bool | `true` |  |
| coreConfig.database.host | string | `"mysql"` |  |
| coreConfig.database.name | string | `"oai_db"` |  |
| coreConfig.database.password | string | `""` |  |
| coreConfig.database.type | string | `"mysql"` |  |
| coreConfig.database.user | string | `"root"` |  |
| coreConfig.dnns[0].dnn | string | `"oai"` |  |
| coreConfig.dnns[0].ipv4Subnet | string | `"12.1.1.0/25"` |  |
| coreConfig.dnns[0].pduSessionType | string | `"IPV4"` |  |
| coreConfig.dnns[1].dnn | string | `"ims"` |  |
| coreConfig.dnns[1].ipv4Subnet | string | `"14.1.1.0/25"` |  |
| coreConfig.dnns[1].pduSessionType | string | `"IPV4V6"` |  |
| coreConfig.dns.primaryIpv4 | string | `"8.8.8.8"` |  |
| coreConfig.dns.secondaryIpv4 | string | `"8.8.8.8"` |  |
| coreConfig.httpRequestTimeoutMs | int | `10000` |  |
| coreConfig.httpVersion | int | `1` |  |
| coreConfig.ims.pcscfIpv4 | string | `""` |  |
| coreConfig.ims.pcscfIpv6 | string | `""` |  |
| coreConfig.logLevel | string | `"info"` |  |
| coreConfig.mcc | string | `"001"` |  |
| coreConfig.mnc | string | `"01"` |  |
| coreConfig.nrf.heartbeat | int | `50` |  |
| coreConfig.nrf.suspendedNfInterval | int | `120` |  |
| coreConfig.nssai[0].sd | string | `"000001"` |  |
| coreConfig.nssai[0].sst | int | `1` |  |
| coreConfig.pcf.amPolicy | object | `{}` |  |
| coreConfig.pcf.enablePolicyProvisioningApi | string | `"yes"` |  |
| coreConfig.pcf.policyAuthorization.afEvents | bool | `true` |  |
| coreConfig.pcf.policyAuthorization.pcscfRestoration | bool | `true` |  |
| coreConfig.pcf.trace | object | `{}` |  |
| coreConfig.registerNf | string | `"yes"` |  |
| coreConfig.smf.enableDlPdrInPfcpSessionEstablishment | string | `"yes"` |  |
| coreConfig.smf.enableQer | string | `"yes"` |  |
| coreConfig.smf.enableUdsf | string | `"yes"` |  |
| coreConfig.smf.enableUpfWoNfDiscovery | string | `"yes"` |  |
| coreConfig.smf.enableUsageReporting | string | `"no"` |  |
| coreConfig.smf.handover.dataForwarding | string | `"direct_and_indirect"` |  |
| coreConfig.smf.handover.endMarker | bool | `true` |  |
| coreConfig.smf.handover.indirectForwardingTimerMs | int | `2000` |  |
| coreConfig.smf.ipv6.dhcpv6.allocateTimeoutS | string | `""` |  |
| coreConfig.smf.ipv6.dhcpv6.linkAddress | string | `""` |  |
| coreConfig.smf.ipv6.dhcpv6.primaryServer | string | `""` |  |
| coreConfig.smf.ipv6.dhcpv6.secondaryServer | string | `""` |  |
| coreConfig.smf.ipv6.dhcpv6.sendRelease | string | `""` |  |
| coreConfig.smf.ipv6.n4u.address | string | `""` |  |
| coreConfig.smf.ipv6.n4u.port | string | `""` |  |
| coreConfig.smf.ipv6.ra.initialCount | string | `""` |  |
| coreConfig.smf.ipv6.ra.initialIntervalS | string | `""` |  |
| coreConfig.smf.ipv6.ra.maxRtrAdvIntervalS | string | `""` |  |
| coreConfig.smf.ipv6.ra.mtu | string | `""` |  |
| coreConfig.smf.ipv6.ra.rdnss | string | `""` |  |
| coreConfig.smf.ipv6.ra.routerLifetimeS | string | `""` |  |
| coreConfig.smf.ipv6.smfLinkLocal | string | `""` |  |
| coreConfig.smf.locationApiRoot | string | `""` |  |
| coreConfig.smf.mbs.enabled | bool | `false` |  |
| coreConfig.smf.mbs.sessions | list | `[]` |  |
| coreConfig.smf.n4Restore.activeFirst | bool | `true` |  |
| coreConfig.smf.n4Restore.maxInFlightPerUpf | int | `64` |  |
| coreConfig.smf.n4Restore.ratePerUpf | int | `500` |  |
| coreConfig.smf.sbiServerThreads | int | `2` |  |
| coreConfig.smf.sbiWorkerThreads | int | `8` |  |
| coreConfig.smf.ueMtu | int | `1452` |  |
| coreConfig.smf.useLocalPccRules | string | `"no"` |  |
| coreConfig.smf.useLocalSubscriptionInfo | string | `"no"` |  |
| coreConfig.tac | string | `"0x0001"` |  |
| coreConfig.udm.suciKeyFile | string | `"/openair-udm/etc/a.key"` |  |
| coreConfig.udm.suciProfileId | int | `1` |  |
| coreConfig.udm.suciScheme | int | `1` |  |
| database.external.host | string | `""` | Mode external: the site database's address. A DNS name renders the Service mysql as an ExternalName (port 3306 only); an IPv4 address renders a Service mysql without a selector and an EndpointSlice to host:port. Empty: no Service mysql (the clients use coreConfig.database.host, as with mysql.enabled false before). |
| database.external.port | int | `3306` | Mode external: the TCP port of the site database (another port than 3306 needs an IPv4 host). |
| database.holdClients | bool | `false` | true: every database client (UDR, PCF, EIR, fc-acs-agent, the Kamailio CSCFs and the Cx gateway) renders with 0 replicas. For the revisions of a database migration (single to pxc): no client writes while the data is copied. Scaling with kubectl alone would be undone by the next helm upgrade. |
| database.migration.compareSourceChecksum | bool | `true` | Also compare each table's CHECKSUM TABLE on the source with the members' (the members are always compared with each other, and row counts with the source). false if a checksum differs for a reason that is not the data (another row format). |
| database.migration.fromSingle | bool | `false` | Mode pxc: copy the single MySQL's data into the cluster on this revision (the Job <release>-db-migrate, post-install/post-upgrade, before the schema Job). Set it only on the revision that switches from single to pxc, together with holdClients true; it refuses a target that already has tables in the source schemas, and a source table without a PRIMARY KEY. A later run with the done row in firecell_meta.migration does nothing. |
| database.migration.sourceClaim | string | `"mysql-data-mysql-0"` | The single StatefulSet's data claim (kept by Kubernetes after the StatefulSet is gone). |
| database.migration.timeoutSeconds | int | `1800` |  |
| database.migration.waitSeconds | int | `900` | Seconds the Job waits for an SQL answer through mysql:3306. |
| database.mode | string | `""` | The subscriber database strategy: single (the one-copy StatefulSet mysql above), pxc (a three-member Percona XtraDB Cluster through the Percona Operator, database.pxc) or external (a database the site runs; it provides the Secret mysql-secrets and the schema). Every DB client reaches the database as the Service mysql:3306 in every mode, so a mode switch changes no NF config. Empty: mysql.enabled decides, as before (true = single, false = external). single with mysql.enabled false is refused. |
| database.pxc.clusterName | string | `"firecell-db"` | Name of the PerconaXtraDBCluster (mode pxc): a DNS label of at most 22 characters. The operator names its pods <clusterName>-pxc-0..2 and <clusterName>-haproxy-0..1. |
| database.pxc.configuration | string | `"[mysqld]\npxc_strict_mode=ENFORCING\nwsrep_provider_options=\"pc.weight=10;evs.suspect_timeout=PT3S;evs.inactive_timeout=PT10S;gcache.size=1G\"\ninnodb_buffer_pool_size=256M\nmax_connections=200\ntemptable_max_ram=64M\n"` | mysqld settings of the data members (my.cnf text, read after the operator's own). Galera timers: a lost member is suspected after 3 s (default 5 s) and evicted after 10 s (default 15 s); gcache 1G so a member that was away rejoins by IST; pc.weight=10 is the operator's own value, kept because this line replaces it. Buffer pool, connections and TempTable sized for oai_db (MBs) and about 200 clients. Empty: the operator's defaults (and its autotuning). |
| database.pxc.crVersion | string | `"1.20.0"` | crVersion of the PerconaXtraDBCluster: the Percona Operator release installed on the cluster (a platform prerequisite). The chart refuses mode pxc when the API pxc.percona.com/v1 is absent. |
| database.pxc.gracePeriod | int | `600` | Seconds a data member gets to stop (the operator's sample value). |
| database.pxc.haproxy.checkTimeoutSeconds | int | `1` | HA_CONNECTION_TIMEOUT: seconds one health check may take (operator default 10). A lost node answers nothing, so a member is marked down after about fall x max(inter, this timeout): 1 s keeps that near 2 s. |
| database.pxc.haproxy.gracePeriod | int | `30` |  |
| database.pxc.haproxy.image | string | `"percona/haproxy:2.8.18-1"` | HAProxy image of the operator release (operator 1.20.0: percona/haproxy:2.8.18-1). |
| database.pxc.haproxy.internalTrafficPolicy | string | `"Local"` | internalTrafficPolicy of the endpoint Service mysql in mode pxc (it selects the HAProxy pods). Local: a client uses the HAProxy on its own node only, so a lost node takes no client of the other node with it; a node with no HAProxy pod has no database. Cluster: any HAProxy pod. |
| database.pxc.haproxy.nodes | list | `[]` | kubernetes.io/hostname of each HAProxy pod's node (size entries, all different), as database.pxc.nodes. Empty: anti-affinity per hostname only. |
| database.pxc.haproxy.podDisruptionBudget.maxUnavailable | int | `1` |  |
| database.pxc.haproxy.priorityClassName | string | `"firecell-prio-crit"` |  |
| database.pxc.haproxy.readinessProbes | object | `{"failureThreshold":2,"initialDelaySeconds":1,"periodSeconds":1,"successThreshold":1,"timeoutSeconds":1}` | Readiness probe of the HAProxy pods: back in the Service about 1-2 s after a restart. The operator turns initialDelaySeconds 0 into 15 (CheckNSetDefaults, operator pkg/apis/pxc/v1/pxc_types.go), so the smallest delay is 1. timeoutSeconds is also the readiness script's own timeout (READINESS_CHECK_TIMEOUT). |
| database.pxc.haproxy.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"300m","memory":"256Mi"}}` | Resources of the haproxy container (the operator's sidecar gets the operator's defaults). Start values, not measured. |
| database.pxc.haproxy.serverOptions | string | `"resolvers kubernetes check inter 1000 rise 3 fall 2 weight 1 on-marked-down shutdown-sessions"` | Health check of each data member by every HAProxy: HA_SERVER_OPTIONS of the operator's server lines (operator default: check inter 10000 rise 1 fall 2). Every 1 s, 2 failures mark a member down (its sessions are closed), 3 passes mark it up again. |
| database.pxc.haproxy.size | int | `2` | Number of HAProxy pods: one on each node that runs database clients (with Local, a client node without one has no database). At least 2. |
| database.pxc.haproxy.tolerations | list | `[{"effect":"NoExecute","key":"node.kubernetes.io/out-of-service","operator":"Exists"},{"effect":"NoExecute","key":"node.kubernetes.io/not-ready","operator":"Exists"},{"effect":"NoExecute","key":"node.kubernetes.io/unreachable","operator":"Exists"}]` | Tolerations of the HAProxy pods: bound to their node when it is lost or marked out-of-service (with Local a HAProxy serves only its own node, so a moved one would serve nobody). No RAN taint: no database client runs on the RAN node. |
| database.pxc.image | string | `"percona/percona-xtradb-cluster:8.4.8-8.1"` | PXC image: the 8.4 build the operator release lists as tested (operator 1.20.0: 8.4.8-8.1). A site with a registry mirror sets the full reference. |
| database.pxc.nodes | list | `[]` | kubernetes.io/hostname of each data member's node, one per member (size entries, all different): a required nodeAffinity to these nodes plus a required pod anti-affinity per hostname puts exactly one member on each. Empty: anti-affinity per hostname only, the scheduler picks the nodes. |
| database.pxc.pinOrdinals | bool | `true` | With nodes set: create each member's data claim (datadir-<clusterName>-pxc-<n>) before the operator does, with its node chosen (nodes[n]), so member n always runs on nodes[n] and member 0, the one HAProxy writes to first, on nodes[0]. Needs a node-local provisioner that honours volume.kubernetes.io/selected-node (local-path does). false: the scheduler picks which node gets which member. |
| database.pxc.podDisruptionBudget | object | `{"maxUnavailable":1}` | The operator's own pod disruption budget for the data members. |
| database.pxc.priorityClassName | string | `"firecell-prio-crit"` |  |
| database.pxc.resources | object | `{"limits":{"cpu":"1500m","memory":"2Gi"},"requests":{"cpu":"1500m","memory":"2Gi"}}` | Data member resources: requests = limits (Guaranteed QoS), fractional CPU so the static CPU manager keeps the member in the shared pool on a RAN node. The memory limit also disables the operator's autotuning for the keys set in configuration. |
| database.pxc.size | int | `3` | Number of data members: 3 or 5 (the operator's HA sizes; every member is a full copy and a vote, a majority keeps the cluster writable). |
| database.pxc.sstDonors | list | `[2,1]` | SST/IST donor order, as member ordinals: the chart appends wsrep_sst_donor=<clusterName>-pxc-<n>,... with a trailing comma (any other member when none of them can) to configuration. Default 2, 1: the member on the third node first, then the second, so the writer (member 0) is not the donor while another can be. Empty: the operator's choice. |
| database.pxc.storage.size | string | `"6Gi"` |  |
| database.pxc.storage.storageClass | string | `""` |  |
| database.pxc.tls | bool | `true` | TLS between members (gcomm, SST) and on the client port: the operator issues the certificates (with cert-manager when present). false needs the operator's unsafeFlags.tls. |
| database.pxc.tolerations | list | `[{"effect":"NoSchedule","key":"node-role.firecell/ran","operator":"Exists"},{"effect":"NoExecute","key":"node.kubernetes.io/out-of-service","operator":"Exists"},{"effect":"NoExecute","key":"node.kubernetes.io/not-ready","operator":"Exists"},{"effect":"NoExecute","key":"node.kubernetes.io/unreachable","operator":"Exists"}]` | Tolerations of the data members. The default lets a member run on the RAN / witness node (taint node-role.firecell/ran) and keeps every member bound to its node when the node is lost or marked out-of-service: its volume is node-local, so a replacement could not start anywhere else, and the Galera quorum is the fence. |
| database.schemaJob.backoffLimit | int | `1` |  |
| database.schemaJob.enabled | bool | `true` | Mode pxc (with hooks.enabled): the Job <release>-db-schema-r<revision> (a plain Job of each revision; the post-install/post-upgrade hook <release>-db-schema only on the copy revision, migration.fromSingle) loads the init scripts into an empty database through mysql:3306, creates mysql.user, and runs the pre-upgrade Job's steps (hooks.dbUpgrade.pcfPrimaryKeys applies); the DB clients wait for its completion row. false: nothing loads the schema into the cluster and the clients wait for SQL only. |
| database.schemaJob.strictModeCheck | bool | `true` | Fail the Job when a base table without a PRIMARY KEY remains in any non-system schema (strict mode ENFORCING refuses DML on it). |
| database.schemaJob.timeoutSeconds | int | `1200` |  |
| database.schemaJob.waitSeconds | int | `900` | Seconds the Job waits for an SQL answer through mysql:3306 (a new cluster needs a few minutes for its three members). |
| eir.command[0] | string | `"/usr/local/bin/cn5g-eir"` |  |
| eir.command[1] | string | `"--config"` |  |
| eir.command[2] | string | `"/etc/cn5g-eir/eir.yaml"` |  |
| eir.config.advertiseApiRoot | string | `""` |  |
| eir.config.allowAnonymous | bool | `true` |  |
| eir.config.authProfile | string | `"auto"` |  |
| eir.config.checkToken | string | `"lab-amf-token"` |  |
| eir.config.healthHttp1Port | int | `8081` |  |
| eir.config.listenHost | string | `"0.0.0.0"` |  |
| eir.config.listenPort | int | `8080` |  |
| eir.config.mysqlDatabase | string | `""` |  |
| eir.config.nrfEnabled | bool | `true` |  |
| eir.config.nrfNfmUrl | string | `""` |  |
| eir.config.nrfRequired | bool | `true` |  |
| eir.config.peiSupiBindingCheck | bool | `true` |  |
| eir.config.provToken | string | `""` |  |
| eir.configMountPath | string | `"/etc/cn5g-eir/eir.yaml"` |  |
| eir.enabled | bool | `true` |  |
| eir.fcaps.datastore.file | string | `"cm.json"` |  |
| eir.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| eir.fcaps.datastore.size | string | `"128Mi"` |  |
| eir.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| eir.fcaps.enabled | bool | `false` |  |
| eir.fcaps.intentConfigMap.name | string | `"oai-eir-cm-intent"` |  |
| eir.fcaps.intentConfigMap.optional | bool | `true` |  |
| eir.fcaps.intentMode | string | `"configmap"` |  |
| eir.fcaps.mnsPort | int | `9091` |  |
| eir.image | string | `"cn5g-eir"` |  |
| eir.imageOverride | string | `""` |  |
| eir.imageTag | string | `""` |  |
| eir.priorityClassName | string | `"firecell-prio-normal"` |  |
| eir.resources.limits.cpu | string | `"1000m"` |  |
| eir.resources.limits.memory | string | `"1Gi"` |  |
| eir.resources.requests.cpu | string | `"100m"` |  |
| eir.resources.requests.memory | string | `"256Mi"` |  |
| extDn.enabled | bool | `false` |  |
| extDn.image | string | `"trf-gen-cn5g"` |  |
| extDn.imageOverride | string | `""` |  |
| extDn.imageTag | string | `"latest"` |  |
| extDn.n6.ip | string | `""` |  |
| extDn.n6.nadName | string | `"ext-dn-n6"` |  |
| extDn.priorityClassName | string | `"firecell-prio-support"` |  |
| extDn.resources.limits.cpu | string | `"200m"` |  |
| extDn.resources.limits.memory | string | `"128Mi"` |  |
| extDn.resources.requests.cpu | string | `"50m"` |  |
| extDn.resources.requests.memory | string | `"64Mi"` |  |
| extDn.sidecar.enabled | bool | `false` |  |
| extDn.sidecar.image | string | `"nms-extdn-probe-sidecar"` |  |
| extDn.sidecar.imageOverride | string | `""` |  |
| extDn.sidecar.imageTag | string | `"latest"` |  |
| extDn.sidecar.resources.limits.cpu | string | `"200m"` |  |
| extDn.sidecar.resources.limits.memory | string | `"128Mi"` |  |
| extDn.sidecar.resources.requests.cpu | string | `"50m"` |  |
| extDn.sidecar.resources.requests.memory | string | `"64Mi"` |  |
| fcAcsAgent.config | string | `"auth:\n  enabled: true\n  realm: \"TR-069 ACS\"\n  algorithm: MD5\n  qop: auth\n  nonce_timeout: 3600\n\ncredentials:\n  username: cpe\n  password: cpe\n\ninitial_attach:\n  vendors:\n    cloudran:\n      management:\n        Device.ManagementServer.PeriodicInformEnable: true\n        Device.ManagementServer.PeriodicInformInterval: 20\n      perf_mgmt:\n        Device.FAP.PerfMgmt.Config.1.Enable: true\n        Device.FAP.PerfMgmt.Config.1.URL: \"http://{{ .Values.network.acsExternalIP }}:7547/smallcell/FileUploadService\"\n        Device.FAP.PerfMgmt.Config.1.PeriodicUploadInterval: 300\n        Device.FAP.PerfMgmt.Config.1.PeriodicUploadTime: \"2026-02-17T14:25:00Z\"\n        Device.FAP.PerfMgmt.Config.1.Username: \"cpe\"\n        Device.FAP.PerfMgmt.Config.1.Password: \"cpe\"\n    askey:\n      management:\n        Device.ManagementServer.PeriodicInformEnable: true\n        Device.ManagementServer.PeriodicInformInterval: 20\n      perf_mgmt:\n        Device.FAP.PerfMgmt.Config.1.Enable: true\n        Device.FAP.PerfMgmt.Config.1.URL: \"http://{{ .Values.network.acsExternalIP }}:7547/smallcell/FileUploadService\"\n        Device.FAP.PerfMgmt.Config.1.PeriodicUploadInterval: 300\n        Device.FAP.PerfMgmt.Config.1.PeriodicUploadTime: \"2026-02-17T14:25:00Z\"\n        Device.FAP.PerfMgmt.Config.1.Username: \"cpe\"\n        Device.FAP.PerfMgmt.Config.1.Password: \"cpe\"\n\nmonitoring:\n  ue_count_poll_interval_s: 10\n\nnms_address: \"http://nms-api.firecell-nms.svc.cluster.local:5001\"\n"` |  |
| fcAcsAgent.database.host | string | `"mysql"` |  |
| fcAcsAgent.database.name | string | `"firecell_ran_tr069"` |  |
| fcAcsAgent.database.port | int | `3306` |  |
| fcAcsAgent.database.user | string | `"root"` |  |
| fcAcsAgent.enabled | bool | `false` |  |
| fcAcsAgent.image | string | `"fc-acs-agent"` |  |
| fcAcsAgent.imageOverride | string | `""` |  |
| fcAcsAgent.imageTag | string | `"5.0.1.0"` |  |
| fcAcsAgent.logLevel | string | `"info"` |  |
| fcAcsAgent.pmUploadDir | string | `"/tmp/pm_uploads"` |  |
| fcAcsAgent.priorityClassName | string | `"firecell-prio-normal"` |  |
| fcAcsAgent.resources.limits.cpu | string | `"1000m"` |  |
| fcAcsAgent.resources.limits.memory | string | `"512Mi"` |  |
| fcAcsAgent.resources.requests.cpu | string | `"200m"` |  |
| fcAcsAgent.resources.requests.memory | string | `"256Mi"` |  |
| fcAcsAgent.serviceType | string | `"LoadBalancer"` |  |
| global.busyboxImage | string | `"docker.io/library/busybox:1.38.0-glibc"` |  |
| global.dnsConfig | object | `{}` |  |
| global.imagePullPolicy | string | `"IfNotPresent"` |  |
| global.imagePullSecrets[0].name | string | `"dockerhub-regcred"` |  |
| global.imageRegistry | string | `"docker.io/accelleran"` |  |
| global.namespace | string | `"firecell-core"` |  |
| global.nodeSelector | object | `{}` |  |
| global.pkgVersion | string | `"6.0.1"` |  |
| global.sbi.oauth2.enabled | bool | `true` |  |
| global.sbi.oauth2.keySource | string | `"helm"` |  |
| global.sbi.oauth2.publicKeySecret | string | `"nrf-oauth2-public-key"` |  |
| global.sbi.oauth2.signingKeySecret | string | `"nrf-oauth2-signing-key"` |  |
| global.sbi.oauth2.tokenRefreshMarginS | int | `30` |  |
| global.sbi.oauth2.tokenValiditySeconds | int | `3600` |  |
| global.sbi.tls.certManager.duration | string | `"8760h"` |  |
| global.sbi.tls.certManager.renewBefore | string | `"720h"` |  |
| global.sbi.tls.enabled | bool | `true` |  |
| global.sbi.tls.helm.caDays | int | `3650` |  |
| global.sbi.tls.helm.certDays | int | `825` |  |
| global.sbi.tls.requireClientCert | bool | `true` |  |
| global.sbi.tls.secretPrefix | string | `"sbi-tls"` |  |
| global.sbi.tls.source | string | `"helm"` |  |
| global.sbi.tls.verifyPeer | bool | `true` |  |
| global.timezone | string | `"Europe/Paris"` |  |
| global.tolerations | list | `[]` |  |
| ha.nodeLoss.tolerationSeconds | object | `{"fenced":null,"nodeBound":null,"stateless":null}` | NoExecute tolerations for node.kubernetes.io/not-ready and unreachable, per node-loss class: how long a pod stays bound to a lost node before it is evicted and rescheduled. Each class: null (default) adds nothing (Kubernetes adds 300 s), a whole number of seconds, or never (no seconds: never evicted). Appended to global.tolerations (a key already there is left alone) unless the workload sets tolerations itself (<nf>.tolerations, even []). Classes: fenced = lease-fenced two-copy workloads (AMF, SMF and NSSF warm standby, AMF/SMF seats, NRF with 2 or more active-active replicas); stateless = single copies without a fence (AUSF, UDM, UDR, PCF, NEF, EIR, UDSF front, single NRF/NSSF/AMF/SMF, ext-dn, ACS agent); nodeBound = tied to one node (the hostNetwork IMS pods). A workload's own class: <nf>.ha.nodeLossClass (fenced, stateless or nodeBound; for the IMS pods also ims.ha.nodeLossClass). Suggested with R7 node timings: fenced 30, stateless 10, nodeBound never (examples/values-ha-spread.yaml). |
| ha.placement.coreNodeLabel | object | `{"firecell.io/core":"true"}` | The node label of the nodes that may run core workloads (the core servers, not the RAN/witness node), one or more key: value pairs (all must match). Used only with mode spread. |
| ha.placement.mode | string | `"single-site"` | single-site: the values decide (global.*, <nf>.*), as before. spread: every core workload gets a required nodeAffinity on coreNodeLabel (unless its affinity already has a nodeAffinity), single-copy workloads (class stateless) also a topologySpreadConstraints (maxSkew 1 per hostname, ScheduleAnyway, on firecell.io/role: core-nf) unless one is set, and n2front takes coreNodeLabel as its nodeSelector when n2front.nodeSelector is empty. The two-copy workloads keep their anti-affinity terms (warm standby: required, one per node; AMF seats and NRF active-active: preferred). The UDSF front needs udsf.replicas 2 or more (AD-557), one replica per node. Node-bound workloads (class nodeBound) keep their own pin. A global.nodeSelector still applies on top (for example site: central pins everything back to one node); NOTES.txt warns about it. |
| ha.placement.strict | bool | `false` | true: the render fails while a node-bound single copy remains (the list NOTES.txt prints with mode spread: MySQL, the standalone UDSF Redis, a hostNetwork UPF without HA, the hostNetwork IMS pods, a one-endpoint n2front). The acceptance gate for "the loss of any one server keeps the service up". |
| hooks.dbUpgrade.enabled | bool | `true` |  |
| hooks.dbUpgrade.pcfPrimaryKeys | bool | `true` |  |
| hooks.dbUpgrade.timeoutSeconds | int | `180` |  |
| hooks.enabled | bool | `true` |  |
| hooks.postDelete.enabled | bool | `true` |  |
| hooks.postDelete.image | string | `""` |  |
| hooks.postDelete.timeoutSeconds | int | `90` |  |
| hooks.postFlight.apiImage | string | `""` |  |
| hooks.postFlight.backoffLimit | int | `1` |  |
| hooks.postFlight.enabled | bool | `true` |  |
| hooks.postFlight.image | string | `""` |  |
| hooks.postFlight.intervalSeconds | int | `4` |  |
| hooks.postFlight.retries | int | `30` |  |
| hooks.postFlight.timeoutSeconds | int | `300` |  |
| hooks.postFlight.verifyNrfRegistrations | bool | `true` |  |
| hooks.postFlight.verifyPfcpAssociation | bool | `true` |  |
| hooks.preFlight.backoffLimit | int | `1` |  |
| hooks.preFlight.enabled | bool | `true` |  |
| hooks.preFlight.image | string | `""` |  |
| hooks.preFlight.requireSctp | bool | `true` |  |
| hooks.preFlight.timeoutSeconds | int | `120` |  |
| hooks.preFlight.verifyGateway | bool | `true` |  |
| ims.credentials.cxDbPassword | string | `""` |  |
| ims.credentials.existingSecret | string | `""` |  |
| ims.credentials.kamailioDbPassword | string | `""` |  |
| ims.cxGateway.allowedPeers | string | `""` |  |
| ims.cxGateway.cxSot | string | `"udr"` |  |
| ims.cxGateway.dropWildcardAccount | bool | `false` |  |
| ims.cxGateway.enabled | bool | `true` |  |
| ims.cxGateway.hostNetwork | bool | `true` |  |
| ims.cxGateway.image | string | `"ims-cx-gateway"` |  |
| ims.cxGateway.imageOverride | string | `""` |  |
| ims.cxGateway.imageTag | string | `""` |  |
| ims.cxGateway.ip | string | `""` |  |
| ims.cxGateway.mode | string | `"split"` |  |
| ims.cxGateway.port | int | `3868` |  |
| ims.cxGateway.resources.limits.cpu | string | `"500m"` |  |
| ims.cxGateway.resources.limits.memory | string | `"512Mi"` |  |
| ims.cxGateway.resources.requests.cpu | string | `"100m"` |  |
| ims.cxGateway.resources.requests.memory | string | `"256Mi"` |  |
| ims.dbAccountHost | string | `""` |  |
| ims.enabled | bool | `true` |  |
| ims.engine | string | `"kamailio"` |  |
| ims.icscf.bindPort | int | `4060` |  |
| ims.icscf.hostNetwork | bool | `true` |  |
| ims.icscf.ip | string | `""` |  |
| ims.image | string | `"kamailio-ims"` |  |
| ims.imageOverride | string | `""` |  |
| ims.imageTag | string | `""` |  |
| ims.mysqlHost | string | `""` |  |
| ims.mysqlPort | string | `""` |  |
| ims.pcscf.alternative.bindPort | string | `""` |  |
| ims.pcscf.alternative.enabled | bool | `false` |  |
| ims.pcscf.alternative.ip | string | `""` |  |
| ims.pcscf.alternative.ipsecClientPort | string | `""` |  |
| ims.pcscf.alternative.ipsecServerPort | string | `""` |  |
| ims.pcscf.alternative.pcfHttpVersion | string | `""` |  |
| ims.pcscf.alternative.pcfUri | string | `""` |  |
| ims.pcscf.bindPort | int | `5060` |  |
| ims.pcscf.hostNetwork | bool | `true` |  |
| ims.pcscf.ip | string | `""` |  |
| ims.pcscf.ipsecClientPort | int | `5100` |  |
| ims.pcscf.ipsecServerPort | int | `6100` |  |
| ims.pcscf.privileged | bool | `true` |  |
| ims.priorityClassName | string | `"firecell-prio-support"` |  |
| ims.registrationExpires | string | `"3600"` |  |
| ims.resources.limits.cpu | string | `"2000m"` |  |
| ims.resources.limits.memory | string | `"2Gi"` |  |
| ims.resources.requests.cpu | string | `"250m"` |  |
| ims.resources.requests.memory | string | `"512Mi"` |  |
| ims.rtpengine.enabled | bool | `false` |  |
| ims.rtpengine.ip | string | `"127.0.0.1"` |  |
| ims.rxN5Iwf.allowedPeers | string | `""` |  |
| ims.rxN5Iwf.diameterPort | int | `3868` |  |
| ims.rxN5Iwf.enabled | bool | `false` |  |
| ims.rxN5Iwf.epcDomain | string | `""` |  |
| ims.rxN5Iwf.image | string | `"rx-n5-iwf"` |  |
| ims.rxN5Iwf.imageOverride | string | `""` |  |
| ims.rxN5Iwf.imageTag | string | `""` |  |
| ims.rxN5Iwf.logLevel | string | `"INFO"` |  |
| ims.rxN5Iwf.notifyPort | int | `8080` |  |
| ims.rxN5Iwf.notifyUri | string | `""` |  |
| ims.rxN5Iwf.nrf.nfInstanceId | string | `""` |  |
| ims.rxN5Iwf.nrf.register | bool | `false` |  |
| ims.rxN5Iwf.nrf.uri | string | `""` |  |
| ims.rxN5Iwf.originHost | string | `""` |  |
| ims.rxN5Iwf.pcfHttpVersion | string | `""` |  |
| ims.rxN5Iwf.pcfTimeoutS | int | `5` |  |
| ims.rxN5Iwf.pcfUri | string | `""` |  |
| ims.rxN5Iwf.resources.limits.cpu | string | `"500m"` |  |
| ims.rxN5Iwf.resources.limits.memory | string | `"256Mi"` |  |
| ims.rxN5Iwf.resources.requests.cpu | string | `"50m"` |  |
| ims.rxN5Iwf.resources.requests.memory | string | `"64Mi"` |  |
| ims.rxN5Iwf.rxRegEnabled | bool | `false` |  |
| ims.rxN5Iwf.state.maxAgeS | int | `86400` |  |
| ims.rxN5Iwf.state.size | string | `"64Mi"` |  |
| ims.rxN5Iwf.state.storageClassName | string | `"local-path"` |  |
| ims.rxN5Iwf.state.volume | string | `"emptyDir"` |  |
| ims.scscf.bindPort | int | `6060` |  |
| ims.scscf.hostNetwork | bool | `true` |  |
| ims.scscf.ip | string | `""` |  |
| ims.scscf.pcscfDownSeconds | string | `""` |  |
| ims.sidecar.enabled | bool | `false` |  |
| ims.sidecar.image | string | `"nms-ims-sidecar"` |  |
| ims.sidecar.imageOverride | string | `""` |  |
| ims.sidecar.imageTag | string | `"latest"` |  |
| ims.sidecar.resources.limits.cpu | string | `"200m"` |  |
| ims.sidecar.resources.limits.memory | string | `"128Mi"` |  |
| ims.sidecar.resources.requests.cpu | string | `"50m"` |  |
| ims.sidecar.resources.requests.memory | string | `"64Mi"` |  |
| ims.sipConf | string | `"[general]\nlanguage=en\ntcpenable=yes\ntcpbindaddr=0.0.0.0\ntcpbindport=5060\nsrvlookup=yes\n"` |  |
| ims.strictSecrets | bool | `false` |  |
| ims.ueImsSubnet | string | `"14.1.1.0/25"` |  |
| ims.upfN6Gateway | string | `""` |  |
| ims.usersConf | string | `""` |  |
| mysql.database | string | `"oai_db"` |  |
| mysql.enabled | bool | `true` |  |
| mysql.extraInitSql | string | `""` |  |
| mysql.image | string | `"mysql:8.4"` |  |
| mysql.imageOverride | string | `"docker.io/library/mysql:8.4"` |  |
| mysql.keepSecretOnUninstall | bool | `false` |  |
| mysql.password | string | `""` |  |
| mysql.priorityClassName | string | `""` |  |
| mysql.resources.limits.cpu | string | `"1000m"` |  |
| mysql.resources.limits.memory | string | `"2Gi"` |  |
| mysql.resources.requests.cpu | string | `"600m"` |  |
| mysql.resources.requests.memory | string | `"1Gi"` |  |
| mysql.rootPassword | string | `""` |  |
| mysql.storage.size | string | `"6Gi"` |  |
| mysql.storage.storageClass | string | `""` |  |
| mysql.user | string | `""` |  |
| n2front.amfName | string | `""` | AD-152: N2F_AMF_NAME, the AMF Name in NG Setup Response, the same on every front. Required; a PrintableString of at most 150 characters (TS 38.413). |
| n2front.compat | object | `{"addrs":[],"adoptionGraceMs":"","ifaces":[]}` | N2-6c (accelleran/cn5g-n2-front#30): the compatibility address for single-TNLA gNBs (for the migration, today's single-AMF N2 address, AD-206 MG-D3). One front holds it at a time under the role lease n2front.<site>.role-addr-0 and adds it itself (netlink, no IPAM), so it must be addable on the listed path of both front pods. Empty addrs: off (no compatibility address, no NET_RAW). |
| n2front.compat.addrs | list | `[]` | N2F_COMPAT_ADDRS: 1-2 addr/prefix entries, for example ["192.0.2.158/24"]; no wildcard, none also in extAddrs, no v4-mapped IPv6 (with compat on also not in extAddrs, any spelling: accelleran/cn5g-n2-front#33). Duplicates are compared as text, so two spellings of one IPv6 address are not caught. |
| n2front.compat.adoptionGraceMs | string | `""` | N2F_UDSF_ADOPTION_GRACE_MS. Empty: the UDSF's UDSF_ADOPTION_GRACE_MS as this chart sets it (udsf.redis.sentinel.adoptionGraceMs on a Sentinel site), else 2000. AD-283: with this chart's UDSF an explicit value must equal that G (above it two fronts hold the compatibility address at once, below it none does for a while). Only when udsf.host names another UDSF (not this chart's UDSF Service) may it differ, and it is then required: set it equal to that UDSF's UDSF_ADOPTION_GRACE_MS. On SIGTERM the holder needs ceil((G - 850 + 2 x UDSF RPC) / 1000) + 1 s of the pods' 30 s grace period; the render checks it. |
| n2front.compat.ifaces | list | `[]` | N2F_COMPAT_IFACES: one N2 path per address (net1, net2). |
| n2front.enabled | bool | `false` | AD-152: render StatefulSet n2-front (containers sctp-holder and n2f), its PodDisruptionBudget, ConfigMap n2-front-ext-addrs and one NetworkAttachmentDefinition per path. Needs `amf.activeActive.enabled` with seats and Kubernetes 1.28 or later (N2F_ENDPOINT_ID comes from the pod label apps.kubernetes.io/pod-index). |
| n2front.endpointLeaseTtlS | string | `nil` | AD-152 N2-6a: N2F_ENDPOINT_LEASE_TTL_S of the holder's UDSF endpoint lease, 3-15 s. Empty: the holder default (3). |
| n2front.extAddrs | list | `[]` | AD-152: N2F_EXT_ADDRS per front endpoint, index = ordinal: one list of 1-2 numeric `address/prefix` entries per endpoint (one per path), unique, for example `[["10.0.1.10/24","10.0.2.10/24"],["10.0.1.11/24","10.0.2.11/24"]]`. Rendered into ConfigMap n2-front-ext-addrs (key = ordinal); the `sctp-holder` container adds them on `net1`/`net2` under its UDSF endpoint lease (N2-6a, `NET_ADMIN`), while the NADs use IPAM none. |
| n2front.extLinkBounce | bool | `true` | n2front.extLinkBounce: the holder bounces each N2 path link (net1, net2) once at serving start (env N2F_EXT_LINK_BOUNCE=1), so a gNB re-learns the new pod's MAC at once after a pod replacement. The n2-front NADs then chain the CNI `tuning` plugin, which sets net.ipv4.conf.<if>.arp_notify, net.ipv6.conf.<if>.keep_addr_on_down and net.ipv6.conf.<if>.ndisc_notify to 1 on each path (not safe-listed sysctls; /proc/sys is read-only in the container). Needs the `tuning` binary next to `macvlan` in the nodes' CNI bin directory (the containernetworking/plugins release). false: the NADs are plain macvlan and the holder does not bounce. Limit: a link down drops the routes on that interface and the holder re-adds none (cn5g-n2-front has no N2F_EXT_ROUTES); with IPAM none the NADs add no route today, so keep it that way while the bounce is on. |
| n2front.extPort | int | `38412` | AD-152: N2F_EXT_PORT, the SCTP port towards the gNBs (1-65535). |
| n2front.fanoutWaitMs | int | `3000` | AD-152: N2F_FANOUT_WAIT_MS (100-60000). |
| n2front.holdNoSeatMs | int | `6000` | AD-152: N2F_HOLD_NO_SEAT_MS (0-60000). |
| n2front.holdUnreachableMode | string | `"fixed"` | N2F_HOLD_UNREACHABLE_MS strategy: how long the front holds an uplink, and keeps the adopter it chose, for a seat it cannot reach. fixed: holdUnreachableMs (today). seatLease: the AMF seat lease TTL (amf.activeActive.leaseTtlSeconds, else 15 s) + the seats' adoption grace (amf.activeActive.adoptionGraceMs or this chart's UDSF value, else 2000 ms) + 1 s, the time a lost seat needs to become adoptable (the AMF parks a UE for the same sum); holdUnreachableMs is then not used. With fixed and a hold below that sum, uplinks of a lost seat's UEs are dropped before any seat may adopt them. |
| n2front.holdUnreachableMs | int | `6000` | AD-152: N2F_HOLD_UNREACHABLE_MS (0-60000), with holdUnreachableMode fixed. |
| n2front.holderMaxAssocs | int | `4096` | AD-152: N2F_HOLDER_MAX_ASSOCS, the holder's association cap: at least 2 x seats + 1, at most 65536. |
| n2front.holderStatsMs | string | `nil` | N2-10a (accelleran/cn5g-n2-front#34): N2F_HOLDER_STATS_MS, the period at which sctp-holder writes holder-stats.json into the shared /run/n2f (read by n2f for its PM and holder alarms), 1000-60000. Empty: the holder default (5000). |
| n2front.image.repository | string | `""` | AD-152: N2 front image (Dockerfile docker/Dockerfile.n2-front.ubuntu, target oai-n2-front, binaries n2f and n2f-sctp-holder). Required, no default: for example ghcr.io/accelleran/cn5g-n2-front (CI tags pr-<N>-<sha>, edge-<sha>). |
| n2front.image.tag | string | `""` | AD-152: N2 front image tag. Required. |
| n2front.imageHoldMaxMs | int | `nil` | AD-375: N2F_IMAGE_HOLD_MAX_MS on n2f, a number 100-5000 (a quoted value is refused): the longest a restarted front holds a restored gNB's seats for its image read. When set it must be below holdUnreachableMs and holdNoSeatMs (empty: their n2f default 6000). Empty: not rendered, the n2f default (2000); that default is not checked against the holds (neither n2f nor the chart does), so with a hold of 2000 or less set imageHoldMaxMs below it. |
| n2front.internalSctp | object | `{"assocMaxRetrans":null,"hbIntervalMs":null,"pathMaxRetrans":null}` | The SCTP profile of the front's associations to the AMF seats (N2F_INT_*, both containers). Each key is rendered only when set; empty = the built-in internal profile (RTO 100-400 ms, no heartbeat, kernel path defaults). Without a heartbeat a seat whose node is lost stays "up" until a send to it fails, so new UEs keep going to it meanwhile. |
| n2front.internalSctp.assocMaxRetrans | int | `nil` | N2F_INT_ASSOC_MAX_RETRANS, 0-100 (empty: the built-in 4). |
| n2front.internalSctp.hbIntervalMs | int | `nil` | N2F_INT_HB_INTERVAL_MS, 0-60000 (0: kernel default). |
| n2front.internalSctp.pathMaxRetrans | int | `nil` | N2F_INT_PATH_MAX_RETRANS, 0-100 (0: kernel default). |
| n2front.mns.enabled | bool | `true` | N2-10a: N2F_MNS. The FCAPS MnS of the front (ManagedElement=1, VsFirecellN2FrontEndpoint; read-only ProvMnS, alarms, PM) on 9091/TCP of the n2f container, in Kubernetes only on POD_IP (AD-286), behind the headless Service n2-front and, with network policies on, NetworkPolicy n2-front-mns. false: N2F_MNS=0, no port. n2-front has no writable CM in this release; FCAPS_CM_DATASTORE points into the pod's emptyDir and holds nothing. |
| n2front.network.masterInterfaces | list | `[]` | AD-152: host interfaces for the N2 Multus macvlan networks, one per SCTP path (1 or 2); path i is NetworkAttachmentDefinition `<nadNamePrefix>-<i+1>`, attached as net<i+1>, IPAM none. |
| n2front.network.mode | string | `"bridge"` | AD-152: macvlan mode of the N2 networks. |
| n2front.network.nadNamePrefix | string | `"n2-front-path"` | AD-152: name prefix of the N2 NetworkAttachmentDefinitions. |
| n2front.nodeSelector | object | `{}` | AD-152: nodeSelector of the front pods. Keep them off the RAN witness node (LLD-N2-FRONT §10.2). Empty: with ha.placement.mode spread the core node label ha.placement.coreNodeLabel (AD-547), else none. |
| n2front.preview | bool | `false` | AD-152: preview gate for the N2 front (not yet run with a real gNB on a cluster; the n2front.probes strategies are not lab-tested). `n2front.enabled` without `preview: true` fails the render. |
| n2front.probes.liveness | string | `""` | n2front.probes.liveness: "" or none (default): no liveness probe. holderStats: sctp-holder is restarted when /run/n2f/holder-stats.json (rewritten by the holder loop every holderStatsMs) is older than statsMaxAgeMs for livenessFailureThreshold probes. A holder restart drops every SCTP association of that endpoint. The n2f liveness is logicLiveness. |
| n2front.probes.livenessFailureThreshold | int | `nil` | Liveness probe failures before a restart, 1-100. Empty: 3. |
| n2front.probes.logicHeartbeatMs | int | `nil` | N2F_LOGIC_HEARTBEAT_MS with logicLiveness heartbeat, 100-60000. Empty: 2000. |
| n2front.probes.logicLiveness | string | `""` | n2front.probes.logicLiveness: "" or none (default): no liveness probe on n2f. heartbeat: the chart sets N2F_LOGIC_HEARTBEAT_MS=logicHeartbeatMs on n2f, which then writes /run/n2f/logic-heartbeat.json from its main loop, and n2f is restarted when that file is older than logicMaxAgeMs for livenessFailureThreshold probes (a hung logic; holder-stats logic_up cannot show it). Needs an n2-front image with accelleran/cn5g-n2-front#50: an older n2f writes no file and is restarted in a loop. |
| n2front.probes.logicMaxAgeMs | int | `nil` | Largest age (ms) of logic-heartbeat.json that counts as fresh (CLOCK_BOOTTIME), above 2 x logicHeartbeatMs, at most 600000. Empty: 5 x logicHeartbeatMs, at least 10000. |
| n2front.probes.periodSeconds | int | `nil` | Probe period (s), 1-300. Empty: 5. |
| n2front.probes.startup | string | `""` | n2front.probes.startup: "" or none (default): no startup probe. holderReady: sctp-holder starts once /run/n2f/holder-stats.json comes from this container's holder process (holder_start_boottime_ms not before the container's PID 1 start) and was written after its start-up (stats_writes >= 1, so the socket is bound) and its Unix socket /run/n2f/holder.sock exists (bound before any lease); n2f once holder-stats.json was written since this n2f container started, is fresh (statsMaxAgeMs) and says "logic_up":true (n2f connected to the holder). Files left in the shared /run/n2f by a previous container do not count. The first stats write after the bind comes at once when n2f connects, else after holderStatsMs, so periodSeconds x startupFailureThreshold must be at least holderStatsMs plus two periods (checked at render). A container that does not start within that window is restarted. |
| n2front.probes.startupFailureThreshold | int | `nil` | Startup probe failures before a restart, 1-1000. Empty: 24 (2 min at 5 s). |
| n2front.probes.statsMaxAgeMs | int | `nil` | Largest age (ms) of holder-stats.json that counts as fresh, measured on CLOCK_BOOTTIME (written_boottime_ms against /proc/uptime). Above 2 x holderStatsMs, at most 600000. Empty: 6 x holderStatsMs (5000 when empty), at least 30000. |
| n2front.probes.timeoutSeconds | int | `nil` | Probe timeout (s), 1-60, below periodSeconds. Empty: 2. |
| n2front.probeVerify | int | `nil` | AD-375: N2F_PROBE_VERIFY on n2f, the number 0 or 1 (a quoted value is refused). 1: a seat that joins by the RCU probe is admitted only once its AMF CONFIGURATION UPDATE names its GUAMI; set it once the AMF images send that update on every RCU bind (A-6b). It has no effect with rcuProbe 0, where no seat joins by the probe. Empty: not rendered, the n2f default (0). |
| n2front.rcuProbe | int | `nil` | AD-375: N2F_RCU_PROBE on n2f, the number 0 or 1 (a quoted value is refused). 1: a joining AMF seat gets the RAN CONFIGURATION UPDATE probe first, which needs an AMF with accelleran/cn5g-amf#274; 0: the NG SETUP REQUEST replay first, for an AMF without it. Empty: not rendered, the n2f default (1). |
| n2front.relativeAmfCapacity | int | `255` | AD-152: N2F_RELATIVE_AMF_CAPACITY (0-255). |
| n2front.replicas | int | `2` | AD-152: front endpoints (StatefulSet replicas), 1-255; N2F_ENDPOINT_ID = ordinal. Hard pod anti-affinity puts each on its own node. |
| n2front.resources | object | `{}` | AD-152: resources of each front container (sctp-holder and n2f). Empty: none set (no sizing measured yet). |
| n2front.runAsUser | int | `10001` | AD-152, AD-203: UID and GID of the n2f container (non-root) and GID of sctp-holder. sctp-holder runs as UID 0 with only NET_ADMIN (drop ALL, no privilege escalation, read-only root filesystem), so that it can add its N2 addresses; it accepts only this UID on its socket (`N2F_HOLDER_PEER_UID`). |
| n2front.setupWaitMs | int | `3000` | AD-152: N2F_SETUP_WAIT_MS (100-60000). |
| n2front.site | string | `""` | AD-152: N2F_SITE, part of the front's UDSF lease IDs, 1-32 characters a-z, 0-9 and -. Required with the front on, and must equal amf.activeActive.site (site0 when that is empty), the site of the AMF seat leases the front looks for (AD-337b). |
| n2front.tnla.mode | string | `"single"` | N2 multi-TNLA (cn5g-n2-front docs/MULTI-TNLA.md): `single` (default: nothing rendered, one TNLA per gNB as today) or `multi`: N2F_TNLA_MODE=multi on n2f, and N2F_TNLA_PEERS from extAddrs (each endpoint's first address, {ordinal}={address}). Each endpoint then advertises the others to its gNBs (AMF CONFIGURATION UPDATE, TNL Association to Add List), and binds a TNLA a gNB adds towards it from the gNB's NG-C image. Needs at least 2 endpoints, extPort 38412, the RCU probe (rcuProbe empty or 1), and gNBs that support several TNLAs per AMF and send RAN CONFIGURATION UPDATE first on an added TNLA. |
| n2front.tnla.retryMs | int | `nil` | N2F_TNLA_RETRY_MS, 1000-600000: the no-answer timer of an advertisement and the first retry of a peer the gNB failed to set up. Empty: not rendered, the n2f default 30000. Only with mode multi. |
| n2front.tnla.weight | int | `nil` | N2F_TNLA_WEIGHT, the TNL Address Weight Factor of every endpoint, 1-255 (0 would refuse new UEs on every TNLA). Empty: not rendered, the n2f default 100. Only with mode multi. |
| n2front.udsfRpcTimeoutMs | string | `nil` | AD-152 N2-6a: N2F_UDSF_RPC_TIMEOUT_MS of the holder's UDSF calls. Empty: the holder default (500). |
| namespace.create | bool | `false` |  |
| namespace.keepOnUninstall | bool | `true` |  |
| nef.config.interfaceName | string | `"eth0"` |  |
| nef.config.monitoringEventEnabled | bool | `true` |  |
| nef.config.nrf.discoverAmf | bool | `false` |  |
| nef.config.nrf.hostname | string | `"oai-nrf"` |  |
| nef.config.nrf.port | int | `8080` |  |
| nef.config.nrf.register | bool | `true` |  |
| nef.config.peers.amf.hostname | string | `"oai-amf"` |  |
| nef.config.peers.amf.http2Port | int | `8080` |  |
| nef.config.peers.amf.port | int | `8080` |  |
| nef.config.peers.smf.hostname | string | `"oai-smf"` |  |
| nef.config.peers.smf.http2Port | int | `8080` |  |
| nef.config.peers.smf.port | int | `8080` |  |
| nef.config.peers.udm.hostname | string | `"oai-udm"` |  |
| nef.config.peers.udm.http2Port | int | `8080` |  |
| nef.config.peers.udm.port | int | `8080` |  |
| nef.config.sbiHttp2Port | int | `8080` |  |
| nef.config.sbiPort | int | `80` |  |
| nef.config.useHttp2 | bool | `false` |  |
| nef.enabled | bool | `true` |  |
| nef.fcaps.datastore.file | string | `"cm.json"` |  |
| nef.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| nef.fcaps.datastore.size | string | `"128Mi"` |  |
| nef.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| nef.fcaps.enabled | bool | `false` |  |
| nef.fcaps.intentConfigMap.name | string | `"oai-nef-cm-intent"` |  |
| nef.fcaps.intentConfigMap.optional | bool | `true` |  |
| nef.fcaps.intentMode | string | `"configmap"` |  |
| nef.fcaps.mnsPort | int | `9091` |  |
| nef.image | string | `"cn5g-nef"` |  |
| nef.imageOverride | string | `""` |  |
| nef.imageTag | string | `""` |  |
| nef.priorityClassName | string | `"firecell-prio-normal"` |  |
| nef.resources.limits.cpu | string | `"1000m"` |  |
| nef.resources.limits.memory | string | `"1Gi"` |  |
| nef.resources.requests.cpu | string | `"100m"` |  |
| nef.resources.requests.memory | string | `"256Mi"` |  |
| network.acsExternalIP | string | `"192.0.2.102"` |  |
| network.amfExternalIP | string | `"192.0.2.101"` |  |
| network.amfExternalTrafficPolicy | string | `""` |  |
| network.amfServiceType | string | `"LoadBalancer"` |  |
| network.loadBalancer.provider | string | `"metallb"` |  |
| network.metallb.cp.l2Interface | string | `"eth0"` |  |
| network.metallb.cp.poolRange | string | `"192.0.2.101-192.0.2.110"` |  |
| network.metallb.enabled | bool | `true` |  |
| network.metallb.ingress.l2Interface | string | `"eth0"` |  |
| network.metallb.ingress.poolRange | string | `"192.0.2.100/32"` |  |
| network.metallb.up.enabled | bool | `true` |  |
| network.metallb.up.l2Interface | string | `"eth1"` |  |
| network.metallb.up.poolRange | string | `"198.51.100.101-198.51.100.110"` |  |
| network.upfExternalIP | string | `"198.51.100.101"` |  |
| networkPolicies.allowNmsNamespace | bool | `true` |  |
| networkPolicies.allowedExternalCIDRs | list | `[]` |  |
| networkPolicies.allowedNamespaces | list | `[]` |  |
| networkPolicies.amfMnsClientApps | list | `["nms-api","nms-worker","nms-control-plane"]` | AD-199-upd2: callers of the AMF's MnS port 9091. With network policies on, the AMF (the per-seat AMF or the single-AMF Deployment) has its own policy (amf-mns): 9091 only from pods of nms.namespace with one of these app labels (the firecell-nms backends that call NF MnS), and only with allowNmsNamespace; every other AMF port keeps the cp-isolation sources. An empty list closes 9091. |
| networkPolicies.ciliumPolicies | bool | `false` | Render the Cilium policies (CiliumNetworkPolicy, cilium.io/v2) even when the render cannot see the cluster's API list (helm template, a GitOps render). Unset: they render only when the cluster serves cilium.io/v2/CiliumNetworkPolicy. |
| networkPolicies.enabled | bool | `true` |  |
| networkPolicies.n2frontMnsClientApps | list | `["nms-api","nms-worker","nms-control-plane"]` | AD-286 (N2-10): callers of the N2 front's MnS port 9091. With network policies and n2front on, the front has its own policy (n2-front-mns): 9091 only from pods of nms.namespace with one of these app labels, and only with allowNmsNamespace and n2front.mns.enabled; SCTP on any port only from the AMF seat pods (app oai-amf); nothing else. An empty list closes 9091. |
| networkPolicies.nfMnsClientApps | list | `["nms-api","nms-worker","nms-control-plane"]` | Callers of the MnS port of the other control-plane NFs (AUSF, UDM, UDR, PCF, NRF, EIR, NEF, UDSF, NWDAF; MnS port 9091, fixed in the NFs). With network policies on, each enabled NF has its own policy (<nf>-mns, the counterpart of smf-mns): the MnS port only from pods of nms.namespace with one of these app labels, and only with allowNmsNamespace; every other port keeps the cp-isolation sources. An empty list closes the MnS port. The UPF is outside these policies. |
| networkPolicies.smfMnsClientApps | list | `["nms-api","nms-worker","nms-control-plane"]` | Callers of the SMF MnS port 9091 (AD-138). With network policies on, the SMF has its own policy (smf-mns): 9091 only from pods of nms.namespace with one of these app labels (the firecell-nms backends that call NF MnS), and only with allowNmsNamespace; every other SMF port keeps the cp-isolation sources. An empty list closes 9091. A host-network SMF gets no policy (NOTES warns). |
| nms.namespace | string | `"firecell-nms"` | Namespace of the firecell-nms release: the RBAC subject, and the namespace networkPolicies.allowNmsNamespace admits. |
| nms.platformMonitorCert | object | `{"enabled":true,"secretName":"sbi-tls-platform-monitor"}` | Certificate for firecell-platform-monitor (mutual TLS on its MnS port 9091 and to the NMS's notification receiver): signed, kept and skipped as sbiClientCert, CN firecell-platform-monitor with the DNS names of its Service in the NMS namespace. The chart does not run the monitor: who deploys it mounts the Secret at /etc/firecell/sbi-tls; until then it has no effect. Once it is mounted, the monitor refuses cleartext on 9091, so first move its probes to the health port 9093 and upgrade the NMS. Minimum image: the first nms-firecell-platform-monitor with MnS TLS. source certManager or secrets: make it yourself (README, "Certificate of the platform monitor"). |
| nms.rbac | bool | `true` | Let ServiceAccount nms of the firecell-nms release read pods and logs, write intent ConfigMaps, and restart, stop and start the NF Deployments (AMF, SMF, PCF, UDR, UDM, NRF, AUSF, UDSF and every UPF instance) here. |
| nms.sbiClientCert | object | `{"enabled":true,"secretName":"sbi-tls-nms"}` | SBI client certificate for the NMS-NG (mutual TLS to the PCF, UDR, NRF and AMF): with global.sbi.tls.source helm, the chart signs CN firecell-nms with its CA and writes Secret secretName (tls.crt, tls.key, ca.crt) into the NMS namespace; an upgrade keeps it (lookup). Only if that namespace exists: else it is skipped, NOTES says so, and a helm upgrade after the NMS namespace exists adds it (helm template never renders it: no lookup there). source secrets: make it yourself (gen-sbi-certs.sh, then a Secret in the NMS namespace). FIXME(limitation): source certManager has no NMS certificate: the chart's Issuer is namespaced (sbi-ca in the core namespace), and an NMS Certificate would need a ClusterIssuer backed by the CA. |
| nrf.command[0] | string | `"/openair-nrf/bin/oai_nrf"` |  |
| nrf.command[1] | string | `"-c"` |  |
| nrf.command[2] | string | `"/openair-nrf/etc/config.yaml"` |  |
| nrf.command[3] | string | `"-o"` |  |
| nrf.configMountPath | string | `"/openair-nrf/etc/config.yaml"` |  |
| nrf.enabled | bool | `true` |  |
| nrf.fcaps.datastore.file | string | `"cm.json"` |  |
| nrf.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| nrf.fcaps.datastore.size | string | `"128Mi"` |  |
| nrf.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| nrf.fcaps.enabled | bool | `true` |  |
| nrf.fcaps.intentConfigMap.name | string | `"oai-nrf-cm-intent"` |  |
| nrf.fcaps.intentConfigMap.optional | bool | `true` |  |
| nrf.fcaps.intentMode | string | `"configmap"` |  |
| nrf.fcaps.mnsPort | int | `9091` |  |
| nrf.fcaps.seedConfigPath | string | `"/openair-nrf/etc/config.yaml"` |  |
| nrf.image | string | `"cn5g-nrf"` |  |
| nrf.imageOverride | string | `""` |  |
| nrf.imageTag | string | `""` |  |
| nrf.ports[0].containerPort | int | `80` |  |
| nrf.ports[0].name | string | `"sbi"` |  |
| nrf.ports[0].protocol | string | `"TCP"` |  |
| nrf.ports[1].containerPort | int | `8080` |  |
| nrf.ports[1].name | string | `"http"` |  |
| nrf.ports[1].protocol | string | `"TCP"` |  |
| nrf.priorityClassName | string | `"firecell-prio-crit"` |  |
| nrf.resources.limits.cpu | string | `"2000m"` |  |
| nrf.resources.limits.memory | string | `"2Gi"` |  |
| nrf.resources.requests.cpu | string | `"500m"` |  |
| nrf.resources.requests.memory | string | `"512Mi"` |  |
| nssf.config.apiVersion | string | `"v2"` |  |
| nssf.config.http1Port | int | `80` |  |
| nssf.config.http2Port | int | `8080` |  |
| nssf.config.interfaceName | string | `"eth0"` |  |
| nssf.config.logLevel | string | `""` |  |
| nssf.config.nrf.port | string | `""` |  |
| nssf.config.nrf.register | bool | `true` |  |
| nssf.config.sliceConfig | object | `{}` |  |
| nssf.enabled | bool | `false` |  |
| nssf.image | string | `"cn5g-nssf"` |  |
| nssf.imageOverride | string | `""` |  |
| nssf.imageTag | string | `""` |  |
| nssf.priorityClassName | string | `"firecell-prio-normal"` |  |
| nssf.resources.limits.cpu | string | `"500m"` |  |
| nssf.resources.limits.memory | string | `"512Mi"` |  |
| nssf.resources.requests.cpu | string | `"100m"` |  |
| nssf.resources.requests.memory | string | `"128Mi"` |  |
| nwdaf.config.httpRequestTimeoutMs | int | `3000` |  |
| nwdaf.config.interfaceName | string | `"eth0"` |  |
| nwdaf.config.logLevel | string | `""` |  |
| nwdaf.config.managementAddresses | object | `{}` | For functions whose management port 9091 is not at the address in their NRF profile: a map from that address to the address of the port. Needed for example for a UPF that registers its N4 address on a second network, while 9091 listens on the pod network. The NWDAF finds the functions at the NRF, so without an entry it would ask at the wrong address and raise an alarm. Example: {"192.0.2.10": "198.51.100.7"}. |
| nwdaf.config.nmsAddress | string | `""` | Host name of the NMS, for example nms-api.firecell-nms.svc.cluster.local: it reports the use of the radio cells, for the analytics USER_DATA_CONGESTION. "": it is not asked. Needs global.sbi.tls.enabled. While the radio feed is off in the NMS, the NWDAF only asks again every 5 minutes. When the NMS does not answer, it raises an alarm about the missing input. |
| nwdaf.config.nmsPort | int | `8443` | Its port for notifications over mutual TLS. |
| nwdaf.config.platformMonitor | string | `nil` | Host name of nms-firecell-platform-monitor, the source of CPU and memory use. Unset: firecell-platform-monitor.<nms.namespace>.svc.cluster.local. "": there is none; the load of a function is then its work only. When it is set and does not answer, no function gets a load value and the NWDAF raises an alarm. |
| nwdaf.enabled | bool | `false` |  |
| nwdaf.fcaps.datastore.file | string | `"cm.json"` |  |
| nwdaf.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| nwdaf.fcaps.intentConfigMap.name | string | `"firecell-nwdaf-cm-intent"` |  |
| nwdaf.history.persistence.enabled | bool | `false` |  |
| nwdaf.history.persistence.size | string | `"1Gi"` | 1Gi is enough for the default historyMaxMegabytes (400); take 2Gi for its largest value (1000). |
| nwdaf.history.persistence.storageClassName | string | `""` |  |
| nwdaf.image | string | `"cn5g-nwdaf"` |  |
| nwdaf.imageOverride | string | `""` |  |
| nwdaf.imageTag | string | `""` |  |
| nwdaf.instanceId | string | `""` |  |
| nwdaf.priorityClassName | string | `"firecell-prio-normal"` |  |
| nwdaf.resources.limits.cpu | string | `"1000m"` |  |
| nwdaf.resources.limits.memory | string | `"512Mi"` |  |
| nwdaf.resources.requests.cpu | string | `"50m"` |  |
| nwdaf.resources.requests.memory | string | `"64Mi"` |  |
| pcf.command[0] | string | `"/openair-pcf/bin/oai_pcf"` |  |
| pcf.command[1] | string | `"-c"` |  |
| pcf.command[2] | string | `"/openair-pcf/etc/config.yaml"` |  |
| pcf.command[3] | string | `"-o"` |  |
| pcf.configMountPath | string | `"/openair-pcf/etc/config.yaml"` |  |
| pcf.enabled | bool | `true` |  |
| pcf.fcaps.datastore.file | string | `"cm.json"` |  |
| pcf.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| pcf.fcaps.datastore.size | string | `"128Mi"` |  |
| pcf.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| pcf.fcaps.enabled | bool | `true` |  |
| pcf.fcaps.intentConfigMap.name | string | `"oai-pcf-cm-intent"` |  |
| pcf.fcaps.intentConfigMap.optional | bool | `true` |  |
| pcf.fcaps.intentMode | string | `"configmap"` |  |
| pcf.fcaps.mnsPort | int | `9091` |  |
| pcf.fcaps.seedConfigPath | string | `"/openair-pcf/etc/config.yaml"` |  |
| pcf.image | string | `"cn5g-pcf"` |  |
| pcf.imageOverride | string | `""` |  |
| pcf.imageTag | string | `""` |  |
| pcf.ports[0].containerPort | int | `80` |  |
| pcf.ports[0].name | string | `"sbi"` |  |
| pcf.ports[0].protocol | string | `"TCP"` |  |
| pcf.ports[1].containerPort | int | `8080` |  |
| pcf.ports[1].name | string | `"http"` |  |
| pcf.ports[1].protocol | string | `"TCP"` |  |
| pcf.priorityClassName | string | `"firecell-prio-normal"` |  |
| pcf.resources.limits.cpu | string | `"2000m"` |  |
| pcf.resources.limits.memory | string | `"2Gi"` |  |
| pcf.resources.requests.cpu | string | `"500m"` |  |
| pcf.resources.requests.memory | string | `"512Mi"` |  |
| pcf.waitForMysql | bool | `true` |  |
| priorityClasses.corePreemptionPolicy | string | `"Never"` |  |
| priorityClasses.create | bool | `true` |  |
| smf.activeActive.adoptionGraceMs | int | `nil` | accelleran/cn5g-smf#311: SMF_UDSF_ADOPTION_GRACE_MS on every seat, the UDSF's UDSF_ADOPTION_GRACE_MS (2000-60000), which the SMF cannot read from the UDSF and uses for its park hold cap (TTL + G + 1 s). Empty: this chart's UDSF value on a Sentinel or statefulset Redis layout (udsf.redis.sentinel.adoptionGraceMs), else not rendered (the SMF default 2000, the cn5g-udsf default). Required when udsf.host names another UDSF (not this chart's UDSF Service): that UDSF's UDSF_ADOPTION_GRACE_MS; the render fails without it. Same rule as amf.activeActive.adoptionGraceMs. |
| smf.activeActive.advertiseNfSet | bool | `false` | AD-214: SMF_ADVERTISE_NF_SET, the nfSetIdList in the seats' NRF profiles. Keep false until the NRF slice lands (LLD-SBI §9). |
| smf.activeActive.allowDirectSwitch | bool | `false` | AD-214: allow turning `enabled` on or off in one release (preview). By default the render fails while the other kind (Deployment oai-smf or its pods, or the seat StatefulSet or its pods) still exists. The make-before-break migration to seat 0 (§3.8) is not built yet; until then use a maintenance window (`smf.enabled: false` first, which stops the SMF service and does not meet R-1) or this switch. `helm rollback` skips the check. |
| smf.activeActive.clusterDomain | string | `"cluster.local"` | AD-214: the cluster DNS domain of the per-seat FQDNs and of the set-level URI. |
| smf.activeActive.drainTimeoutS | int | `120` | AD-214: SMF_AA_DRAIN_TIMEOUT_S, the bound of a seat's drain (S-D6), 1-3600 s. The preStop hook waits at most this + 5 s. |
| smf.activeActive.enabled | bool | `false` | AD-214 (LLD-SMF-SEATS-DELTA §4, S-D1): run the SMF as StatefulSet `statefulSetName`, one pod per seat (`replicas`, podManagementPolicy Parallel, RollingUpdate one seat at a time), with the headless governing Service `headlessServiceName` (publishNotReadyAddresses true: each seat's FQDN `<pod>.<headlessServiceName>.<namespace>.svc.<clusterDomain>` keeps resolving while it starts or drains; PFCP Node ID of seats 1 and up, the seat channel, MnS 9091) instead of Deployment `oai-smf`. Service `oai-smf` stays the Ready-only set-level SBI Service; nothing uses the headless name as an SBI target. Needs the UDSF and `preview`; refused with `smf.hostNetwork`, `smf.fcaps.intentMode` pvc, and with more than one seat on the Multus static N4 address. Default off: the default render keeps the Deployment (the non-HA 1-seat profile is a separate change, PLAN-HA-SWITCH §8). |
| smf.activeActive.headlessServiceName | string | `"oai-smf-aa"` | AD-214: the headless governing Service (DNS-1035 label, not `oai-smf`). It cannot be changed later for the same `statefulSetName` (a StatefulSet's serviceName is immutable). |
| smf.activeActive.leaseTtlSeconds | int | `nil` | accelleran/cn5g-smf#311: SMF_AA_SEAT_LEASE_TTL_S, the seat lease TTL in seconds (3-15); a lost seat becomes adoptable after TTL + the UDSF's adoption grace. Empty: not rendered (the SMF default 15 s). |
| smf.activeActive.mpas | bool | `false` | AD-220: SMF_AA_MPAS, "Multiple PFCP Associations to the same SMF Set" (the CP Function Features MPAS bit and the SMF Set ID IE in PFCP Association Setup, TS 29.244 5.22.3); acts only with the seats and SMF_SET_ID. Not supported before cn5g-smf P3 (TS 29.244 V18.10.0 5.22.3 items 1, 5, 6 and 8); keep false. |
| smf.activeActive.n4NoMasquerade | bool | `false` | AD-214: the site asserts that SMF → UPF N4 traffic from the pod network is not masqueraded (the UPF N4 subnet is excluded from SNAT; galaxy change, AD-204). Needed for more than one seat without Multus: each seat's CP F-SEID must be the source address of its own PFCP association (AD-190-upd), or the UPF deletes the sessions moved to it at the drain. |
| smf.activeActive.preview | bool | `false` | AD-214, AD-287: render the seats. cn5g-smf has the seat lease and record, per-SUPI owner and restore by owner, SCID partitions, lookup and forward of a miss, adoption with re-key on N4, UE IP reservations and the associations per seat; the seat drain (S-5) is not built and seat mode is not lab-tested, so it is not for production. Without it the render fails. |
| smf.activeActive.replicas | int | `1` | AD-214, AD-287: the number of SMF seats, 1-32. More than 1 on the pod network needs `n4NoMasquerade`; more than 1 with the Multus static N4 address is refused. More than one seat needs a cn5g-smf image that gates seat >= 1 on the UDSF ownerMarker (accelleran/cn5g-smf#281); an older image keeps seats >= 1 not Ready. |
| smf.activeActive.setId | string | `"1"` | AD-214: the <Set ID> of SMF_SET_ID `set<setId>.smfset.5gc.mnc<MNC, 3 digits>.mcc<MCC>` (the NfSetId form, LLD-SBI §6); the same string goes into the PFCP SMF Set ID IE. 1-16 lower-case letters or digits. |
| smf.activeActive.statefulSetName | string | `"oai-smf-aa"` | AD-214: the StatefulSet name (a DNS label of at most 52 characters) and its STATEFULSET_NAME env; the SMF takes its seat from the hostname <statefulSetName>-<n>. |
| smf.activeActive.terminationGracePeriodSeconds | string | `""` | AD-214; accelleran/cn5g-smf#198: terminationGracePeriodSeconds of the seats (also SMF_TERMINATION_GRACE_SECONDS); empty = drainTimeoutS + 5 (preStop wait) + ceil(smf.shutdownDrainBudgetMs / 1000) + 5, 150 s at the defaults, and a smaller value is refused (§3.3). |
| smf.activeActive.upfHoldS | string | `nil` | AD-490 (1): SMF_AA_UPF_HOLD_S, the UPF hold duration in seconds (0-86400) for a lost SMF's sessions (matching upf.support_features.smf_unreachable_hold_s). Unset/null: not set (SMF uses its default). |
| smf.command[0] | string | `"/openair-smf/bin/oai_smf"` |  |
| smf.command[1] | string | `"-c"` |  |
| smf.command[2] | string | `"/openair-smf/etc/config.yaml"` |  |
| smf.command[3] | string | `"-o"` |  |
| smf.configMountPath | string | `"/openair-smf/etc/config.yaml"` |  |
| smf.enabled | bool | `true` |  |
| smf.fcaps.datastore.file | string | `"cm.json"` |  |
| smf.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| smf.fcaps.datastore.size | string | `"128Mi"` |  |
| smf.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| smf.fcaps.enabled | bool | `true` |  |
| smf.fcaps.intentConfigMap.name | string | `"oai-smf-cm-intent"` |  |
| smf.fcaps.intentConfigMap.optional | bool | `true` |  |
| smf.fcaps.intentMode | string | `"configmap"` |  |
| smf.fcaps.mnsPort | int | `9091` |  |
| smf.fcaps.seedConfigPath | string | `"/openair-smf/etc/config.yaml"` |  |
| smf.hostNetwork | bool | `false` |  |
| smf.hostPfcpIP | string | `""` |  |
| smf.hostPfcpMacvlan | string | `"smf-n4-mac"` |  |
| smf.image | string | `"cn5g-smf"` |  |
| smf.imageOverride | string | `""` |  |
| smf.imageTag | string | `""` |  |
| smf.mnsInterface | string | `""` |  |
| smf.multus.cniType | string | `"ipvlan"` |  |
| smf.multus.enabled | bool | `false` |  |
| smf.multus.masterInterface | string | `"eth0"` |  |
| smf.multus.mode | string | `"l3s"` |  |
| smf.multus.nadName | string | `"smf-n4-net"` |  |
| smf.multus.subnetPrefix | int | `24` |  |
| smf.n4IP | string | `""` |  |
| smf.n4Interface | string | `"eth0"` |  |
| smf.pcfCreateTimeoutMs | string | `""` | SMF_PCF_CREATE_TIMEOUT_MS, 100-7000 ms (empty: 1000). How long the SMF waits for the PCF's answer to Npcf_SMPolicyControl_Create before the session goes on with the default rules. The AMF's Nsmf timeout must stay above the total time of the SMF's answer. Needs an SMF image with accelleran/cn5g-smf#326 (rc-03; on master through #339), which no SMF tag has yet (latest v6.0.1); older images ignore it. |
| smf.pfcpParentInterface | string | `""` |  |
| smf.ports[0].containerPort | int | `80` |  |
| smf.ports[0].name | string | `"sbi"` |  |
| smf.ports[0].protocol | string | `"TCP"` |  |
| smf.ports[1].containerPort | int | `8080` |  |
| smf.ports[1].name | string | `"http"` |  |
| smf.ports[1].protocol | string | `"TCP"` |  |
| smf.ports[2].containerPort | int | `8805` |  |
| smf.ports[2].name | string | `"n4"` |  |
| smf.ports[2].protocol | string | `"UDP"` |  |
| smf.priorityClassName | string | `"firecell-prio-high"` |  |
| smf.progressDeadlineSeconds | int | `1200` |  |
| smf.readyMarker.enabled | bool | `false` |  |
| smf.resources.limits.cpu | string | `"4000m"` |  |
| smf.resources.limits.memory | string | `"4Gi"` |  |
| smf.resources.requests.cpu | string | `"1000m"` |  |
| smf.resources.requests.memory | string | `"1Gi"` |  |
| smf.sbiClusterIP | string | `"10.42.0.1"` |  |
| smf.sbiInterface | string | `"cni0"` |  |
| smf.shutdownDrainBudgetMs | string | `""` | accelleran/cn5g-smf#198: SMF_SHUTDOWN_DRAIN_BUDGET_MS, the bound of the SMF's whole SIGTERM shutdown, 1-3600000 ms; empty = not set, the SMF default 20000. The SMF refuses to start unless budget + 5000 <= terminationGracePeriodSeconds x 1000, and so does the render: a grace below 25 s also needs a lower budget. |
| smf.terminationGracePeriodSeconds | int | `30` | accelleran/cn5g-smf#198: terminationGracePeriodSeconds of Deployment oai-smf, also SMF_TERMINATION_GRACE_SECONDS (1-1000000000). The seats use smf.activeActive.terminationGracePeriodSeconds instead. |
| smf.warmStandby.enabled | bool | `false` |  |
| smf.warmStandby.minReadySeconds | int | `40` |  |
| smf.warmStandby.readinessFailureThreshold | int | `2` |  |
| smf.warmStandby.switchMode | string | `"immediate"` | WS-F3 (HLD W-12): how the Services move to the holder label when warm standby is switched on. immediate: at this apply (entering from one instance, the old pod holds the lease without the label until the rollout stops it: no endpoint meanwhile, fc-ha 10 Dec SMF ~1.5 min). holderFirst: a pre-upgrade hook Job labels the single Ready pod firecell.io/lease=holder when no pod carries the label, so it serves until a standby takes the lease (templates/hooks/warm-standby-switch.yaml; image hooks.postFlight.apiImage, else the MySQL image). Needs hooks.enabled: with hooks.enabled false holderFirst acts as immediate. |
| smf.warmStandby.takeoverReadyGraceS | int | `0` | WS1-F1: seconds (0..30) a standby that was Ready and has just become the lease holder stays Ready, with its ready marker published, while the sidecar's check.sh still fails (fc-ha 12 Dec: the new holder dropped out of the endpoints for ~3 s right after takeover, so SBI calls to it failed). 0 (default): no grace, the sidecar renders as before. A holder without the marker is never kept Ready. |
| startupProbe.failureThreshold | int | `60` | Start-up budget of the core NF containers: the startup probe's failureThreshold, with periodSeconds 1, so seconds. The kubelet restarts an NF that is not up within it. Every NF gets at least this value; the SMF has its own default 120 (writer-lease wait, UDSF restore and NRF registration) and the UPF 180, used when larger. Whole seconds 1..3600. Above the Deployment's progressDeadlineSeconds (600 by default, 1200 for the SMF) a slow start is reported as a failed rollout before the budget ends. |
| startupProbe.nf | object | `{}` | Per-NF start-up budget (failureThreshold, in seconds at periodSeconds 1), which wins over failureThreshold and the NF's own default: keys amf, ausf, eir, nef, nrf, nssf, pcf, smf, udm, udr, udsf, upf (any other key is refused), for example {smf: 180}. |
| udm.command[0] | string | `"/openair-udm/bin/oai_udm"` |  |
| udm.command[1] | string | `"-c"` |  |
| udm.command[2] | string | `"/openair-udm/etc/config.yaml"` |  |
| udm.command[3] | string | `"-o"` |  |
| udm.configMountPath | string | `"/openair-udm/etc/config.yaml"` |  |
| udm.enabled | bool | `true` |  |
| udm.extraSuciProfiles | list | `[]` | More SUCI home network profiles, next to the one from coreConfig.udm.suci* (TS 33.501 Annex C.3). Each entry: `id` = the home network public key ID the UE sends (the UDM has no fallback when it matches no profile), `scheme` = 1 (Profile A, X25519) or 2 (Profile B, P-256), `key` = PKCS#8 PEM private key. Each key is stored in ConfigMap oai-udm-config as suci-<id>.pem (like suciKey) and mounted at /openair-udm/etc/suci-<id>.pem. Empty (default): only the single profile, as before. Example:   extraSuciProfiles:     - id: 11       scheme: 1       key: |         -----BEGIN PRIVATE KEY-----         ...         -----END PRIVATE KEY----- |
| udm.fcaps.datastore.file | string | `"cm.json"` |  |
| udm.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| udm.fcaps.datastore.size | string | `"128Mi"` |  |
| udm.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| udm.fcaps.enabled | bool | `true` |  |
| udm.fcaps.intentConfigMap.name | string | `"oai-udm-cm-intent"` |  |
| udm.fcaps.intentConfigMap.optional | bool | `true` |  |
| udm.fcaps.intentMode | string | `"configmap"` |  |
| udm.fcaps.mnsPort | int | `9091` |  |
| udm.fcaps.seedConfigPath | string | `"/openair-udm/etc/config.yaml"` |  |
| udm.image | string | `"cn5g-udm"` |  |
| udm.imageOverride | string | `""` |  |
| udm.imageTag | string | `""` |  |
| udm.ports[0].containerPort | int | `80` |  |
| udm.ports[0].name | string | `"sbi"` |  |
| udm.ports[0].protocol | string | `"TCP"` |  |
| udm.ports[1].containerPort | int | `8080` |  |
| udm.ports[1].name | string | `"http"` |  |
| udm.ports[1].protocol | string | `"TCP"` |  |
| udm.priorityClassName | string | `"firecell-prio-normal"` |  |
| udm.resources.limits.cpu | string | `"2000m"` |  |
| udm.resources.limits.memory | string | `"2Gi"` |  |
| udm.resources.requests.cpu | string | `"500m"` |  |
| udm.resources.requests.memory | string | `"512Mi"` |  |
| udm.suciKey | string | `""` |  |
| udr.command[0] | string | `"/openair-udr/bin/oai_udr"` |  |
| udr.command[1] | string | `"-c"` |  |
| udr.command[2] | string | `"/openair-udr/etc/config.yaml"` |  |
| udr.command[3] | string | `"-o"` |  |
| udr.configMountPath | string | `"/openair-udr/etc/config.yaml"` |  |
| udr.enabled | bool | `true` |  |
| udr.fcaps.datastore.file | string | `"cm.json"` |  |
| udr.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| udr.fcaps.datastore.size | string | `"128Mi"` |  |
| udr.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| udr.fcaps.enabled | bool | `true` |  |
| udr.fcaps.intentConfigMap.name | string | `"oai-udr-cm-intent"` |  |
| udr.fcaps.intentConfigMap.optional | bool | `true` |  |
| udr.fcaps.intentMode | string | `"configmap"` |  |
| udr.fcaps.mnsPort | int | `9091` |  |
| udr.fcaps.seedConfigPath | string | `"/openair-udr/etc/config.yaml"` |  |
| udr.image | string | `"cn5g-udr"` |  |
| udr.imageOverride | string | `""` |  |
| udr.imageTag | string | `""` |  |
| udr.ports[0].containerPort | int | `8080` |  |
| udr.ports[0].name | string | `"http"` |  |
| udr.ports[0].protocol | string | `"TCP"` |  |
| udr.priorityClassName | string | `"firecell-prio-crit"` |  |
| udr.resources.limits.cpu | string | `"2000m"` |  |
| udr.resources.limits.memory | string | `"2Gi"` |  |
| udr.resources.requests.cpu | string | `"500m"` |  |
| udr.resources.requests.memory | string | `"512Mi"` |  |
| udr.waitForMysql | bool | `true` |  |
| udsf.casAllowed | bool | `false` | AD-201: UDSF_CAS_ALLOWED on every UDSF replica, so the replica takes part in the UDSF cas-on mode (the A-A seat leases, fences and owner rules need it). Forced on with amf.activeActive.enabled or n2front.enabled. It does not switch the mode on: that is the one-time command `udsf mode cas-on` with `--replicas N` (README §3.7). |
| udsf.casOnConfirmed | bool | `false` | NRF-7: the operator's statement that the UDSF store is already in mode cas-on (`udsf mode cas-on` was run, or udsf.casOnJob ran in an earlier release). Required (true) when the NRF runs activeActive with nrf.activeActive.storeCas enforced: the render fails without it, because the NRF replicas stop after about 11 s on a cas-off store and the cas-on Job, a post-install/post-upgrade hook, cannot run before them in the same release. The mode lives in the UDSF Redis: after a store cut-over that starts empty (for example the move to udsf.redis.layout statefulset) the store is cas-off again, so run cas-on again before keeping this true. Not read otherwise. |
| udsf.casOnJob | object | `{"enabled":false,"replicas":1}` | force. Off by default: the mode stays the one-time manual command (README §3.7). The Job re-runs on every upgrade while enabled; that is safe (cas-on on cas-on re-runs the checks, no flip) but not during a `udsf migrate` run. |
| udsf.enabled | bool | `true` |  |
| udsf.fcaps.datastore.file | string | `"cm.json"` |  |
| udsf.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| udsf.fcaps.datastore.size | string | `"128Mi"` |  |
| udsf.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| udsf.fcaps.enabled | bool | `false` |  |
| udsf.fcaps.intentConfigMap.name | string | `"oai-udsf-cm-intent"` |  |
| udsf.fcaps.intentConfigMap.optional | bool | `true` |  |
| udsf.fcaps.intentMode | string | `"configmap"` |  |
| udsf.fcaps.mnsPort | int | `9091` |  |
| udsf.healthPath | string | `"/nudsf-data-mgmt/v1/healthz"` |  |
| udsf.host | string | `"oai-udsf"` |  |
| udsf.image | string | `"cn5g-udsf"` |  |
| udsf.imageOverride | string | `""` |  |
| udsf.imageTag | string | `""` |  |
| udsf.priorityClassName | string | `""` |  |
| udsf.redis.appendfsync | string | `"always"` |  |
| udsf.redis.auth.existingSecret | string | `""` |  |
| udsf.redis.auth.passwordKey | string | `"password"` |  |
| udsf.redis.durability | string | `"a"` |  |
| udsf.redis.external.host | string | `""` |  |
| udsf.redis.failover | bool | `false` |  |
| udsf.redis.image | string | `"redis:7-alpine"` |  |
| udsf.redis.imageOverride | string | `""` |  |
| udsf.redis.instances | int | `1` |  |
| udsf.redis.layout | string | `"standalone"` |  |
| udsf.redis.mode | string | `"standalone"` |  |
| udsf.redis.persistence.appendfsync | string | `"always"` |  |
| udsf.redis.persistence.enabled | bool | `false` |  |
| udsf.redis.persistence.size | string | `"1Gi"` |  |
| udsf.redis.persistence.storageClassName | string | `""` |  |
| udsf.redis.port | int | `6379` |  |
| udsf.redis.priorityClassName | string | `""` |  |
| udsf.redis.resources.limits.cpu | string | `"500m"` |  |
| udsf.redis.resources.limits.memory | string | `"256Mi"` |  |
| udsf.redis.resources.requests.cpu | string | `"50m"` |  |
| udsf.redis.resources.requests.memory | string | `"64Mi"` |  |
| udsf.redis.sentinel.adoptionGraceMs | int | `4500` |  |
| udsf.redis.sentinel.instances | list | `[]` |  |
| udsf.redis.sentinel.masterName | string | `"udsf"` |  |
| udsf.redis.sentinel.nfWideDurable | bool | `true` |  |
| udsf.redis.sentinel.sendBasedRenewSchedule | bool | `false` |  |
| udsf.redis.sentinel.sentinels | list | `[]` |  |
| udsf.redis.sentinel.sidecar.checkInterval | string | `"500ms"` |  |
| udsf.redis.sentinel.sidecar.image | string | `"haproxy:3.2.28-alpine"` |  |
| udsf.redis.sentinel.sidecar.maxconn | int | `1024` |  |
| udsf.redis.sentinel.sidecar.monitorPort | int | `8405` |  |
| udsf.redis.sentinel.sidecar.readinessProbe.failureThreshold | int | `5` |  |
| udsf.redis.sentinel.sidecar.readinessProbe.periodSeconds | int | `2` |  |
| udsf.redis.sentinel.sidecar.readinessProbe.timeoutSeconds | int | `1` |  |
| udsf.redis.sentinel.sidecar.resources.limits.cpu | string | `"200m"` |  |
| udsf.redis.sentinel.sidecar.resources.limits.memory | string | `"128Mi"` |  |
| udsf.redis.sentinel.sidecar.resources.requests.cpu | string | `"10m"` |  |
| udsf.redis.sentinel.sidecar.resources.requests.memory | string | `"32Mi"` |  |
| udsf.redis.sentinel.sidecar.timeouts.check | string | `"300ms"` |  |
| udsf.redis.sentinel.sidecar.timeouts.connect | string | `"1s"` |  |
| udsf.redis.sentinel.sidecar.timeouts.idle | string | `"10m"` |  |
| udsf.redis.sentinel.waitMs | int | `200` |  |
| udsf.redis.sentinel.writeFenceAcknowledged | bool | `false` |  |
| udsf.redis.statefulset.clusterDomain | string | `"cluster.local"` |  |
| udsf.redis.statefulset.image | string | `"valkey/valkey:9.1.4-alpine@sha256:56729e68bdda139cbd3f6a2538683dc3523325fc5711ea1a379938f1b37893f0"` |  |
| udsf.redis.statefulset.imagePullSecrets | list | `[]` |  |
| udsf.redis.statefulset.resources.haAgent.cpu | string | `"500m"` |  |
| udsf.redis.statefulset.resources.haAgent.memory | string | `"320Mi"` |  |
| udsf.redis.statefulset.resources.redis.cpu | string | `"1500m"` |  |
| udsf.redis.statefulset.resources.redis.memory | string | `"768Mi"` |  |
| udsf.redis.statefulset.resources.sentinel.cpu | string | `"200m"` |  |
| udsf.redis.statefulset.resources.sentinel.memory | string | `"64Mi"` |  |
| udsf.redis.templateRevision | int | `1` |  |
| udsf.resources.limits.cpu | string | `"1000m"` |  |
| udsf.resources.limits.memory | string | `"512Mi"` |  |
| udsf.resources.requests.cpu | string | `"100m"` |  |
| udsf.resources.requests.memory | string | `"128Mi"` |  |
| udsf.sbiPort | int | `8080` |  |
| udsf.serviceName | string | `"oai-udsf"` |  |
| upf.autoCreateN3Macvlan | bool | `false` |  |
| upf.configSchema | string | `"mr97"` |  |
| upf.datapathInit.n6GatewayArpIntervalSec | int | `5` |  |
| upf.datapathInit.n6GatewayArpRetries | int | `60` |  |
| upf.datapathInit.n6GatewayNdRetries | int | `12` |  |
| upf.deleteSessionsOnSmfRestart | string | `""` |  |
| upf.dnsSearchDomains[0] | string | `"firecell-core.svc.cluster.local"` |  |
| upf.dnsSearchDomains[1] | string | `"svc.cluster.local"` |  |
| upf.dnsSearchDomains[2] | string | `"cluster.local"` |  |
| upf.dnsServers[0] | string | `"10.152.183.10"` |  |
| upf.enableBpfDatapath | bool | `true` |  |
| upf.enableFramedRouting | bool | `false` |  |
| upf.enableSnat | bool | `true` |  |
| upf.enabled | bool | `true` |  |
| upf.ethDlBroadcastEnabled | bool | `true` |  |
| upf.ethDlFloodMaxCopies | int | `50` |  |
| upf.fcaps.datastore.file | string | `"cm.json"` |  |
| upf.fcaps.datastore.mountPath | string | `"/var/lib/firecell/cm"` |  |
| upf.fcaps.datastore.size | string | `"128Mi"` |  |
| upf.fcaps.datastore.storageClassName | string | `"local-path"` |  |
| upf.fcaps.enabled | bool | `true` |  |
| upf.fcaps.intentConfigMap.name | string | `"oai-upf-cm-intent"` |  |
| upf.fcaps.intentConfigMap.optional | bool | `true` |  |
| upf.fcaps.intentMode | string | `"configmap"` |  |
| upf.fcaps.measPeriodSec | int | `5` |  |
| upf.fcaps.mnsPort | int | `9091` |  |
| upf.fcaps.notifyIntervalSec | int | `5` |  |
| upf.fcaps.seedConfigPath | string | `"/openair-upf/etc/config.yaml"` |  |
| upf.gtpuErrorIndicationRestartHoldoffS | string | `""` |  |
| upf.ha.agent.args | list | `[]` |  |
| upf.ha.agent.command | list | `[]` |  |
| upf.ha.agent.config.garpMs[0] | int | `0` |  |
| upf.ha.agent.config.garpMs[1] | int | `50` |  |
| upf.ha.agent.config.garpMs[2] | int | `200` |  |
| upf.ha.agent.config.n4SwitchHoldMs | int | `10000` |  |
| upf.ha.agent.config.probePeriodMs | int | `50` |  |
| upf.ha.agent.config.tLeaseMs | int | `150` |  |
| upf.ha.agent.config.tPeerOnlyMaxMs | int | `5000` |  |
| upf.ha.agent.config.tReqMs | int | `150` |  |
| upf.ha.agent.config.upfDeadFenceMs | int | `2000` |  |
| upf.ha.agent.image | string | `""` |  |
| upf.ha.agent.imagePullPolicy | string | `""` |  |
| upf.ha.agent.liveness.enabled | bool | `true` |  |
| upf.ha.agent.liveness.failureThreshold | int | `3` |  |
| upf.ha.agent.liveness.maxAgeSeconds | int | `10` |  |
| upf.ha.agent.liveness.periodSeconds | int | `2` |  |
| upf.ha.agent.probeTimeoutSeconds | int | `3` |  |
| upf.ha.agent.resources.limits.memory | string | `"256Mi"` |  |
| upf.ha.agent.resources.requests.cpu | string | `"100m"` |  |
| upf.ha.agent.resources.requests.memory | string | `"64Mi"` |  |
| upf.ha.agent.startupWaitSeconds | int | `120` |  |
| upf.ha.agent.stateHostPath | string | `"/var/lib/firecell/upf-ha"` |  |
| upf.ha.allowPairRestart | bool | `false` |  |
| upf.ha.antiAffinity | string | `"group"` |  |
| upf.ha.clusterDomain | string | `"cluster.local"` |  |
| upf.ha.liveFingerprints | object | `{}` |  |
| upf.ha.podCidr | string | `"10.42.0.0/16"` |  |
| upf.ha.serviceCidr | string | `"10.43.0.0/16"` |  |
| upf.ha.smf.mirrorHbIntervalMs | int | `250` |  |
| upf.ha.smf.roleReportWaitMs | int | `1000` |  |
| upf.ha.smf.standbyWriteTimeoutMs | int | `300` |  |
| upf.ha.strategy | string | `"none"` |  |
| upf.ha.upf.mirrorLeaseMs | int | `1000` |  |
| upf.ha.upf.n4Hb.intervalMs | int | `1000` |  |
| upf.ha.upf.n4Hb.misses | int | `3` |  |
| upf.ha.upf.n4Hb.timeoutMs | int | `500` |  |
| upf.ha.upf.smfSilenceHoldS | int | `300` |  |
| upf.ha.upf.smfUnreachableHoldS | string | `""` |  |
| upf.ha.upf.takeoverTeid | string | `"shared"` |  |
| upf.ha.witness | list | `[]` |  |
| upf.ha.witnessApi.certificates.caDuration | string | `"87600h"` |  |
| upf.ha.witnessApi.certificates.caRenewBefore | string | `"720h"` |  |
| upf.ha.witnessApi.certificates.duration | string | `"24h"` |  |
| upf.ha.witnessApi.certificates.issuerRef.kind | string | `"Issuer"` |  |
| upf.ha.witnessApi.certificates.issuerRef.name | string | `""` |  |
| upf.ha.witnessApi.certificates.renewBefore | string | `"12h"` |  |
| upf.ha.witnessApi.clientIdentity | string | `""` |  |
| upf.ha.witnessApi.enabled | bool | `false` |  |
| upf.ha.witnessApi.identityScope | string | `"set"` |  |
| upf.ha.witnessApi.keySecret | string | `""` |  |
| upf.ha.witnessApi.port | int | `7791` |  |
| upf.ha.witnessApi.requestTimeoutMs | int | `1000` |  |
| upf.ha.witnessApi.serverName | string | `""` |  |
| upf.ha.witnessApi.tlsReader.enabled | bool | `true` |  |
| upf.ha.witnessApi.witnessPublicKeysConfigMap | string | `""` |  |
| upf.hostNetwork | bool | `true` |  |
| upf.hostPfcpIP | string | `""` |  |
| upf.hostPfcpMacvlan | string | `""` |  |
| upf.injectCiliumPodRoute | bool | `true` |  |
| upf.instances | list | `[]` |  |
| upf.multus.enableBpfDatapath | bool | `false` |  |
| upf.multus.enabled | bool | `false` |  |
| upf.multus.n3.arpWarmIPs | list | `[]` |  |
| upf.multus.n3.cniType | string | `"macvlan"` |  |
| upf.multus.n3.ip | string | `""` |  |
| upf.multus.n3.masterInterface | string | `""` |  |
| upf.multus.n3.mode | string | `"bridge"` |  |
| upf.multus.n3.nadName | string | `"upf-n3-net"` |  |
| upf.multus.n3.subnetPrefix | int | `24` |  |
| upf.multus.n6.cniType | string | `"macvlan"` |  |
| upf.multus.n6.ip | string | `""` |  |
| upf.multus.n6.masterInterface | string | `""` |  |
| upf.multus.n6.mode | string | `"bridge"` |  |
| upf.multus.n6.nadName | string | `"upf-n6-net"` |  |
| upf.multus.n6.subnetPrefix | int | `24` |  |
| upf.multus.rpsCpus | string | `""` |  |
| upf.n3IP | string | `"198.51.100.101"` |  |
| upf.n3Interface | string | `"eth1"` |  |
| upf.n4Interface | string | `"eth0"` |  |
| upf.n6Cidr | string | `""` |  |
| upf.n6Interface | string | `""` |  |
| upf.n6Ipv6Cidr | string | `""` |  |
| upf.n9Interface | string | `""` |  |
| upf.oaiEnableEthPdu | bool | `false` |  |
| upf.oaiHostNet.smfN4Interface | string | `""` |  |
| upf.oaiHostNet.stubInterface | string | `""` |  |
| upf.oaiImage | string | `"cn5g-upf"` |  |
| upf.oaiImageOverride | string | `""` |  |
| upf.oaiImageTag | string | `""` |  |
| upf.pfcpHost | string | `""` |  |
| upf.pfcpNodeIdFqdn | string | `""` |  |
| upf.pfcpNodeIdFqdnAuto | bool | `true` |  |
| upf.priorityClassName | string | `""` |  |
| upf.privileged | bool | `true` |  |
| upf.remoteN6Gw | string | `""` |  |
| upf.remoteN6GwIpv6 | string | `""` |  |
| upf.resources.limits.cpu | string | `"1000m"` |  |
| upf.resources.limits.memory | string | `"1Gi"` |  |
| upf.resources.requests.cpu | string | `"200m"` |  |
| upf.resources.requests.memory | string | `"512Mi"` |  |
| upf.sbiInterface | string | `""` |  |
| upf.serviceType | string | `"LoadBalancer"` |  |
| upf.xdpAttachMode | string | `"auto"` |  |

### 4.1 Multiple hostNetwork UPFs (`upf.instances[]`)
With `upf.hostNetwork: true`, each entry of `upf.instances[]` renders its own UPF: Deployment and Service `oai-upf<suffix>`, ConfigMap `firecell-oai-upf<suffix>-hostnet`, and one entry in the SMF `upf_pool` and `upfs` (unless `inSmfPool: false`). An instance key that is not set falls back to the `upf.*` key of the same name. With `upf.instances` empty the chart renders the single UPF, as before.

- **Placement:** `nodeSelector`, `tolerations` and `affinity` of an instance replace `upf.nodeSelector` / `upf.tolerations` / `upf.affinity`, which fall back to `global.nodeSelector` / `global.tolerations`. This puts each UPF on its own node, for example a central and an edge site.
- **N9 and framed routing (hostNetwork):** `n9: {enabled, peers, failover}` renders the UPF keys `nfs.upf.n9.enabled`, `nfs.upf.n9.peers[].addr4` and `nfs.upf.n9.failover.{enable_fast_path, require_fallback_far, ulcl_force_local_on_gap}` (failover keys only when set, `failover.enableFastPath` etc. in the values). `peers` lists the GTP-U addresses of the peer UPFs: a FAR whose outer header creation address is one of them leaves on N9, any other on local N6. With `n9.enabled: true` the UPF needs N9 on its own netdev with its own IPv4 address (`n9Interface`); the render fails when the N9 interface is the N3, N6, N4 or SBI one. The chart does not create the N9 netdev. `enableFramedRouting` overrides `upf.enableFramedRouting` for one instance. Without these keys the UPF config is unchanged.
- **SMF view of the UPF (`smfUpfInfo`, `pfcpHost`):** the SMF `upf_pool[].host` and `upfs[].host` are `pfcpHost`, else `hostPfcpIP`. `smfUpfInfo` is written verbatim as that UPF's `upfs[].upf_info` (TS 29.510 `UpfInfo`, camelCase) and replaces the `sNssaiUpfInfoList` built from `dnns`/`nssai`. UL CL needs it: the SMF builds its UPF graph from `interfaceUpfInfoList` (N3/N6/N9 items with `networkInstance`) and `dnaiNwInstanceList`, and the UPF's NRF profile carries neither. The SMF matches an N9 item to its peer by the peer's `upfs[].host` (in `endpointFqdn` or `ipv4EndpointAddresses`), so `smfUpfInfo` requires `pfcpHost` or `hostPfcpIP`; the render fails otherwise.
- **FCAPS per instance:** `fcaps: {enabled}` replaces `upf.fcaps.enabled` for one instance (MnS environment, container and Service port `mns`, intent ConfigMap mount); the other `upf.fcaps` settings stay UPF-wide. An instance with a suffix mounts the intent ConfigMap `oai-upf<suffix>-cm-intent`, its Deployment name plus `-cm-intent`, so its NMS network element needs `instance_name` `oai-upf<suffix>`. An instance with suffix `""` uses `upf.fcaps.intentConfigMap.name`. Per-instance FCAPS is not supported with `upf.fcaps.intentMode: pvc` (the render fails).
- **Health port:** the healthz sidecar listens on `healthPort`, by default 9090 plus the list index, skipping 9091 (the MnS port): 9090, 9092, 9093, and so on. With hostNetwork, two instances that can run on one node need different health ports (the defaults differ) and distinct `mnsInterface` values; the render refuses a collision when it knows both can run on one node. **Upgrade:** an instance at index 1 or higher without `healthPort` moves up by one (9091 to 9092, 9092 to 9093, ...), so its pod rolls once; set `healthPort` to keep the old port. Check that no other instance sets an explicit `healthPort` equal to the new default (for example index 1 now on 9092 and index 2 with `healthPort: 9092`): the render refuses that only when it knows both can run on one node. In a UPF HA group (`ha.mode`) the moved port changes the pod template of every pod of the group, and `ha.pin` does not hold it (it is the chart's own pod template), so the HA rollout guard refuses the upgrade: set `healthPort` to the old value (9090 plus the index) to keep the pods as they are, or upgrade with `upf.ha.allowPairRestart: true` in a maintenance window. Instances on one node roll independently (Recreate), so for a moment an instance's new port can still be held by the next instance's old pod; its healthz sidecar then restarts until that pod has rolled. An explicit `healthPort` avoids that too.
- **Hooks on several nodes:** the hostNetwork hook Jobs run on one node (`upf.nodeSelector`). The post-flight datapath Job checks every instance's N3 IP, PFCP macvlan and N6 policy-routing table on that node, so it fails for instances placed on other nodes: set `hooks.postFlight.verifyUpfDatapath: false` (default true) to skip those per-instance checks. The PFCP/GTP-U socket check stays and needs a UPF on the Job's node. On `helm uninstall` the post-delete Job deletes an instance's N3 interface when it is a macvlan or is named `upf-n3`, also with `autoCreateN3Macvlan: false`. With `hooks.postDelete.deleteHostN3Macvlan: false` (default true) it deletes it only when `autoCreateN3Macvlan` is true, so N3 macvlans the host provisions survive an uninstall.
- **NRF registration (hostNetwork):** `registerNf` (`"yes"`/`"no"`) overrides `coreConfig.registerNf` in that instance's UPF config (`register_nf.general`). A registered UPF is named in the SMF by its NRF profile's `fqdn`, else its last `ipv4Addresses` (cn5g-upf sends the address of its N4 interface). When that is not the instance's `upfs[].host` (`pfcpHost` / `hostPfcpIP`), the SMF adds a second UPF entry carrying only the NRF profile's `upf_info`, without interfaces or DNAIs. A UL CL instance (`smfUpfInfo`) must therefore not register (`registerNf: "no"`), or must register with an N4 address (or `fqdn`) equal to `pfcpHost`.

**Per-NF log level (all NFs, not only the UPF):** `coreConfig.logLevelPerNf` (a map, e.g. `{smf: debug}`) adds `log_level.<nf>` next to `log_level.general` in the shared NF config; the OAI NFs take their own key over `general`. Keys: `amf`, `ausf`, `nrf`, `pcf`, `smf`, `udm`, `udr`, `upf` (each hostNetwork UPF config gets the `upf` key only; the NSSF has `nssf.config.logLevel`). Levels: `debug`, `info`, `warning`, `error`, `off`. Use it instead of `coreConfig.logLevel: debug`, which dumps key material from every NF.

### 4.2 Pod placement (`nodeSelector`, `tolerations`, `affinity`, `topologySpreadConstraints`)
Every NF Deployment and the MySQL StatefulSet (not the UPF, not the hook Jobs) takes these four pod spec keys from the first block that has the key: its own block (`<nf>.*`; `udsf.redis.*`, `mysql.*`, `fcAcsAgent.*`, `extDn.*`; for the Kamailio IMS pods `ims.pcscf.*`, `ims.icscf.*`, `ims.scscf.*`, `ims.cxGateway.*`, `ims.rxN5Iwf.*`, `ims.pcscf.alternative.*`), then `ims.*` (Kamailio IMS pods only), then `global.*`. Nothing is rendered when no block has the key, so value sets without these keys render as before.

- **Opt out of a global value:** a key that is present but empty (`{}` or `[]`) counts as set. Example: `udsf.redis.tolerations: []` keeps the UDSF Redis out of `global.tolerations`. A key set to `null` counts as not set.
- **No merging:** `affinity` and `topologySpreadConstraints` are copied as written; an NF's `affinity` replaces `global.affinity`. Helm itself merges maps across `-f` files, so a `global.nodeSelector` key from one file stays when a later file adds another key.
- **Spread label:** every core NF pod carries `firecell.io/role: core-nf` (MySQL and the UDSF Redis do not). Use it as the `labelSelector` of a spread constraint over all core NFs; with one replica per NF a constraint that selects only the NF's own `app` label does nothing.
- **UPF:** unchanged. `upf.instances[].*`, then `upf.*`; `nodeSelector` and `tolerations` then fall back to `global.*`, `affinity` does not, and an empty value counts as not set (section 4.1).
- **Example:** `examples/values-fcha-round2.yaml` places a two-core-node site with a witness node (the fc-ha lab): core NFs on nodes labelled `firecell.io/core=true`, 60 s eviction tolerations, data stores and IMS pinned to `site=central`, AMF/SMF/UDSF preferred on central, the other NFs preferred on edge. A required anti-affinity between UPFs goes on each `upf.instances[]` entry, not on `upf.affinity`: the hook Jobs read `upf.affinity` and must run next to a UPF. One replica per NF: it is not active-active, and the file lists what a node loss still takes down.

### 4.3 UPF HA (`upf.instances[].ha`, `upf.ha`) and W-3 Witness API
When any `upf.instances[]` entry sets `ha.mode` (`pair`, `takeover`, or `single`), the chart renders the UPF HA deployment model (requires `upf.hostNetwork: true`, `upf.serviceType` other than `LoadBalancer`, Kubernetes ≥ 1.29 for native sidecars, and host macvlans in `lease` mode via `galaxy` `host_macvlans` on every candidate node):
- **Modes:** `pair` pairs two `upf.instances[]` items with the same `ha.pairId` (`member: 0` and `1`, pinned to `nodes[0]` and `nodes[1]` with hard anti-affinity); `takeover` renders a second Deployment `oai-upf<suffix>-takeover` on `nodes[1]` gated by witness grant epoch; `single` runs one Deployment on `nodes[0]` under a single-member lease.
- **Native `ha-agent` sidecar:** runs as a native sidecar (`initContainers` with `restartPolicy: Always`, UID 0, `NET_ADMIN`/`NET_RAW`, read-only root filesystem, no CPU limit allowed). Keeps persistent counter/relocated state under `upf.ha.agent.stateHostPath/<instance>`, uses `CLOCK_BOOTTIME` `/run/upf-ha/agent.alive` for liveness (`upf.ha.agent.liveness`) and `/run/upf-ha/agent.ready` for startup, and manages `vips` (`n3`, `n6`, optional `n9`, plus `n4` in `takeover` mode; `n4` must stay empty in `pair` mode and must never match `n3`/`n9` VIPs). Every HA item requires `ha.probe`.
- **Keys and rollover guard:** per-link HMAC secrets (`linkSecrets`) and member/witness public keys (`publicKeys`) secure witness/peer exchanges. Each HA Deployment carries a `firecell.io/upf-ha-pod-template` digest; upgrades that would restart all members of a pair/takeover group at once are refused unless `upf.ha.allowPairRestart: true` or upgraded in two releases with `ha.pin` (without cluster access, supply `upf.ha.liveFingerprints`). Do not use `helm rollback` across HA group template changes; recover with a forward upgrade using `ha.pin`.
- **W-3 SMF Witness API (`upf.ha.witnessApi`, off by default):** when enabled with a UPF HA pair, renders `smf.upf_ha.witness_api` in the SMF config, issues short-lived mTLS 1.3 certificates (`smf-witness-client` and `upf-witness-server`, 24 h / `renewBefore` 12 h, ECDSA P-256) via `cert-manager` from a dedicated witness CA (or `certificates.issuerRef`), mounts the TLS Secret, `keySecret`, and `witnessPublicKeysConfigMap` as whole directories into the SMF pods, and creates ServiceAccount `upf-witness-tls-reader` + Role (get `Secret/upf-witness-server-tls` only) for the host-side `galaxy` `upf_witness` TLS sync timer. Requires NTP synchronization on SMF nodes and the witness host.

### 4.4 Pod DNS config and PriorityClasses
- **`global.podDnsConfig` / `<nf>.podDnsConfig`:** optional custom `dnsConfig` (for example tighter `ndots`/`timeout`/`attempts`) applied to core NF Deployments/StatefulSets and `n2front`.
- **`priorityClasses`:** creates `firecell-prio-crit` and `firecell-prio-high` (`priorityClasses.corePreemptionPolicy`, default `Never`), plus optional `udsf.priorityClassName` and `udsf.redis.priorityClassName` (suggested `firecell-prio-crit` on HA sites).

## 5. Maintenance & Troubleshooting
- **Check Release Status:**
  ```bash
  helm status firecell-core -n firecell-core
  ```
- **Inspect Verification Hook Logs:**
  ```bash
  kubectl logs -n firecell-core job/firecell-core-postflight-verify -f
  ```
- **Inspect NF Health Endpoints:**
  All OAI NFs expose HTTP health probes on `8080` (or `80`) via internal sidecars.
- **Manual Rollback:**
  If needed, roll back to a specific revision manually:
  ```bash
  helm rollback firecell-core <REVISION> -n firecell-core
  ```

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.11.0](https://github.com/norwoodj/helm-docs/releases/v1.11.0)
