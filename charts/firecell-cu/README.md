# firecell-cu

![Version: 0.2.1](https://img.shields.io/badge/Version-0.2.1-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 0.1.0](https://img.shields.io/badge/AppVersion-0.1.0-informational?style=flat-square)

Firecell RAN on Ocudu - O-CU-CP and O-CU-UP with the F1/E1 Service DUs (firecell-du) attach to

## 1. Architectural Role
Deploys the central unit of the Ocudu split gNB: O-CU-CP (`ocucp`) and O-CU-UP (`ocuup`).
DUs are separate [`firecell-du`](../firecell-du) releases, one per DU, that attach to the
CU-CP over F1 through the headless Service `cuCpService.name`.

### 1.1 Components
| Component | Objects | Notes |
|-----------|---------|-------|
| CU-CP | Deployment/ConfigMap `cu-cp`, headless Service `cu-cp` (SCTP F1-C 38472, E1 38462) | N2 towards `amf.addr` |
| CU-UP | Deployment/ConfigMap `cu-up`, NAD `cu-up-n3` | N3 on a macvlan when `cuUp.n3.enabled` |

## 2. Install
```bash
helm install --repo https://accelleran.github.io/helm-charts ran-cu firecell-cu -n oran -f common.yaml -f cu.yaml
helm install --repo https://accelleran.github.io/helm-charts du     firecell-du -n oran -f common.yaml -f du.yaml
helm install --repo https://accelleran.github.io/helm-charts du-2   firecell-du -n oran -f common.yaml -f du-2.yaml
```

From a checkout of this repository, use the chart paths instead: `helm install ran-cu ./charts/firecell-cu ...`.

`common.yaml` holds what the CU and every DU must agree on: `global.image` and `gnb.*`
(gNB-ID, PLMN, TAC, slices). DUs in the same namespace find the CU-CP at
`cu-cp.<namespace>.svc.cluster.local` without further configuration.
Any Ocudu YAML key can be added through `cuCp.extraConfig` and `cuUp.extraConfig`.

### 2.1 NMS Access
With `nms.rbac` (the default), the release grants ServiceAccounts `nms` and `nms-control-plane` of the [`firecell-nms`](../firecell-nms) release in `nms.namespace` what the NMS needs here:

- RoleBinding `<release>-nms` to the firecell-nms chart's ClusterRole `nms-ran-<nms namespace>`: reads of pods and their logs, ConfigMaps, events, and Deployments, ReplicaSets, StatefulSets and DaemonSets.
- Role and RoleBinding `<release>-nms-lifecycle`: get, patch and update on `deployments` and `deployments/scale` for `cu-cp` and `cu-up`, so the NMS can restart, stop and start them.

The NMS and the CU can be installed in either order: the bindings grant nothing until the NMS's ServiceAccount and ClusterRole exist.

Every install and upgrade also writes ConfigMap `<release>-release-info` (label `firecell.io/release-info: "true"`) in the release namespace, for the NMS support bundles and drift checks, since the NMS reads no Helm release Secret. `release.json` holds the release, namespace, chart (`<name>-<version>`), appVersion, revision, render time (`renderedAt`, UTC), a SHA-256 digest of the values without the passwords (`valuesDigest`) and the image of every container the chart renders (`images`, keyed `<workload>/<container>`, taken from the rendered pods themselves). `history.json` keeps up to 20 earlier `release.json` records, newest first, read back from the live ConfigMap with `lookup`; it starts empty after `helm template` or a client-side dry run. Neither holds any values content or anything from a Secret. `helm rollback` reapplies the stored manifest of the target revision, so the record and its history roll back with it.

### 2.2 O1 NETCONF Login
With `cuCp.o1.enabled` and `cuUp.o1.enabled`, the CU-CP and the CU-UP each take their NETCONF login from a Secret, mounted read-only at `/etc/ocudu/o1-netconf`. This needs a ran image newer than 0.2.0; 0.2.0 ignores the values under `o1.netconf`. The values below are the CU-CP's; the CU-UP has the same under `cuUp.o1.netconf`, with Secret `cu-up-o1-netconf`. Both can name the same Secret.

| Setup | Values | Login |
|-------|--------|-------|
| The NMS's key (recommended) | `cuCp.o1.netconf.existingSecret: <secret>`, a Secret with key `authorized_keys` | Only the NMS's key; the element takes no password |
| A password, for an NMS without a key | `cuCp.o1.netconf.existingSecret: <secret>`, a Secret with keys `password` and, for a user other than `netconf`, `username` | That user and password |
| Chart-made Secret | `cuCp.o1.netconf.authorizedKeys` (or `cuCp.o1.netconf.password`), optional `cuCp.o1.netconf.username` | As above, from Secret `cu-cp-o1-netconf` |
| None (default) | nothing | NETCONF stays off, with an ERROR in the log of the element, and the NMS shows it as unreachable |
| Lab | `cuCp.o1.netconf.requireSecret: false` and no Secret | The image's lab login; not for a site |

The [`firecell-nms`](../firecell-nms) chart makes the NMS's key and publishes its public half. One Secret per RAN namespace is enough for all its elements:

```sh
pub="$(kubectl -n firecell-nms get configmap nms-o1-netconf-public-key -o jsonpath='{.data.authorized_keys}')"
kubectl -n <namespace> create secret generic o1-netconf --from-literal=authorized_keys="$pub"
```

- **The NMS side.** With `authorized_keys`, the NMS must have the matching private key (`backend.o1.netconf.key` of firecell-nms), otherwise it cannot log in. For a password, set `backend.o1.netconf.key.source: none` there and name a Secret with the same `username` and `password` in `backend.o1.netconf.existingSecret`. With keys and a password in one Secret, only the keys count.
- **Upgrading from chart 0.2.1 or older.** Follow the order in section 4 of the firecell-nms README: first `requireSecret: false` without a Secret, and the Secret after the NMS is upgraded. In that second step set `requireSecret: true` as well: `helm upgrade --reuse-values` keeps the earlier `false`, which the chart refuses next to a Secret.
- **Changing or losing the Secret.** An element reads the Secret at start only: restart it after changing an `existingSecret` (its cells are down while it restarts). A chart-made Secret rolls the pod by itself. A deleted Secret does not stop the pod or the radio; after the next start NETCONF stays off until the Secret is back and the element has restarted.
- **Chart-made password.** `password` also stays in the Helm release record and in your values files. Prefer a key or an `existingSecret`; otherwise use a long random value. With a tool that applies `helm template` output, use an `existingSecret`: with a chart-made password the element restarts at every apply.
- **Listen address.** NETCONF listens on the pod IP, so it is not open on the Multus interfaces, where a NetworkPolicy does not apply. The NMS reaches it through the Service. `kubectl port-forward` to port 830 does not work, because it connects to localhost in the pod. On a dual-stack cluster the pod IP is the one of the cluster's primary address family, so the NMS must use that family. `cuCp.o1.netconf.listenAddress` sets another address.
- **Access control and host key.** `cuCp.o1.netconf.group` is the access control group of the Secret's user (default `operator`), and `cuCp.o1.netconf.nacm` switches access control. `cuCp.o1.netconf.keepRsaHostKey` keeps the RSA host key of an older image while the NMS cannot take the new one yet; not for new elements.
- **O1 state and nodes.** The NETCONF host key and the O1 overlay are in a host directory (`cuCp.o1.statePath`, `cuUp.o1.statePath`) on the pod's node. Pin each element to one node (`nodeSelector` with `kubernetes.io/hostname`), or give each its own PersistentVolumeClaim (`cuCp.o1.stateClaim`, `cuUp.o1.stateClaim`), which must exist before the install. Without either, a move to another node gives the element a new host key, which must be accepted in the NMS, and loses its O1 overlay. The install notes warn about it.
- **From `statePath` to `stateClaim`.** The claim starts empty: copy the files of the host directory into it first, or accept a new host key and the loss of the O1 overlay. Then delete the host directory on the node, because it holds the private host key.
- **Chart rollback with the newer image** (`helm rollback` to 0.2.1). That chart mounts no Secret, so NETCONF stays off until this chart is back. It does not know `stateClaim` either: the element uses its host directory again, with the host key and the O1 overlay that are there. An element that had `keepRsaHostKey` then uses its own ECDSA key. Accept a changed host key in the NMS.
- **Image rollback to 0.2.0 or older.** Set `cuCp.o1.enabled: false` and `cuUp.o1.enabled: false` first, and switch O1 on again with the newer image: the older image does not apply the Secret, the access control or the listen address.

### 2.3 Upgrading
- **O1 NETCONF login.** With O1 on and a ran image newer than 0.2.0, NETCONF needs a Secret. The order for the NMS, CU and DU charts is in section 4 of the firecell-nms README; the values are in section 2.2 here.
- **Handover from measurement reports is on** (`cuCp.mobility.triggerHandoverFromMeasurements`, default `true`; ocudu's own default is `false`). An install that relied on ocudu's default hands UEs over after the upgrade once neighbour cells are configured. Set the key to `false` to keep the old behaviour. A value written over O1 (`mobility/trigger-handover-from-measurements`, for example from nms-cm) stays in the O1 overlay and wins over the chart value.

## 3. Node prerequisites
- Multus with the macvlan and static IPAM plugins when `cuUp.n3.enabled`.
- SCTP enabled in the cluster (F1-C, E1, N2).

## 4. Configuration Parameters

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| amf.addr | string | `"oai-amf-n2.firecell-core.svc.cluster.local"` | AMF N2 address. With firecell-core this is the headless oai-amf-n2 Service. |
| amf.port | int | `38412` | AMF NGAP SCTP port. |
| amf.procedureTimeoutMs | int | `15000` | NGAP procedure timeout (ms). |
| cuCp.cpus | string | `""` | CPU list for taskset. Empty runs unpinned. |
| cuCp.enabled | bool | `true` | Deploy CU-CP and its headless F1/E1 Service. |
| cuCp.extraConfig | object | `{"log":{"all_level":"warning","cu_level":"info","e1ap_level":"warning","f1ap_level":"info","filename":"stdout","hex_max_size":0,"ngap_level":"info","pdcp_level":"warning","rrc_level":"info"},"metrics":{"enable_log":false},"o2":{"bind_addr":"0.0.0.0","enabled":true,"port":9093},"pcap":{"e1ap_enable":false,"e1ap_filename":"/tmp/logs/cu_cp_e1ap.pcap","f1ap_enable":false,"f1ap_filename":"/tmp/logs/cu_cp_f1ap.pcap","ngap_enable":false,"ngap_filename":"/tmp/logs/cu_cp_ngap.pcap"}}` | Raw Ocudu cu_cp YAML merged over the generated config (wins on conflict). |
| cuCp.image | string | `""` | Image override (defaults to global.image). |
| cuCp.mobility.triggerHandoverFromMeasurements | bool | `true` | Hand a UE over when its measurement report names a better neighbour (ocudu cu_cp.mobility.trigger_handover_from_measurements; ocudu's own default is false). Only event reports (A3 and the like, with the offset, hysteresis and time to trigger of their report configuration) can trigger it: the periodic report of cuCp.o1.ueContext.measReport is rendered with periodic_ho_rsrp_offset_db -1 and never does. Without neighbour cells nothing happens. An O1 write to mobility/trigger-handover-from-measurements is kept in the O1 overlay and wins over this value across upgrades. |
| cuCp.nodeSelector | object | `{}` | nodeSelector override (defaults to global.nodeSelector). |
| cuCp.o1 | object | `{"enabled":false,"netconf":{"authorizedKeys":"","existingSecret":"","group":"","keepRsaHostKey":null,"listenAddress":"","nacm":null,"password":"","requireSecret":null,"username":""},"netconfVerbosity":"warning","restartOnColdCommit":false,"stateClaim":"","statePath":"","ueContext":{"enabled":true,"maxUes":256,"measReport":{"intervalMs":1024,"sectorIds":[]}},"yangSearchPath":"/usr/local/yang"}` | NETCONF (netopeer2) so the NMS can read /ocudu-performance ue-context. |
| cuCp.o1.netconf.authorizedKeys | string | `""` | Public keys of a chart-made Secret cu-cp-o1-netconf: ssh-ed25519, ecdsa-sha2-nistp256/384/521 or ssh-rsa (2048 bits or more) lines without options, one string with one key per line, or a list. The CU-CP then takes no password, so the NMS must have the matching private key (firecell-nms backend.o1.netconf.key). Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.existingSecret | string | `""` | Existing Secret (a quoted string), mounted at /etc/ocudu/o1-netconf, with key authorized_keys (the public key of the NMS, recommended) or password, and optionally username. One Secret per RAN namespace, named by every element, is enough. The CU-CP reads it at start only: restart it after changing the Secret. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.group | string | `""` | Access control group of the Secret's user (O1_NETCONF_GROUP): admin, operator or read-only. Empty: the image default, operator. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.keepRsaHostKey | bool | `nil` | Keep the RSA SSH host key of an older image (O1_HOSTKEY_KEEP_RSA) instead of the element's own ECDSA key, for a transition in which the NMS cannot take the new host key yet. Not for new elements. Unset: the image default, false. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.listenAddress | string | `""` | Address NETCONF listens on (NETCONF_LISTEN_ADDRESS, an IPv4 or IPv6 literal). Empty: the pod IP; the NMS reaches it through the Service. 0.0.0.0 opens all addresses. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.nacm | bool | `nil` | NETCONF access control (O1_NACM_ENABLED). Unset: the image default, true. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.password | string | `""` | Password of a chart-made Secret cu-cp-o1-netconf, for an NMS that has no key: one line of clear text, or a $6$ or $5$ crypt hash. Prefer authorizedKeys or existingSecret: this value also stays in the Helm release record, so use a long random value. With a tool that applies `helm template` output use existingSecret: with a password here each apply restarts the element. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.requireSecret | bool | `nil` | O1_REQUIRE_SECRET. The chart sets true whenever it mounts a Secret, so a deleted Secret keeps NETCONF off; false is then refused. Without a Secret: unset or true keeps NETCONF off, false opens the image's lab login, for labs only. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconf.username | string | `""` | User (letters, digits, . _ -, at most 64 characters, not root) of a chart-made Secret cu-cp-o1-netconf. Empty: netconf. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuCp.o1.netconfVerbosity | string | `"warning"` | netopeer2 log level: error, warning, info (a few [INF] lines per NMS request) or debug; 0-3 also accepted. Images built before the entrypoint read NETCONF_VERBOSITY always log at info. |
| cuCp.o1.stateClaim | string | `""` | Existing PersistentVolumeClaim for the O1 state (O1 overlay, NETCONF host key) instead of the statePath host directory, so that the state moves with the pod to another node. The claim must exist before the install, and the CU-CP and the CU-UP need different ones. Empty: the host directory; then pin the CU-CP to one node (nodeSelector kubernetes.io/hostname). Moving from statePath to a claim: README, O1 NETCONF Login. |
| cuCp.o1.statePath | string | `""` | Host directory kept across restarts (O1 overlay and NETCONF host key). Give each CU-CP on a node its own. Empty uses /var/lib/firecell/ocudu/cu-cp. |
| cuCp.o1.ueContext.enabled | bool | `true` | Publish per-UE identity (/ocudu-performance ue-context) for the NMS UE dashboard. Needs cuCp.o1.enabled. Turns on CU-CP RRC metrics (metrics.layers.enable_rrc), without which the list stays empty. |
| cuCp.o1.ueContext.maxUes | int | `256` | Maximum published UE entries. |
| cuCp.o1.ueContext.measReport.intervalMs | int | `1024` | Report interval in ms (120, 240, 480, 640, 1024 or 2048). Must stay below ocudu's ue_meas_max_age_ms (3000), or every report is dropped as stale. |
| cuCp.o1.ueContext.measReport.sectorIds | list | `[]` | cell.sectorId of every DU cell on this CU-CP. Each gets a periodic serving-cell measurement report so ue-context carries RSRP/RSRQ/SINR. Empty sends no reports (the three panels stay empty). NCI = gnb.gnbId << (36 - gnb.gnbIdBitLength) | sectorId. |
| cuCp.requestPduSessionTimeout | int | `15` | Seconds the CU-CP waits for PDU session setup before releasing the UE. |
| cuCp.resources | object | `{}` |  |
| cuCp.tolerations | list | `[]` | Tolerations override (defaults to global.tolerations). |
| cuCpService.name | string | `"cu-cp"` | Service name. firecell-du defaults its cuCpAddress to cu-cp.<namespace>. |
| cuUp.cpus | string | `""` | CPU list for taskset. Empty runs unpinned. |
| cuUp.cuCpAddress | string | `""` | E1 target. Empty resolves to <cuCpService.name>.<namespace>.svc.cluster.local. |
| cuUp.enabled | bool | `true` | Deploy CU-UP. |
| cuUp.extraConfig | object | `{"cu_up":{"warn_on_drop":true},"log":{"all_level":"warning","filename":"stdout","hex_max_size":0},"metrics":{"enable_log":false},"o2":{"bind_addr":"0.0.0.0","enabled":true,"port":9094},"pcap":{"e1ap_enable":false,"f1u_enable":false,"n3_enable":false}}` | Raw Ocudu cu_up YAML merged over the generated config. |
| cuUp.f1u.network.cidr | string | `""` | CU-UP F1-U address with prefix. The IP part is the F1-U bind address. |
| cuUp.f1u.network.enabled | bool | `false` | Put F1-U (GTP-U toward the DUs) on a macvlan of a host NIC instead of the pod network. Use when the DUs run on another node and the pod network between the nodes is slower than the user plane. |
| cuUp.f1u.network.master | string | `""` | Host interface the F1-U macvlan sits on (link toward the DU node). |
| cuUp.image | string | `""` |  |
| cuUp.n3.cidr | string | `"10.3.0.4/24"` | Static N3 address with prefix. The IP part is the NG-U bind address. |
| cuUp.n3.cniType | string | `"macvlan"` | macvlan (CU-UP on a different node than the UPF) or bridge (CU-UP on the UPF node with the UPF on a Linux bridge and generic XDP; macvlan siblings bypass generic XDP). |
| cuUp.n3.enabled | bool | `true` | Attach a secondary interface for N3. When false, N3 binds the pod IP. |
| cuUp.n3.mac | string | `""` | Fixed MAC for the N3 interface (keeps the UPF neighbour entry valid). Empty lets CNI pick. |
| cuUp.n3.master | string | `"eth1"` | Host parent interface (macvlan) or Linux bridge name (bridge, e.g. br-n3). |
| cuUp.nodeSelector | object | `{}` |  |
| cuUp.nofThreads | int | `3` | CU-UP main pool worker threads (expert_execution.threads.main_pool.nof_threads). |
| cuUp.o1.enabled | bool | `false` | NETCONF (netopeer2) on the CU-UP, so the NMS registers and manages it over O1. Needs an image whose ocuup carries the O1 service; renders Service cu-up:830. |
| cuUp.o1.netconf.authorizedKeys | string | `""` | Public keys of a chart-made Secret cu-up-o1-netconf: ssh-ed25519, ecdsa-sha2-nistp256/384/521 or ssh-rsa (2048 bits or more) lines without options, one string with one key per line, or a list. The CU-UP then takes no password, so the NMS must have the matching private key (firecell-nms backend.o1.netconf.key). Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.existingSecret | string | `""` | Existing Secret (a quoted string), mounted at /etc/ocudu/o1-netconf, with key authorized_keys (the public key of the NMS, recommended) or password, and optionally username. One Secret per RAN namespace, named by every element, is enough. The CU-UP reads it at start only: restart it after changing the Secret. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.group | string | `""` | Access control group of the Secret's user (O1_NETCONF_GROUP): admin, operator or read-only. Empty: the image default, operator. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.keepRsaHostKey | bool | `nil` | Keep the RSA SSH host key of an older image (O1_HOSTKEY_KEEP_RSA) instead of the element's own ECDSA key, for a transition in which the NMS cannot take the new host key yet. Not for new elements. Unset: the image default, false. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.listenAddress | string | `""` | Address NETCONF listens on (NETCONF_LISTEN_ADDRESS, an IPv4 or IPv6 literal). Empty: the pod IP, so NETCONF is not open on the Multus interfaces (N3, F1-U); the NMS reaches it through the Service. 0.0.0.0 opens all addresses. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.nacm | bool | `nil` | NETCONF access control (O1_NACM_ENABLED). Unset: the image default, true. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.password | string | `""` | Password of a chart-made Secret cu-up-o1-netconf, for an NMS that has no key: one line of clear text, or a $6$ or $5$ crypt hash. Prefer authorizedKeys or existingSecret: this value also stays in the Helm release record, so use a long random value. With a tool that applies `helm template` output use existingSecret: with a password here each apply restarts the element. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.requireSecret | bool | `nil` | O1_REQUIRE_SECRET. The chart sets true whenever it mounts a Secret, so a deleted Secret keeps NETCONF off; false is then refused. Without a Secret: unset or true keeps NETCONF off, false opens the image's lab login, for labs only. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconf.username | string | `""` | User (letters, digits, . _ -, at most 64 characters, not root) of a chart-made Secret cu-up-o1-netconf. Empty: netconf. Minimum image: the first ran release after 0.2.0; 0.2.0 ignores it. |
| cuUp.o1.netconfVerbosity | string | `"warning"` | netopeer2 log level: error, warning, info (a few [INF] lines per NMS request) or debug; 0-3 also accepted. Images built before the entrypoint read NETCONF_VERBOSITY always log at info. |
| cuUp.o1.restartOnColdCommit | bool | `false` |  |
| cuUp.o1.stateClaim | string | `""` | Existing PersistentVolumeClaim for the O1 state (O1 overlay, NETCONF host key) instead of the statePath host directory, so that the state moves with the pod to another node. The claim must exist before the install, and the CU-CP and the CU-UP need different ones. Empty: the host directory; then pin the CU-UP to one node (nodeSelector kubernetes.io/hostname). Moving from statePath to a claim: README, O1 NETCONF Login. |
| cuUp.o1.statePath | string | `""` | Host directory kept across restarts (O1 overlay and NETCONF host key). Give each CU-UP on a node its own. Empty uses /var/lib/firecell/ocudu/cu-up. |
| cuUp.o1.yangSearchPath | string | `"/usr/local/yang"` |  |
| cuUp.resources | object | `{}` |  |
| cuUp.rpsCpus | string | `""` | RPS CPU mask, quoted hex as in /sys/class/net/*/queues/rx-*/rps_cpus (e.g. "3c003c" = CPUs 2-5,18-21), set on the N3 veth at start. Needs n3.cniType bridge (CU-UP next to a generic-XDP UPF); RPS has no effect on macvlan (F1-U, macvlan N3), whose receive runs in the parent NIC's softirq: pin that NIC's IRQs on the host. Use the host's NIC IRQ cores. Empty leaves RPS off. |
| cuUp.supportedPlmns | bool | `false` | Render cu_up.supported_plmns from gnb.plmn and gnb.slices (sst, sd): the PLMN and slices the CU-UP advertises in its E1 Setup (TS 37.483 9.2.1.4), the same as the CU-CP sends at NG Setup. Needs an ocuup that knows the option: it refuses to start without it, while older images refuse it as an unknown key, so keep false for those. |
| cuUp.tolerations | list | `[]` |  |
| global.image | string | `"docker.io/accelleran/ran:0.2.0"` | Ocudu runtime image. Components may override it. |
| global.imagePullPolicy | string | `"IfNotPresent"` | Pull policy for the Ocudu image. Use Never for images imported into containerd. |
| global.imagePullSecrets | list | `[]` | Image pull secrets for every pod. |
| global.namespace | string | `""` | Namespace for every object. Empty uses the release namespace. |
| global.nodeSelector | object | `{}` | Default nodeSelector for every pod. Components may override it. |
| global.tolerations | list | `[]` | Default tolerations for every pod. Components may override them. |
| gnb.gnbId | int | `1` | gNB-ID. |
| gnb.gnbIdBitLength | int | `22` | gNB-ID length in bits. |
| gnb.plmn | string | `"00101"` | Serving PLMN (MCC+MNC). |
| gnb.slices | list | `[{"schedCfg":{"max_prb_policy_ratio":100,"min_prb_policy_ratio":15,"priority":10},"sd":1,"sst":1}]` | Slices. sst/sd go to the CU-CP TAI slice list (schedCfg is only read by firecell-du). |
| gnb.tac | int | `1` | Tracking area code. |
| nms.namespace | string | `"firecell-nms"` | Namespace of the firecell-nms release. |
| nms.rbac | bool | `true` | Let the NMS read pods here, and restart, stop and start the cu-cp and cu-up Deployments. |

## 5. Maintenance & Troubleshooting
- CU-CP and CU-UP log to stdout (`log.filename: stdout` in `cuCp.extraConfig` and `cuUp.extraConfig`): read them with `kubectl logs deploy/cu-cp -c ocucp` and `kubectl logs deploy/cu-up -c ocuup`, and the node's log store (the [`logs` stage of the Firecell platform](https://github.com/accelleran/galaxy/tree/fcdevelop/firecell-6-flux/recipe/logs)) keeps them across restarts. Set `filename` to a path under `/tmp/logs` to log to a file again; that directory is an emptyDir, emptied with the pod, and still holds the pcaps.
- If CU-CP and CU-UP restart together, CU-UP can time out on its first E1 connect and restart once. That restart is expected.
- CU-UP starts `min(cuUp.nofThreads, len(cuUp.cpus) - 3)` pool workers, so a 4-CPU `cuUp.cpus` gives one worker. Give it at least `nofThreads + 3` CPUs.
- Restarting CU-CP drops every DU's F1 association; the DUs reconnect on their own.
- The settings the NMS applied to the CU-CP and the CU-UP are in `o1-overlay.yml` under `cuCp.o1.statePath` and `cuUp.o1.statePath` (default `/var/lib/firecell/ocudu/cu-cp` and `/var/lib/firecell/ocudu/cu-up`) on the node. `helm uninstall` leaves them, and a new install with the same path starts with them. Keep them when the same NMS goes on managing it. For a clean install, or one with another NMS, uninstall the release, then delete them on the node: `sudo rm -f <path>/o1-overlay.yml*`. The NETCONF host key next to them can stay.

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
