# firecell-nms

![Version: 0.2.2](https://img.shields.io/badge/Version-0.2.2-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 6.0.1](https://img.shields.io/badge/AppVersion-6.0.1-informational?style=flat-square)

Firecell NMS — frontend, backend and VictoriaMetrics

## 1. Architectural Role

The Network Management System (NMS) provides the dashboard and the REST API for provisioning and supervising the 5G Core. One release installs all of it; install one release per namespace.

### 1.1 Stack Components

- **Frontend:** React UI served by nginx (`nms-front`). nginx sends `/api/` to the API, `/nms-cm/` to the backend's built-in CM console (`/ui/`), `/metrics-api/` to VictoriaMetrics, and redirects `/grafana/` to `front.grafanaUrl`.
- **Backend:** the API (`nms-api`, two or more replicas), the job workers (`nms-worker`), and exactly one control plane (`nms-control-plane`: supervision, reconciliation, subscriptions, audits).
- **Persistence:** the backend's MySQL (`nms-db`).
- **Metrics:** VictoriaMetrics, where the backend writes PM reports and alarm gauges.
- **TR-069 ACS (optional):** `fc-acs`, off unless `acs.enabled` (see [TR-069 ACS](#7-tr-069-acs)).

Not included: Grafana (use grafana-operator or any Grafana with a datasource on `nms-victoria-metrics`), an Ingress (route to `nms-front` with your gateway), the namespace, the platform monitor and anything from the 5G Core.

The `firecell-nms-ng-*` commands and the `FIRECELL_NMS_NG_*` environment variables come from the backend itself, so they keep its `ng` naming.

Both images come from [nms-backend](https://github.com/accelleran/nms-backend) and [nms-frontend](https://github.com/accelleran/nms-frontend). Defaults are the published `docker.io/accelleran/nms-backend:6.0.0` and `docker.io/accelleran/nms-frontend:6.0.0` images.

Set `global.imageRegistry` to pull every image from one registry; each image keeps its `repository` and `tag`.

### 1.2 Services

Names are fixed, not derived from the release name, so other releases can rely on them.

| Service | Port | Serves |
|---------|------|--------|
| `nms-front` | 80 | UI, `/nginx-health` (nginx only), `/healthz` (the API's `/healthz` through nginx, no login) |
| `nms-api` | 8080 | API, `/healthz`, FCAPS notification receiver, Grafana alert webhook `/api/alarms/webhook` |
| `nms-api` | 8443 | FCAPS notification receiver over mutual TLS, for core NFs whose MnS answers over TLS (open only while Secret `sbi-tls-nms` is mounted) |
| `nms-db` | 3306 | Backend MySQL |
| `nms-victoria-metrics` | 8430 | VictoriaMetrics (Prometheus API) |
| `fc-acs` | 8080 | ACS northbound API, for the NMS (only with `acs.enabled`) |
| `fc-acs-southbound` | 7547, 7548 | CWMP for the CPE, and plain HTTP on 7548 with `acs.southbound.plainHttp`: NodePorts `acs.southbound.nodePort` (30547) and `acs.southbound.httpNodePort` (30548), or a LoadBalancer on `acs.southbound.loadBalancerIP` (only with `acs.enabled`) |

## 2. Before Installation

- Create the release namespace. The chart creates no namespace and renders nothing in `rbac.coreNamespace` (default `firecell-core`) or `rbac.ranNamespace`, so they need not exist yet: the charts deployed into them grant the NMS its access (see [Access to the Core and RAN](#21-access-to-the-core-and-ran)).
- Create the Secret named by `backend.existingSecret` (default `nms-secrets`) in the release namespace. The chart never creates it and has no default credentials.

| Key | Content |
|-----|---------|
| `database-root-password` | MySQL root password. Only MySQL uses it; the backend never connects as root. |
| `database-password` | Password of the backend's MySQL user (`backend.database.user`, default `nms`), which has privileges on `backend.database.name` only. Use URL-safe characters (letters, digits, `. _ ~ -`): it is also part of `database-url`. |
| `database-url` | `mysql+pymysql://<backend.database.user>:<database-password>@nms-db.<namespace>.svc.cluster.local:3306/<backend.database.name>` |
| `network-name` | Name of the managed network, e.g. `firecell`. |
| `op` | Operator variant key: exactly 32 hexadecimal characters. |
| `api-tokens-json` | Non-empty JSON object of machine API tokens, e.g. `{"<token>":{"user":"automation","roles":["operator"]}}`. |
| `default-admin-user` | Local admin login the bootstrap creates when it does not exist yet. |
| `default-admin-password` | Its password. The backend always creates this user and would fall back to `admin`/`admin`, so both keys are required. |

```sh
pw="$(openssl rand -hex 16)"
kubectl -n firecell-nms create secret generic nms-secrets \
  --from-literal=database-root-password="$(openssl rand -hex 16)" \
  --from-literal=database-password="$pw" \
  --from-literal=database-url="mysql+pymysql://nms:${pw}@nms-db.firecell-nms.svc.cluster.local:3306/firecell_nms" \
  --from-literal=network-name=firecell \
  --from-literal=op="$(openssl rand -hex 16)" \
  --from-literal=api-tokens-json="{\"$(openssl rand -hex 24)\":{\"user\":\"automation\",\"roles\":[\"operator\"]}}" \
  --from-literal=default-admin-user=admin@example.com \
  --from-literal=default-admin-password="$(openssl rand -base64 24)"
```

What the Secret changes after the first install:

- A changed Secret rolls no pod. Restart them yourself (`kubectl rollout restart deployment/nms-api deployment/nms-worker statefulset/nms-control-plane`).
- MySQL applies `database-root-password`, the user and `database-password` on its first start only, on an empty `nms-db-data`. To change a password later, change it in MySQL first, then in the Secret.
- Bootstrap never rotates anything: it creates the OP only when the network has none, and the admin only when no user has that login. A new `op` is ignored; a new `default-admin-user` adds a second admin.

### 2.1 Access to the Core and RAN

The backend reads pods, writes intent ConfigMaps, and restarts, stops and starts Deployments in the core and RAN namespaces. The chart ships the rules that apply to a whole namespace as two ClusterRoles, which grant nothing until bound. Each chart deployed into those namespaces binds one of them and grants its own Deployments by name.

| ClusterRole | Rules | Bound by |
|-------------|-------|----------|
| `nms-core-<namespace>` | pods and `pods/status`: get, list, watch; `pods/log`: get; ConfigMaps: get, list, create, update, patch; events: list; Services: get; Deployments, ReplicaSets, StatefulSets, DaemonSets: get, list | the core chart, in `rbac.coreNamespace` |
| `nms-ran-<namespace>` | pods and `pods/status`: get, list, watch; `pods/log`: get; ConfigMaps: get, list; events: list; Services: get; Deployments, ReplicaSets, StatefulSets, DaemonSets: get, list | every CU-CP, CU-UP and DU chart, in `rbac.ranNamespace` |
| `nms-nodes-<namespace>` | nodes: get, list | this chart, with a ClusterRoleBinding of the same name |
| Role `nms-self` | pods: get, list; `pods/log`: get; ConfigMaps: get, list; events: list; Services: get; Deployments, ReplicaSets, StatefulSets, DaemonSets: get, list | this chart, in its own namespace, for support bundles |

None of them grants anything on Secrets, and none may: the backend, and so a support bundle, never reads credentials. Release history comes from Flux HelmRelease status and the `<release>-release-info` ConfigMaps the core, CU, DU and NMS charts write, not from Helm's release Secrets.

`<namespace>` is the NMS release namespace. Each binding chart renders the following, named after its release, since several CU-CPs, CU-UPs and DUs share the RAN namespace (`<nms-namespace>`, `<release>` and `<deployment>` are placeholders):

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: <release>-nms
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: nms-ran-<nms-namespace>   # nms-core-<nms-namespace> in the core chart
subjects:
  - kind: ServiceAccount
    name: nms
    namespace: <nms-namespace>
  - kind: ServiceAccount
    name: nms-control-plane
    namespace: <nms-namespace>
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: <release>-nms-lifecycle
rules:
  # rollout restart patches the pod template; stop and start scale.
  - apiGroups: ["apps"]
    resources: ["deployments", "deployments/scale"]
    resourceNames: [<deployment>]   # every Deployment the chart renders
    verbs: ["get", "patch", "update"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: <release>-nms-lifecycle
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: <release>-nms-lifecycle
subjects:
  - kind: ServiceAccount
    name: nms
    namespace: <nms-namespace>
  - kind: ServiceAccount
    name: nms-control-plane
    namespace: <nms-namespace>
```

Until a chart carries these, the NMS sees no pods in that namespace (element readiness is unknown), and its CM writes, support bundles and lifecycle operations there fail with Forbidden.

The control plane runs as its own ServiceAccount, `nms-control-plane`; nms-api and nms-worker run as `nms`. The core, CU, DU and Domain Proxy charts bind both accounts in their namespaces; before upgrading from 0.2.2 or older, see the order in section 4. In the NMS namespace `nms` has the Role `nms-self` and, with `backend.branding.configMap`, `nms-branding`, and it alone reads the nodes; the control plane builds no support bundles and serves no branding, so it has none of these. Its one Role there, `nms-control-plane-snmp-keys`, can create Secrets (Kubernetes cannot narrow `create` by name) and read the one Secret `nms-snmp-keys`. The control plane creates that Secret, immutable, the first time the SNMP northbound module is switched on: the private sealing keys and the SNMP engine ID suffix. nms-api seals the SNMP credentials with the public key in the database, and cannot read the private key.

### 2.2 O1 NETCONF Login

The backend logs in to the NETCONF (O1) server of every DU, CU-CP and CU-UP with an SSH key. By default the chart makes that key (`backend.o1.netconf.key.source: helm`):

- Secret `nms-o1-netconf-key` holds the private key (ECDSA P-256). It stays in the NMS namespace and is mounted read-only into the API, worker and control plane. Upgrades keep it, and so does an uninstall.
- ConfigMap `nms-o1-netconf-public-key` holds the public key, as an `authorized_keys` line. Every RAN element needs this line; it is not a secret.

Give the public key to the RAN elements, in every namespace that has some:

```sh
pub="$(kubectl -n firecell-nms get configmap nms-o1-netconf-public-key -o jsonpath='{.data.authorized_keys}')"
for ns in <ran-namespace> [<ran-namespace-2> ...]; do
  kubectl -n "$ns" create secret generic o1-netconf --from-literal=authorized_keys="$pub"
done
```

Then name the Secret in the chart values of every element:

| Element | Chart | Value |
|---|---|---|
| DU | firecell-du | `o1.netconf.existingSecret` |
| CU-CP | firecell-cu | `cuCp.o1.netconf.existingSecret` |
| CU-UP | firecell-cu | `cuUp.o1.netconf.existingSecret` |

firecell-cu has no `o1` at the top level: a value there does nothing and gives no error. The public key can also go straight into `authorizedKeys` at the same three places; those charts then make the Secret.

- **Backend version.** Key login needs a backend newer than 6.0.1.
- **User name.** The key logs in as `netconf`, the elements' default user. For another user, put `username` in the RAN Secrets and set `O1_NETCONF_USER` in `backend.extraEnv`.
- **Elements without the key.** `defaultFallback` (on by default in the backend) lets the backend reach elements that have not taken the NMS's key yet. Set it to `false` once every element has the key.
- **Your own key.** Set `key.source: existingSecret` and `key.existingSecret` to a Secret in the NMS namespace whose key `private-key` holds an ed25519 key in OpenSSH format (`ssh-keygen -t ed25519 -N ''`) or an ECDSA key in OpenSSH or PEM format, without a passphrase. The backend's OpenSSH does not read an ed25519 key in PKCS#8 format (`openssl genpkey`). The chart then makes no ConfigMap: `ssh-keygen -y -f <file>` prints the public key. Use this with tools that apply `helm template` output (they cannot read the cluster, so each render would make a new key). For the same reason a client-side dry run and helm-diff in its default mode show a new key every time, although an upgrade keeps it: use `--dry-run=server`. A Secret with an unusable key is reported as an ERROR in the backend log ("O1 NETCONF key file ...").
- **Changing the key.** An element reads its Secret when it starts. Put the new public key in the RAN Secrets as a second line, restart the elements, change the NMS key, then remove the old line. The NMS reads the key at every login and needs no restart. To replace the chart's key, move to `key.source: existingSecret`.
- **After a refused login.** The NMS does not send a refused key to that element again for 30 minutes, or until its content changes. When an element has the right public key now, choose "Retry login now" in the CM console (element page, O1 access) to log in at once; a restart of the element does not do it.
- **Installing again.** An element that is uninstalled and installed again logs in without a new step when its Secret and its state folder on the node are still there. Without the Secret, NETCONF stays closed until the Secret is back and the element has restarted. Without the state folder, or on another node, the element has a new host key: accept it as below. Uninstalling this chart keeps the NMS key. If you delete the key's Secret too, the next install makes a new key: give its public key to every element, restart them, and choose "Retry login now". An upgrade that finds the public key's ConfigMap but no Secret stops, so that the key does not change unnoticed.
- **Installing under another release name.** What an uninstall keeps still belongs to the old release: this key, the database volume `nms-db-data` and, with the ACS, Secret `fc-acs`. Helm therefore refuses the install ("invalid ownership metadata"). Install with `--take-ownership` (Helm 3.17 or newer), or change the owner of each of them first: `kubectl -n firecell-nms annotate secret/nms-o1-netconf-key pvc/nms-db-data --overwrite meta.helm.sh/release-name=<new-release> meta.helm.sh/release-namespace=firecell-nms`. The key and the database stay the same.
- **Protect the key.** The private key logs in to every element: enable etcd encryption at rest for Secrets, and limit who may read Secrets in the NMS namespace. The key that the chart makes is also part of the Helm release records (Secrets `sh.helm.release.v1.*`), and `helm get manifest` prints it. Helm keeps the records in the release namespace; Flux keeps them in the namespace of the HelmRelease, so limit the access there too. To keep them out of that namespace, set `spec.storageNamespace: firecell-nms` before the first install; on an installed release Flux answers that change with an uninstall and a new install. A key from `key.source: existingSecret` is in no release record.
- **Password login** is for elements that cannot take a key. Set `key.source: none` and name a Secret with keys `username` and `password` in `existingSecret` with the values of the RAN Secrets. While the NMS has a key it does not try a password, so the chart refuses to render with a password next to a key (`existingSecret`, or `O1_NETCONF_PASSWORD` in `backend.extraEnv`). The password is read at start only: after a change, run `kubectl -n <nms-namespace> rollout restart deployment/nms-api deployment/nms-worker statefulset/nms-control-plane`. Moving a site from a password to the key is a short planned interruption: change the RAN Secrets and the NMS values in the same window, and restart the elements (their cells are down while they restart).
- **Named Secrets must exist.** A missing Secret, or a missing key in it, keeps the API, worker and control plane from starting (`ContainerCreating` for the key, `CreateContainerConfigError` for the password). With `optional: true` they start, and elements without the key are reached as before the key.
- **Host keys.** The backend pins each element's SSH host key after the first successful login, by default in its database (`hostKeyStore: db`). A changed key is refused before any login is sent and raises `nms-o1-host-key-changed`; accept it in the CM console (element page, O1 access) after comparing the fingerprint with the element's log line "SSH host key in use".

## 3. Installation

```sh
helm install --repo https://accelleran.github.io/helm-charts firecell-nms firecell-nms --namespace firecell-nms --wait --timeout 20m
```

From a checkout of this repository, use `helm install firecell-nms ./charts/firecell-nms ...` instead.

The install completes in one pass, with or without `--wait`, which also makes it safe under Flux helm-controller. There are no Helm hooks:

- The `nms-control-plane` pod runs three init containers. `check-schema` waits until MySQL accepts the backend's credentials. `migrate` then upgrades the schema, and `bootstrap` seeds the catalogue. Both steps are idempotent and run again on every control-plane start.
- The API and worker pods wait in a `wait-for-schema` init container until the schema is at the revision their image expects. The backend refuses to start on any other revision, so post-install hooks would leave `--wait` (and Flux) waiting for pods that can only become ready after the hook.
- The control plane is a StatefulSet of exactly one pod. When the pod is deleted, evicted or drained, its replacement starts only once the old pod is gone, so two control planes, or two migrations, never run at once. A Deployment would start the replacement during the old pod's grace period.
- The API and worker can start between `migrate` and `bootstrap`, before the catalogue is seeded. On a first install they briefly serve an empty network.
- While the database is unreachable, the init containers log the error class and the MySQL error number: 1045 is a wrong user or password, 2003 or 2005 a server that cannot be reached yet. They never log the URL or the password.

A new NMS starts with the PLMN, slice and DNNs in `backend.config.defaultPlmn`, `seedSliceJson` and `seedDnnsJson`; the defaults are firecell-core's defaults. With an nms-backend image that has accelleran/nms-backend#497, set the three to `""` to start without them: the NMS then reads them from the core once the AMF, SMF and UPF are registered, and refuses SIMs until then. Do not set them empty with the pinned 6.0.1, which seeds 00101, slice 1/000001 and a DNN called "default" instead. They matter on the first install only: an upgrade does not touch the PLMN, slices and DNNs that are there.

### 3.1 Site Logos

A site's logos and colours are set in the NMS itself: CM console, **Branding**, backed by `/api/branding` (SI and above).

- **Storage.** The NMS keeps them in the ConfigMap `backend.branding.configMap` (default `nms-branding`) in the release namespace.
- **Readers.** The console's sidebar loads the logos through the API. The Flux recipe's OIDC ensure loop copies them to Zitadel's sign-in pages.
- **No install-time input.** Nothing is set at install time. The chart never creates or deletes the ConfigMap, so upgrades keep a site's branding.
- **RBAC.** The chart gives nms-api (ServiceAccount `nms`) a Role `nms-branding`:
  - `get`, `update` and `delete` on that one ConfigMap;
  - `create` on ConfigMaps in the namespace, because Kubernetes cannot narrow create by name.
- **Opting out.** Set `backend.branding.configMap: ""` to turn the feature off; the API then answers 503 for changes and 404 for logos, and the console shows the Firecell ones.

File names, sizes and checks: nms-frontend `docs/LOGO_CUSTOMIZATION.md`.

## 4. Upgrades and Rollbacks

- **From 0.2.2 or older: upgrade the core, CU, DU and Domain Proxy charts first, this chart last.** The control plane now runs as `nms-control-plane`, and only those charts' new versions give that account its rights in their namespaces. With this chart upgraded first, the control plane gets Forbidden there: the NMS no longer knows whether the elements' pods are ready and does not write the Domain Proxy's allowlist, until each of those releases is upgraded too. The other order is safe: the new versions still bind `nms`, and a binding may name an account that does not exist yet. If you set `nms.rbac: false` there, add `nms-control-plane` to your own bindings instead. Keep the core's SBI TLS and OAuth2 as they are during this upgrade, and turn them on after the NMS is upgraded: 0.2.2 does not mount the client certificate and cannot reach a core that requires it.
- **O1 login during that upgrade.** The new DU and CU versions make their own SSH host key and need a login Secret, and the key for it comes from this chart. So, from 0.2.2 or older:
  1. Upgrade the DU and CU charts with `requireSecret: false` and no Secret, for the DU, the CU-CP and the CU-UP (`requireSecret` is next to `existingSecret`, see the table in section 2.2). They keep the login they had. Backend 6.0.1 refuses their new host keys and shows them as unreachable until step 2: no configuration or monitoring over O1 in between.
  2. Upgrade this chart, with a backend newer than 6.0.1: 6.0.1 ignores the key. The chart makes the key, and the backend reaches the elements as before the key and pins their new host keys.
  3. Create the Secrets and set `existingSecret` and `requireSecret: true` for every element (section 2.2).
  4. Check in the CM console (element page, O1 access) that every element logs in with the key: the warning about the lab login is gone. Only then set `backend.o1.netconf.defaultFallback: false`: an element without the key is not reachable after that. A value set in the NMS itself wins over the chart: under Settings, `O1_NETCONF_DEFAULT_FALLBACK` must show the source "deployment"; if it does not, choose "Reset to default" (`DELETE /api/settings/O1_NETCONF_DEFAULT_FALLBACK`).

  Steps 1 and 3 restart the elements, so their cells are down for a short time. An element that moves from the old version straight to the new one with the Secret after step 2 restarts only once, but its host key changes under the new backend: accept it if `nms-o1-host-key-changed` is raised (section 2.2, Host keys).
- **O1 login password in `backend.extraEnv`.** The chart now makes a key for the O1 NETCONF login and refuses to render with `O1_NETCONF_PASSWORD` next to it. Set `backend.o1.netconf.key.source: none` to keep the password, or move the elements to the key (section 2.2).
- **Migrations run once, before new pods serve.** On an upgrade that changes the backend image, the old control plane stops first. That takes up to `backend.terminationGracePeriodSeconds` (660s by default), while it finishes in-flight work. The new control plane then migrates. New API and worker pods wait for the migrated schema; until then the old pods keep serving.
- **Timeouts.** New API and worker pods can wait for the grace period plus the migration, so their rollout deadline (`backend.progressDeadlineSeconds`, 1200s) must exceed the grace period; the chart refuses to render otherwise. Give `helm upgrade --timeout`, or the HelmRelease `spec.timeout`, at least 20m with the defaults, and more if you raise either value.
- **Rolling the image back across a migration needs a manual schema downgrade.** The backend starts only on exactly its own head revision. An older image on a newer schema stops in `check-schema` / `wait-for-schema`, with `database is at migration <rev>, ahead of this image (head <old head>)`, and stays down. The API pods of the newer image keep serving: with two replicas, the rollout cannot take one away. Downgrade the schema with the newer image, from one of those pods; the older pods then start on their next retry:

  ```sh
  kubectl -n firecell-nms exec deploy/nms-api -c api -- python -c \
    'import os; from nms_backend.platform.migrations import downgrade; downgrade(os.environ["FIRECELL_NMS_NG_DATABASE_URL"], "<old head>")'
  ```

  A downgrade can drop data that the newer schema added. Back up `nms-db-data` first.
- **Keep Flux upgrade remediation off** (`spec.upgrade.remediation`, off by default). An automatic rollback after a failed upgrade that migrated would hit exactly this case. This holds until the backend adopts expand/contract migrations and a compatibility check, instead of exact-head equality.
- **Taking over a release that Flux installed needs `--force-conflicts` with Helm 4.** Helm 4 applies server-side, and Flux's `helm-controller` owns the fields of the objects it installed (labels, the release-info ConfigMap, NetworkPolicy rules). A `helm upgrade --install` from the CLI then fails with `conflict occurred while applying object ... conflicts with "helm-controller"`. Suspend the HelmRelease (and the Kustomization that applies it) first, then run the upgrade with `--force-conflicts`. Objects created by hand in the release's namespace need the Helm ownership annotations (`meta.helm.sh/release-name`, `meta.helm.sh/release-namespace`) and the label `app.kubernetes.io/managed-by: Helm` before Helm can adopt them.

## 5. Gateway Identity

### JWT mode (`backend.auth`)

With `backend.auth.enabled=true` the API validates the Zitadel access token itself: oauth2-proxy forwards it as `X-Forwarded-Access-Token` (`pass_access_token`), machine callers send `Authorization: Bearer`. The API checks the signature against Zitadel's keys, the issuer, the project audience (`project-id`) and the client (`client-ids-json`, the `azp` claim), then introspects the token with its own API app (`introspection`) for the current roles. A forged `X-Forwarded-User` is ignored in this mode, so it cannot be combined with `backend.config.trustGatewayHeaders` (the render fails).

The oauth2-proxy app in Zitadel must issue JWT access tokens (token type JWT). Zitadel's default is an opaque Bearer token, which the API rejects with 401. The Flux recipe sets this.

- The ids Zitadel only knows at runtime come from the ConfigMap `backend.auth.configMap.name` (default `nms-oidc`), keys `project-id` and `client-ids-json` (a JSON list). The Flux recipe's OIDC ensure loop writes it. The API reads it as files and picks up changes without a restart. Until both keys are there, the API's readiness probe (`/readyz` in JWT mode) fails, so the pod gets no traffic and a rollout keeps the old pods; the log says which key is missing. Liveness stays on `/healthz`, so a missing ConfigMap never restarts the pod.
- Without the recipe (tests, small installs) set `backend.auth.configMap.create=true` with `backend.auth.configMap.projectId` and `backend.auth.configMap.clientIds`, and the chart renders the ConfigMap. Never combine this with the recipe's ensure loop: both write the same ConfigMap, and Helm reverts the loop's writes on every upgrade.
- `backend.auth.introspection.existingSecret` holds the introspection app's Zitadel JSON key under `key.json` (the API reads the app's client id from it). `backend.auth.caBundle.existingSecret` holds the CA of Zitadel's certificate under `caBundle.key`, when it is not in the system trust store. The signing keys are always read from `<issuer>/oauth/v2/keys`.
- `backend.auth.userManagement` turns on `/api/admin/users`: the API manages Users-organisation accounts with the service account key in `userManagement.existingSecret` (under `key.json`, at `userManagement.apiUrl`, default the issuer). It finds the Users organisation, the project's owner and the project grant from that service account, which needs `project.read` (`ORG_USER_MANAGER` has it).
- Only the `nms-api` pods get these settings and keys.
- Roles are the five NMS roles (`basic_viewer`, `ot_manager`, `it_manager`, `si`, `super_admin`); each includes the ones below it. The installed `operator` key ranks as `si`, `viewer` as `basic_viewer`. See the backend's `docs/identity-and-preferences.md`.

### Header mode (`backend.config.trustGatewayHeaders`)

Behind oauth2-proxy, set `backend.config.trustGatewayHeaders=true` and `networkPolicy.enabled=true` (the first without the second fails the render). The backend then believes `X-Forwarded-User` / `-Groups` without checking a token, so the NetworkPolicies decide who can send them:

- `nms-api`: port 8080 from `nms-front`, oauth2-proxy (`app.kubernetes.io/name: <networkPolicy.oauth2ProxyLabel>`), every pod in `rbac.coreNamespace` (NFs post FCAPS notifications without a token) and `networkPolicy.extraFrom`. Add the Grafana that posts alerts and the platform monitor there. Port 8443 (FCAPS notifications over mutual TLS) from `rbac.coreNamespace` and `networkPolicy.extraFrom` (a host-network NF arrives as node traffic: admit its node addresses there for both ports); the backend also checks each client certificate against the NF it expects.
- `nms-front`: port 80 from oauth2-proxy and `networkPolicy.frontExtraFrom`. nginx forwards the identity headers, so it is closed too.

Anything else that connects to `nms-front` or `nms-api` directly, such as a readiness probe from another namespace, needs its own entry in `frontExtraFrom` or `extraFrom`. It must not pass a client's `X-Forwarded-*` headers along.

Roles come only from `X-Forwarded-Groups`. The backend reads it as a JSON object whose keys are the role names, which is the shape of Zitadel's project roles claim (`urn:zitadel:iam:org:project:roles`), for example `{"operator": {"<org-id>": "<domain>"}}`:

- Reads need only an authenticated user. Each write needs its lowest NMS role (as in JWT mode); the installed `operator` key ranks as `si`.
- A missing, empty or malformed header means no roles, so every write answers 403, even for a Zitadel admin.
- For the header to carry roles, users need a grant of the project's roles in Zitadel, Zitadel has to put the roles claim into the token (assert roles on authentication), and oauth2-proxy has to read that claim as its groups (`oidc_groups_claim`).

### 5.1 Alarm ingest and the webhook token

`nms-front` answers 404 for `/api/alarms/webhook` and `/api/fcaps/`: Grafana and the NFs post to the `nms-api` Service directly, and a browser has no reason to reach them, so a signed-in user cannot inject an alarm through the gateway.

`/metrics-api/` forwards only `/metrics-api/query` and `/metrics-api/query_range` (the Device Performance charts) to VictoriaMetrics; every other path under it is 404. VictoriaMetrics has no authentication of its own, and the rest of its `/api/v1/` writes and deletes: a written `nms_alarm_active` series would raise an alarm through Grafana, and `admin/tsdb/delete_series` would erase PM history.

The alarm webhook token Secret (`backend.alarmWebhookToken.secretName`, default `nms-alarm-webhook-token`, key `token`) is created by the installer, never by the chart. It is mounted into nms-api only, at `/var/run/secrets/nms/alarm-webhook/token` (mode 0440 with the pod's fsGroup), with `optional: true`, so a release without it starts unchanged and the webhook takes posts without a token. Once the file exists every webhook post needs `Authorization: Bearer <token>` (one token per line, for rotation); the backend reads it again without a restart. Grafana's contact point must send the same token.

The Galaxy recipe creates the Secret before the NMS. Without Galaxy, create it yourself and give Grafana's contact point the same value:

```sh
kubectl -n firecell-nms create secret generic nms-alarm-webhook-token --from-literal=token="$(openssl rand -hex 24)"
```

Until the Secret exists, and with `networkPolicy.enabled: false` (the default), any pod in the cluster can post alarms to `/api/alarms/webhook` through the `nms-api` Service; the 404s of `nms-front` do not cover that path. The token does not protect `/api/fcaps/`, where the NFs post without one. Only `networkPolicy.enabled: true` limits who reaches it.

### SBI security towards the core

firecell-core (0.3.0 on) serves its SBI over mutual TLS and HTTP/2 and checks OAuth2 tokens by default. With `nms.sbiClientCert` on and `tls.source: helm` (its defaults), it writes the NMS's client certificate into this namespace as Secret `sbi-tls-nms` (`ca.crt`, `tls.crt`, `tls.key`, signed by the core's CA). The chart mounts that Secret, with `optional: true` and mode 0440, at `/etc/firecell/sbi-tls` in nms-api, the worker and the control plane (`backend.sbi.clientCertSecret`). The backend always follows it, so there is nothing to set for either kind of core:

- **Secret present:** HTTP/2 over mutual TLS to the UDR, UDM, PCF, AMF and NRF, with every core URL on https. OAuth2 tokens come from the NRF when the core issues them; the NMS registers there as an AF under an id it keeps in its database.
- **Secret absent:** cleartext HTTP/1.1, as before.

To refuse a core without TLS or OAuth2 tokens, set the NMS setting `FIRECELL_NMS_NG_SBI_POLICY` to `require-secure` in nms-cm Settings (SI, audited). The NMS then sends that core nothing, raises `nms-sbi-policy-blocked` and says why in `GET /api/sbi/status`; it still starts.

The core can write the Secret only into a namespace that already exists (it uses a lookup, which `helm template` never runs). Install in this order: the namespace (the platform recipe's `namespaces` stage), then the core, then the NMS. If the core was installed first, run `helm upgrade` on it once the namespace exists. With `tls.source: certManager` the core makes no NMS certificate, so create `sbi-tls-nms` yourself, with all three keys. With only some of them (`kubectl create secret tls` writes no `ca.crt`) nms-api, the worker and the control plane stop at start with `the SBI TLS files are incomplete`.

The core's Issuer `sbi-ca` works in the core namespace only. Let it sign the certificate there:

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: sbi-tls-nms
  namespace: firecell-core
spec:
  secretName: sbi-tls-nms
  commonName: firecell-nms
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

`server auth` is for the notification receiver on port 8443, which uses the same certificate: a core NF with MnS TLS refuses a receiver without it. It needs no DNS name there, because the NFs compare the certificate's common name with the subscriber (`firecell-nms`) and check no host name. A certificate made earlier with `client auth` only has to be issued again and copied.

Then copy the Secret, which cert-manager writes with `ca.crt`, into the NMS namespace:

```sh
kubectl -n firecell-core wait --for=condition=Ready certificate/sbi-tls-nms
kubectl -n firecell-core get secret sbi-tls-nms -o json \
  | jq '{apiVersion, kind, type, data, metadata: {name: .metadata.name}}' \
  | kubectl -n firecell-nms apply --server-side -f -
```

cert-manager renews only the Secret in the core namespace: copy it again after each renewal of the certificate or of the CA `sbi-ca` (the alarm `nms-sbi-cert-expiring` reminds you). For a certificate that renews in place, use a ClusterIssuer backed by the same CA and create the Certificate in the NMS namespace.

The backend picks up changes while it runs. A renewed certificate is loaded without a restart. A new CA, the Secret appearing or going away (still missing about 150 s after a check first found it gone, so a Secret the core deletes and writes again is not a change), or a new SBI policy makes each backend process restart within about two minutes, one at a time (alarm `nms-sbi-trust-changed`). Certificate expiry and token failures raise `nms-sbi-cert-expiring` and `nms-sbi-auth-failed`. `GET /api/sbi/status` (SI) shows the state. Details: nms-backend `docs/sbi-security.md`.

## 6. Support Logs

The backend builds support bundles from the per-node log stores, which the [`logs` stage of the Firecell platform](https://github.com/accelleran/galaxy/tree/fcdevelop/firecell-6-flux/recipe/logs) runs (VictoriaLogs and vlagent on every node):

- It finds the store of each node from the EndpointSlices of Service `supportLogs.logStore.service` (`vlogs-node`) in `supportLogs.logStore.namespace` (`firecell-logs`), port `supportLogs.logStore.port` (9428). That stage grants ServiceAccount `nms` that read access and lets this namespace through its NetworkPolicy.
- It changes store retention by writing ConfigMap `supportLogs.retention.configMap` (`firecell-node-logs-overrides`) in `supportLogs.retention.configMapNamespace` (`flux-system`), which the stage substitutes into the store flags. The access to it comes with the Flux recipe, not this chart.
- A worker builds each bundle in an emptyDir mounted at `supportLogs.bundles.dir` (`/var/lib/nms/bundles`, at most `supportLogs.bundles.scratchSizeLimit`) and keeps the finished archive in the NMS database, in 4 MiB parts; any API replica streams it. The bundles kept together are capped at `supportLogs.bundles.storeMaxBytes` (1 GiB), the oldest going first. No volume ties the API and worker pods to one node, so they spread freely.
- Keeping bundles in the database is the first-phase answer. The plan is shared storage every pod can mount (Longhorn or another ReadWriteMany volume); bringing that into every edge install is a larger change than support bundles justify today.

The API, worker and control plane get these settings as `FIRECELL_NMS_NG_LOG_STORE_NAMESPACE`, `FIRECELL_NMS_NG_LOG_STORE_SERVICE`, `FIRECELL_NMS_NG_LOG_STORE_PORT`, `FIRECELL_NMS_NG_BUNDLE_DIR`, `FIRECELL_NMS_NG_LOG_RETENTION_CONFIGMAP` and `FIRECELL_NMS_NG_LOG_RETENTION_CONFIGMAP_NAMESPACE` from ConfigMap `nms-config`.

### 6.1 Release Record

Every install and upgrade also writes ConfigMap `<release>-release-info` (label `firecell.io/release-info: "true"`) in the release namespace, for the NMS support bundles and drift checks, since the NMS reads no Helm release Secret. `release.json` holds the release, namespace, chart (`<name>-<version>`), appVersion, revision, render time (`renderedAt`, UTC), a SHA-256 digest of the values (`valuesDigest`) and the image of every container the chart renders (`images`, keyed `<workload>/<container>`, taken from the rendered pods themselves). `history.json` keeps up to 20 earlier `release.json` records, newest first, read back from the live ConfigMap with `lookup`; it starts empty after `helm template` or a client-side dry run. Neither holds any values content or anything from a Secret. `helm rollback` reapplies the stored manifest of the target revision, so the record and its history roll back with it.

## 7. TR-069 ACS

`fc-acs`, the TR-069 auto-configuration server, runs next to the backend when `acs.enabled` is true; a site's recipe needs nothing else, optionally `acs.southbound.loadBalancerIP`. The chart carries only what it needs before it reaches its database; everything else is configured at runtime through its API.

- **Database.** fc-acs keeps its data in database `firecell_acs` on `nms-db`, as MySQL user `acs`. Its `create-database` init container (the `nms-db` image) waits for `nms-db`, then creates the database and the user if missing and sets the user's password and privileges, on every start. Only this init container gets `database-root-password` from `backend.existingSecret`, as an environment variable; the fc-acs container and the pod volumes never see the backend Secret.
- **Secret `fc-acs`.** Generated on the first install and read back with `lookup` on every upgrade, so the values never change; kept on uninstall (`helm.sh/resource-policy: keep`). `helm template` and client-side dry runs cannot read it and show fresh random values.

| Key | Content |
|-----|---------|
| `database-password` | Password of MySQL user `acs` (32 random characters). |
| `database-url` | `mysql+pymysql://acs:<database-password>@nms-db:3306/firecell_acs`, as `FC_ACS_DATABASE_URL`. |
| `northbound-token` | Token of the northbound API (32 random characters), mounted at `/etc/fc-acs/secrets/northbound-token` (`FC_ACS_NORTHBOUND_TOKEN_FILE`). |
| `credential-key` | Key that encrypts device credentials and the TLS private key at rest in the ACS database. Losing it means re-bootstrapping every device's credentials. 48 random characters, mounted at `/etc/fc-acs/secrets/credential-key` (`FC_ACS_CREDENTIAL_KEY_FILE`). |

- **Environment.** Besides the three above, `FC_ACS_LOG_LEVEL` (`acs.logLevel`), `FC_ACS_PM_UPLOAD_BASE_URL` (`acs.pmUploadBaseUrl`, only when set), `FC_ACS_SOUTHBOUND_HTTP_PORT` (7548, or 0 when `acs.southbound.plainHttp` is false) and `FC_ACS_NMS_URL` (the `nms-api` Service, where fc-acs posts faults to the FCAPS ingest).
- **Ports and probes.** `southbound` 7547 (CWMP), `southbound-http` 7548 (plain HTTP for CPE that cannot do TLS, each one allowed in the ACS itself; only with `acs.southbound.plainHttp`) and `northbound` 8080 (API; liveness `GET /api/v1/health`, readiness `GET /api/v1/ready`). One replica, replaced with `Recreate`.
- **NMS side.** With `acs.enabled`, nms-api, nms-worker and nms-control-plane (TR-069 supervision, PM collection and sync) get `FIRECELL_NMS_NG_ACS_URL` (`http://fc-acs:8080`) and `FIRECELL_NMS_NG_ACS_TOKEN_FILE`, the northbound token mounted read-only from Secret `fc-acs` (that key only).
- **Southbound Service.** `fc-acs-southbound` is a NodePort on `acs.southbound.nodePort` (30547) and, for plain HTTP, `acs.southbound.httpNodePort` (30548) with `externalTrafficPolicy: Local`, so fc-acs sees the CPE address. With `acs.southbound.loadBalancerIP` set it is a LoadBalancer on that address (`loadBalancerIP` and the Cilium LB-IPAM annotation `lbipam.cilium.io/ips`) with `externalTrafficPolicy: Local` too: on the single-node appliance the announcing node holds the pod, and the ACS rate-limits by source address, so the CPE address must not be rewritten to the node address.
- **NetworkPolicies.** With `networkPolicy.enabled`, fc-acs accepts 8080 from the `nms-api`, `nms-worker` and `nms-control-plane` pods only and 7547 (and 7548 with `acs.southbound.plainHttp`) from anywhere, and the `nms-api` policy admits fc-acs on 8080.

## 8. Configuration Parameters

The following table lists the configurable parameters of the firecell-nms chart and their default values.

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| acs.enabled | bool | `false` | Deploy fc-acs (Deployment, Services fc-acs and fc-acs-southbound, Secret fc-acs). |
| acs.image | object | `{"digest":"","registry":"docker.io","repository":"accelleran/nms-fc-acs","tag":"v6.0.1"}` | fc-acs image. |
| acs.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| acs.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| acs.image.repository | string | `"accelleran/nms-fc-acs"` | Image repository path, including the org (kept when the registry is rewritten). |
| acs.image.tag | string | `"v6.0.1"` | Image tag. |
| acs.logLevel | string | `"info"` | Log level of fc-acs (FC_ACS_LOG_LEVEL). |
| acs.pmUploadBaseUrl | string | `""` | Base URL CPEs upload PM files to (FC_ACS_PM_UPLOAD_BASE_URL), the CPE-facing address of the plain-HTTP or CWMP listener, e.g. http://<node-ip>:<NodePort>. Empty: fc-acs builds it from each CPE's Host header, which lacks the port on some CPEs (the Askey) behind a non-default port. Minimum image: the first fc-acs release after v6.0.1 (accelleran/nms-agents#54; no tag yet); v6.0.1 ignores it. |
| acs.resources.limits.cpu | string | `"1"` |  |
| acs.resources.limits.memory | string | `"512Mi"` |  |
| acs.resources.requests.cpu | string | `"100m"` |  |
| acs.resources.requests.memory | string | `"256Mi"` |  |
| acs.southbound.httpNodePort | int | `30548` | NodePort of the plain-HTTP listener when loadBalancerIP is empty. |
| acs.southbound.loadBalancerIP | string | `""` | When set, fc-acs-southbound is a LoadBalancer on this address (loadBalancerIP and the Cilium LB-IPAM annotation) instead of a NodePort. |
| acs.southbound.nodePort | int | `30547` | NodePort of fc-acs-southbound when loadBalancerIP is empty. |
| acs.southbound.plainHttp | bool | `true` | Open the plain-HTTP listener (port 7548) for CPE that cannot do TLS; each device must still be allowed to use it in the ACS. False sets FC_ACS_SOUTHBOUND_HTTP_PORT to 0 and exposes no port 7548. |
| backend.alarmWebhookToken.secretName | string | `"nms-alarm-webhook-token"` | Secret with key `token` (one token per line, for rotation). |
| backend.api.replicas | int | `2` | API replicas (at least 2). |
| backend.api.resources.limits.cpu | string | `"1"` |  |
| backend.api.resources.limits.memory | string | `"1Gi"` |  |
| backend.api.resources.requests.cpu | string | `"100m"` |  |
| backend.api.resources.requests.memory | string | `"256Mi"` |  |
| backend.auth.caBundle | object | `{"existingSecret":"","key":"ca.crt"}` | Secret with the CA that signs Zitadel's certificate (the Gateway's), key `caBundle.key`. Empty: the system trust store. |
| backend.auth.configMap.clientIds | list | `[]` | Client ids (`client-ids-json`). Required when create. |
| backend.auth.configMap.create | bool | `false` | Render the ConfigMap from the two values below, for tests or installs without the Flux recipe. Never together with the recipe's ensure loop: both write the same ConfigMap and Helm reverts the loop's writes on upgrade. |
| backend.auth.configMap.name | string | `"nms-oidc"` | ConfigMap with the keys `project-id` (the project id the token audience must contain) and `client-ids-json` (JSON list of the client ids, azp, whose tokens are accepted). The Flux recipe's OIDC ensure loop writes it. |
| backend.auth.configMap.projectId | string | `""` | Project id (`project-id`). Required when create. |
| backend.auth.enabled | bool | `false` | Turn JWT mode on. Cannot be combined with backend.config.trustGatewayHeaders. Minimum image: the first nms-backend release after 6.0.1 (accelleran/nms-backend#139 and #284; no tag yet). 6.0.1 has no JWT mode: keep it off with 6.0.1. |
| backend.auth.introspection.cacheSeconds | int | `15` | Seconds one token's introspection answer is reused. |
| backend.auth.introspection.existingSecret | string | `""` | Secret with the API app's Zitadel JSON key under `key.json`, the key it introspects tokens with. It carries the app's client id. Required when enabled. |
| backend.auth.issuer | string | `""` | Zitadel issuer, e.g. `https://auth.<domain>`. Required when enabled. |
| backend.auth.opRevealMaxAuthAgeSeconds | int | `0` | Revealing the OP needs a sign-in at most this many seconds old. 0: no check. |
| backend.auth.userManagement.apiUrl | string | `""` | Zitadel API base URL. Empty: the issuer. |
| backend.auth.userManagement.enabled | bool | `false` | Turn the user screens on. Needs auth.enabled. |
| backend.auth.userManagement.existingSecret | string | `""` | Secret with the service account's Zitadel JSON key under `key.json`. Required when enabled. |
| backend.branding.configMap | string | `"nms-branding"` | ConfigMap where the NMS keeps the site's logos and colours (CM console Branding, /api/branding); the console's sidebar reads them through the API, and the Flux recipe's OIDC ensure loop copies them to Zitadel's sign-in pages. The chart never creates it, so upgrades keep it. nms-api may get, update and delete it, and create ConfigMaps in the namespace (Kubernetes cannot narrow create by name). Empty turns the feature off; null keeps the default. |
| backend.config.allowedWsOriginsJson | string | `"[]"` | JSON string array of allowed WebSocket origins. |
| backend.config.cmConfigMapKey | string | `"cm.json"` |  |
| backend.config.defaultPlmn | string | `"00101"` | PLMN (MCC+MNC) a new NMS starts with. Empty is not passed: an nms-backend with accelleran/nms-backend#497 then reads it from the AMF and refuses SIMs until then; the pinned 6.0.1 has no #497 and seeds "00101". |
| backend.config.defaultSnssaisJson | string | `"[]"` | JSON object array of extra S-NSSAIs given to new subscribers. |
| backend.config.jobRetentionSeconds | int | `604800` | Finished jobs older than this are deleted. 0 keeps everything. |
| backend.config.observationRetentionSeconds | int | `3600` | nf_observed rows older than this are deleted (the newest 50 per instance always stay). One row per element per reconcile pass: a week was 1.2 GB on a 14-element lab. 0 keeps everything. |
| backend.config.qosMaxRules | int | `4` |  |
| backend.config.qosReconcileIntervalSeconds | int | `30` | How often the operator's PCC rules are re-asserted on the PCF. 0 disables it. |
| backend.config.ranPmUeEnabled | bool | `true` | Per-UE PM over O1: the NMS collects the DU `ue-metrics` and CU-CP `ue-context` lists and writes the UE_MONITORING series behind the Device Performance per-UE panels and the RRC connected/idle label. Off, every UE shows as idle. Needs O1 on in the RAN, where firecell-du and firecell-cu turn the per-UE lists on by default. |
| backend.config.reconcileTimeoutSeconds | int | `15` |  |
| backend.config.retentionIntervalSeconds | int | `3600` |  |
| backend.config.seedDnnsJson | string | `"[{\"dnn\":\"oai\",\"ipv4Subnet\":\"12.1.1.0/25\",\"pduSessionType\":\"IPV4\"},{\"dnn\":\"ims\",\"ipv4Subnet\":\"14.1.1.0/25\",\"pduSessionType\":\"IPV4V6\"}]"` | DNNs a new NMS starts with, as a JSON array of `dnn`, `ipv4Subnet` and `pduSessionType`, in the order of firecell-core `coreConfig.dnns` (the order numbers them on the SMF and UPF). The default is firecell-core's default. Empty is not passed: an nms-backend with #497 then reads them from the core; 6.0.1 seeds a DNN called "default". |
| backend.config.seedSliceJson | string | `"{\"sst\":1,\"sd\":\"000001\"}"` | Slice a new NMS starts with: firecell-core's default `coreConfig.nssai[0]` and the RAN charts' `gnb.slices[0]`. Empty is not passed: an nms-backend with #497 then reads the slices from the core. |
| backend.config.southboundTimeoutSeconds | int | `6` |  |
| backend.config.trustGatewayHeaders | bool | `false` | Believe X-Forwarded-User / -Groups from oauth2-proxy. Requires networkPolicy.enabled: the backend does not check tokens on this path. Superseded by backend.auth (JWT mode); the two cannot both be on. |
| backend.controlPlane.minReadySeconds | int | `20` | Seconds the control plane must stay up before it counts as available (its probes only check that the process lives). |
| backend.controlPlane.resources.limits.cpu | string | `"1"` |  |
| backend.controlPlane.resources.limits.memory | string | `"1Gi"` |  |
| backend.controlPlane.resources.requests.cpu | string | `"100m"` |  |
| backend.controlPlane.resources.requests.memory | string | `"256Mi"` |  |
| backend.database.image | object | `{"digest":"","registry":"docker.io","repository":"library/mysql","tag":"8.4.13"}` | Backend MySQL image. |
| backend.database.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| backend.database.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| backend.database.image.repository | string | `"library/mysql"` | Image repository path, including the org (kept when the registry is rewritten). |
| backend.database.image.tag | string | `"8.4.13"` | MySQL image tag. |
| backend.database.name | string | `"firecell_nms"` | Database the backend uses; `database-url` must name it. |
| backend.database.resources.limits.cpu | string | `"2"` |  |
| backend.database.resources.limits.memory | string | `"2Gi"` |  |
| backend.database.resources.requests.cpu | string | `"200m"` |  |
| backend.database.resources.requests.memory | string | `"512Mi"` |  |
| backend.database.storage | string | `"10Gi"` | Size of PVC nms-db-data (kept on uninstall). |
| backend.database.user | string | `"nms"` | MySQL user the backend connects as, with privileges on `name` only; `database-url` must name it. Created on the database's first start. |
| backend.endpoints.extdnProbe | string | `""` | ext-dn probe sidecar for device ping (enable extDn.sidecar in firecell-5gc first), e.g. `http://oai-ext-dn.firecell-core.svc.cluster.local:8080`. Empty: the ping routes answer 503. |
| backend.endpoints.ims | string | `""` | IMS API. Empty: `http://ims.<rbac.coreNamespace>.svc.cluster.local:8080`. |
| backend.endpoints.pcf | string | `""` | PCF API. Empty: `http://oai-pcf.<rbac.coreNamespace>.svc.cluster.local:8080`. |
| backend.endpoints.udm | string | `""` | UDM API (Nudm_UECM dereg-amf: a locked or deleted SIM is deregistered from the AMF). Empty: `http://oai-udm.<rbac.coreNamespace>.svc.cluster.local:8080`. Minimum image: the first nms-backend release after 6.0.1 (accelleran/nms-backend#297; no tag yet); 6.0.1 ignores it. |
| backend.endpoints.udr | string | `""` | UDR provisioning API. Empty: `http://oai-udr.<rbac.coreNamespace>.svc.cluster.local:8080`. |
| backend.endpoints.victoria | string | `""` | Where PM reports and alarm gauges are written. Empty: the in-chart VictoriaMetrics. Grafana alert rules read core_alarm_active from here and post to /api/alarms/webhook, so without it no alarm arrives. |
| backend.existingSecret | string | `"nms-secrets"` | Secret with the backend credentials, created before install; the chart never creates it. Required keys: `database-root-password`, `database-password`, `database-url`, `network-name`, `op`, `api-tokens-json`, `default-admin-user`, `default-admin-password` (see README). |
| backend.extraEnv | list | `[]` | Extra environment (EnvVar list) for the API, worker and control plane, e.g. FIRECELL_NMS_NG_ALARM_REASSERT_INTERVAL. |
| backend.image | object | `{"digest":"","registry":"docker.io","repository":"accelleran/nms-backend","tag":"6.0.1"}` | Backend image (API, worker, control plane, migration and bootstrap). |
| backend.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| backend.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| backend.image.repository | string | `"accelleran/nms-backend"` | Image repository path, including the org (kept when the registry is rewritten). |
| backend.image.tag | string | `"6.0.1"` | Image tag. |
| backend.initResources | object | `{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"50m","memory":"128Mi"}}` | Resources of the check-schema, migrate, bootstrap and wait-for-schema init containers. |
| backend.o1.netconf.defaultFallback | bool | `nil` | O1_NETCONF_DEFAULT_FALLBACK (true or false): lets the backend reach elements that have not taken the NMS's key yet. Set false once every element has it; also changeable at runtime (PUT /api/settings). Unset: the backend default, true. |
| backend.o1.netconf.existingSecret | string | `""` | Password login, for elements that cannot take a key; needs key.source none. An existing Secret in the NMS namespace (a quoted string) with keys `username` and `password`, the same values as the RAN namespace's Secret. Rendered as O1_NETCONF_USER and O1_NETCONF_PASSWORD into the API, worker and control plane, which read them at start only: restart the backend after changing the Secret. |
| backend.o1.netconf.hostKeyStore | string | `""` | O1_NETCONF_HOSTKEY_STORE: where the backend pins the elements' SSH host keys: db (kept across restarts, a changed key is accepted in the CM console) or tmp (each pod's /tmp). Empty: the backend default, db. |
| backend.o1.netconf.key.existingSecret | string | `""` | With source existingSecret: the Secret in the NMS namespace (a quoted string) whose key `private-key` holds a private key without a passphrase: ed25519 in OpenSSH format, or ECDSA in OpenSSH or PEM format. |
| backend.o1.netconf.key.source | string | `"helm"` | Where the NMS's private key for the O1 NETCONF login comes from. helm: the chart makes an ECDSA P-256 key on the first install (Secret nms-o1-netconf-key), keeps it on upgrades and on uninstall, and puts the public half in ConfigMap nms-o1-netconf-public-key, key `authorized_keys`, as the firecell-du / firecell-cu Secret takes it. existingSecret: the Secret named below. none: no key; the backend logs in with a password. `helm template` cannot read the cluster, so each render makes a new key: use existingSecret with a tool that applies rendered manifests. Needs a backend newer than 6.0.1. |
| backend.o1.netconf.optional | bool | `false` | Whether the backend pods may start without the Secret named in `key.existingSecret` or `existingSecret`, or without its keys (true or false). false: they do not start, so a typo is seen at once. true: they start without it, and elements without the key are reached as before the key. |
| backend.progressDeadlineSeconds | int | `1200` | Rollout deadline of the API and worker Deployments. New pods wait for the old control plane to stop and the migration to finish, so it must exceed terminationGracePeriodSeconds plus the migration time. Keep the Helm / HelmRelease timeout above it. |
| backend.sbi.clientCertSecret | string | `"sbi-tls-nms"` | The Secret firecell-core writes (its nms.sbiClientCert.secretName). Minimum image: the first nms-backend release after 6.0.1 (accelleran/nms-backend#401; no tag yet). 6.0.1 ignores the mount. |
| backend.terminationGracePeriodSeconds | int | `660` | Longer than the backend's slowest lifecycle operation (600s), so workers and the control plane can finish in-flight work after SIGTERM. On an image change the new control plane, and so the migration, starts only after the old one has stopped: up to this long. |
| backend.worker.minReadySeconds | int | `20` | Seconds a new worker must stay up before it counts as available (its probes only check that the process lives). |
| backend.worker.replicas | int | `1` | Worker replicas (at least 1). |
| backend.worker.resources.limits.cpu | string | `"1"` |  |
| backend.worker.resources.limits.memory | string | `"1Gi"` |  |
| backend.worker.resources.requests.cpu | string | `"100m"` |  |
| backend.worker.resources.requests.memory | string | `"256Mi"` |  |
| backend.worker.threads | int | `4` | Job threads per worker. |
| front.backendUrl | string | `""` | Where nginx sends /api/. Empty: the in-chart nms-api Service. |
| front.cmUrl | string | `""` | Where nginx sends /nms-cm/ (the CM console). Empty: the backend's built-in console, `<nms-api>/ui`. |
| front.grafanaUrl | string | `""` | External Grafana base URL (the chart has no Grafana of its own). The UI links to <origin>/grafana/...; /grafana/ redirects there, path and query intact. Empty leaves the location out. |
| front.image | object | `{"digest":"","registry":"docker.io","repository":"accelleran/nms-frontend","tag":"6.0.1"}` | NMS frontend (nginx) image. Needs a CM-enabled build that talks to the new backend. |
| front.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| front.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| front.image.repository | string | `"accelleran/nms-frontend"` | Image repository path, including the org (kept when the registry is rewritten). |
| front.image.tag | string | `"6.0.1"` | Image tag. |
| front.metricsUrl | string | `""` | VictoriaMetrics base URL for the Device Performance charts (/metrics-api/query and /metrics-api/query_range -> <metricsUrl>/api/v1/query(_range); every other /metrics-api/ path is 404). Empty: the in-chart VictoriaMetrics. |
| front.replicas | int | `1` | nms-front replicas (stateless nginx). 2 with spread "required" on a site with two servers that take management pods. |
| front.resources.limits.cpu | string | `"200m"` |  |
| front.resources.limits.memory | string | `"128Mi"` |  |
| front.resources.requests.cpu | string | `"50m"` |  |
| front.resources.requests.memory | string | `"64Mi"` |  |
| global.imagePullPolicy | string | `"IfNotPresent"` | Pull policy of every image in the chart. |
| global.imagePullSecrets | list | `[]` | Pull secrets of every pod in the chart, e.g. `[{name: ghcr-pull}]`. |
| global.imageRegistry | string | `""` | Registry (host[:port][/path]) replacing every image's registry, keeping its repository path. Empty: each image's own registry. |
| global.storageClass | string | `"local-path"` | StorageClass of every PVC. Must be non-empty: omitting storageClassName lets the API inject the default StorageClass, and Helm upgrades then try to unset it (immutable field). |
| networkPolicy.enabled | bool | `false` | Restrict who reaches the API (nms-api, port 8080), nms-front (port 80) and, with acs.enabled, fc-acs (port 8080). Needed for backend.config.trustGatewayHeaders. |
| networkPolicy.extraFrom | list | `[]` | More NetworkPolicyPeers allowed to the API besides nms-front, oauth2-proxy and rbac.coreNamespace: the Grafana that posts alerts to /api/alarms/webhook, the platform monitor that pushes FCAPS, host-network NFs (node addresses). Admitted on 8080 and on 8443 (MnS notifications over mutual TLS). |
| networkPolicy.frontExtraFrom | list | `[]` | More NetworkPolicyPeers allowed to nms-front besides oauth2-proxy, e.g. a landing page that probes /healthz. |
| networkPolicy.oauth2ProxyLabel | string | `"oauth2-proxy"` | app.kubernetes.io/name label of the oauth2-proxy pods in this namespace. |
| rbac.coreNamespace | string | `"firecell-core"` | Namespace of the 5GC NFs: CM intent ConfigMaps, the default southbound URLs and the NetworkPolicy. The chart renders nothing there, so it need not exist yet; the core chart grants the access (see the README). |
| rbac.ranNamespace | string | `""` | Namespace of all the CU-CPs, CU-UPs and DUs when they do not run in coreNamespace. When set, RAN-domain elements are rolled there. The chart renders nothing there; the RAN charts grant the access. |
| spread | string | `"preferred"` | disable-eviction). Kept on purpose (MG-2: x2 + PDB); recorded as AD-27, to discuss. FIXME(limitation): 2 nms-worker replicas (backend.worker.replicas) assume the worker's job claims (DB lease, skip_locked) are safe with two workers; not yet proven (LLD-MGMT-PLANE-HA NI-3, product question in accelleran/helm-charts#1979). |
| supportLogs.bundles.dir | string | `"/var/lib/nms/bundles"` | Where the worker builds a bundle (an emptyDir). |
| supportLogs.bundles.scratchSizeLimit | string | `"5Gi"` | Size limit of that emptyDir. A bundle is at most 2 GiB before compression by default, written once uncompressed and once packed. |
| supportLogs.bundles.storeMaxBytes | int | `1073741824` | Finished bundles kept in the database together, in bytes; the oldest go first. Each also expires after a day. |
| supportLogs.logStore.namespace | string | `"firecell-logs"` | Namespace of the per-node log stores. |
| supportLogs.logStore.port | int | `9428` | Port of every store. |
| supportLogs.logStore.service | string | `"vlogs-node"` | Headless Service of the stores; the backend reads its EndpointSlices to find the store of each node. |
| supportLogs.retention.configMap | string | `"firecell-node-logs-overrides"` | ConfigMap the backend writes store retention overrides to (the platform's logs stage substitutes it into the store flags). |
| supportLogs.retention.configMapNamespace | string | `"flux-system"` | Namespace of that ConfigMap. |
| victoriaMetrics.image | object | `{"digest":"","registry":"docker.io","repository":"victoriametrics/victoria-metrics","tag":"v1.158.0"}` | VictoriaMetrics image. |
| victoriaMetrics.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| victoriaMetrics.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| victoriaMetrics.image.repository | string | `"victoriametrics/victoria-metrics"` | Image repository path, including the org (kept when the registry is rewritten). |
| victoriaMetrics.image.tag | string | `"v1.158.0"` | VictoriaMetrics image tag. |
| victoriaMetrics.maxConcurrentInserts | int | `16` |  |
| victoriaMetrics.maxLabelsPerTimeseries | int | `50` |  |
| victoriaMetrics.resources.limits.cpu | string | `"500m"` |  |
| victoriaMetrics.resources.limits.memory | string | `"1Gi"` |  |
| victoriaMetrics.resources.requests.cpu | string | `"100m"` |  |
| victoriaMetrics.resources.requests.memory | string | `"256Mi"` |  |
| victoriaMetrics.retentionPeriod | string | `"7d"` |  |
| victoriaMetrics.searchLatencyOffset | string | `""` | How far back from now a query stops (VictoriaMetrics -search.latencyOffset). Empty: VictoriaMetrics' default, 30s, which hides the newest 30 s of samples from every query, so every Grafana alarm rule sees a change about 30 s late. The NMS writes its samples directly (no scrape delay), so a few seconds are enough; the installer sets it (for example "5s"). |
| victoriaMetrics.storage | string | `"20Gi"` | Size of PVC nms-vm-data. |

## 9. Upgrading from 0.1.x

There is no in-place upgrade from 0.1.x: uninstall the 0.1.x release and install this chart fresh. Nothing is migrated from the 0.1.x database.

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
