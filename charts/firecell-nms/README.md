# firecell-nms

![Version: 0.2.1](https://img.shields.io/badge/Version-0.2.1-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 6.0.0](https://img.shields.io/badge/AppVersion-6.0.0-informational?style=flat-square)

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
```

Until a chart carries these, the NMS sees no pods in that namespace (element readiness is unknown), and its CM writes, support bundles and lifecycle operations there fail with Forbidden.

### 2.2 O1 NETCONF Login

The backend logs in to the NETCONF (O1) server of every DU, CU-CP and CU-UP as `O1_NETCONF_USER` / `O1_NETCONF_PASSWORD`, by default the built-in lab login. When the RAN elements take their login from a Secret (firecell-du / firecell-cu `o1.netconf.existingSecret`; recommended: one Secret per RAN namespace, one site-wide credential), give the NMS the same credential with `backend.o1.netconf.existingSecret`. The API, worker and control plane then get both variables from that Secret (`secretKeyRef`, keys `username` and `password`, as in the RAN Secret).

```sh
pw="$(openssl rand -base64 24)"
# every namespace with RAN elements (e.g. firecell-oran firecell-oran2), plus the NMS namespace
for ns in <ran-namespace> [<ran-namespace-2> ...] firecell-nms; do
  kubectl -n "$ns" create secret generic o1-netconf \
    --from-literal=username=nms --from-literal=password="$pw"
done
# then: --set backend.o1.netconf.existingSecret=o1-netconf
```

- **Backend before nms-backend#286 (6.0.1 and older).** It has one password login and nothing else: no previous password, no lab-login fallback, no key login, host-key pins in each pod's `/tmp`. Set this value on such a backend only when every element moves to the Secret in the same maintenance window.
- **One credential, a copy per namespace.** The NMS has one login for every element of the site, so every RAN namespace and the NMS release namespace hold a copy of the same Secret, with the same `username` and `password`. The chart reads neither and cannot compare them; a mismatch shows as failed NETCONF logins (`nms-o1-auth-failed`).
- **Encrypt Secrets at rest.** These Secrets hold the O1 login of every element: enable etcd encryption at rest for Secrets on the cluster (SRCS SEC-CTL-PASS-4), and limit who may read Secrets in these namespaces.
- **The Secret must exist.** `username` and `password` (and the `keySecret` Secret with `private-key`) are required by default (`backend.o1.netconf.optional: false`): a missing or mistyped Secret, or a missing key, keeps the API, worker and control plane pods from starting (`CreateContainerConfigError`, or `ContainerCreating` for the key volume), rather than leaving a Ready NMS on the built-in lab login. Helm itself does not check the Secrets. `previous-password` is always optional.
- **`optional: true`** lets the pods start without them, so core, subscriber and alarm management keep running; the backend then falls back to the next login (the built-in lab login at the end). Use it only if the NMS must come up before the Secrets exist, and check `kubectl -n <nms-namespace> get secret <name>` and the backend log ("O1 NETCONF key file ...") after setting the values.
- **Enable it only with the RAN side in place.** Set these values only when the RAN charts and images that read the element Secret (firecell-du / firecell-cu `o1.netconf.existingSecret`, helm-charts#1948, and an accelleran/ocudu#724 image) are on the cluster, and with a backend that has nms-backend#286 for the key, previous password, fallback and host-key store values.
- **Clear password, not a hash.** The Secret holds the clear password, not a `$6$`/`$5$` crypt hash (the element accepts one; the backend would send the hash itself). An element whose Secret also has `authorized_keys` accepts only the keys: give the NMS a key with `keySecret` then.
- **Elements not moved yet.** An element still on the lab login (an image without accelleran/ocudu#724, or `requireSecret: false`) is reached with the built-in lab login while `defaultFallback` is on (the backend default). Turn it off (`defaultFallback: false`) once every element has its Secret: while it is on, an element first contacted with the lab login is pinned on it.
- **Not in `extraEnv` too.** The chart refuses, in `backend.extraEnv`, what these values set: `O1_NETCONF_USER`, `O1_NETCONF_PASSWORD` and `O1_NETCONF_PASSWORD_PREVIOUS` with `existingSecret`; `O1_NETCONF_KEY_FILE` with `keySecret`; `O1_NETCONF_DEFAULT_FALLBACK` with `defaultFallback`; `O1_NETCONF_HOSTKEY_STORE` with `hostKeyStore`.
- **Restart after a password change.** The user and passwords are environment values read at start, and the chart puts no checksum on the Secret, so a change rolls no pod: restart the backend (`kubectl -n <nms-namespace> rollout restart deployment/nms-api deployment/nms-worker statefulset/nms-control-plane`). The key file (`keySecret`) is read at every login and needs no restart.
- **Key-based login (recommended for production).** With `backend.o1.netconf.keySecret` the NMS logs in with its own private key (key `private-key`, unencrypted ed25519 or ECDSA), and each DU/CU Secret carries only the NMS public key in `authorized_keys`: a leaked RAN Secret gives no access. A usable key replaces the `password` of `existingSecret`: the backend tries the key, then `previous-password` and the lab login (while `defaultFallback` is on), but not `password`. To move a site from the password to the key without a gap, also put the current password in `previous-password` until every element has the NMS public key in `authorized_keys`; otherwise an element without the key refuses every login the NMS tries. The key logs in as `O1_NETCONF_USER`: the `username` of `existingSecret`, else the built-in user. For a key-only setup with another user, set `O1_NETCONF_USER` in `backend.extraEnv`, or use `existingSecret` with `username` and `password` (both keys are required while `optional` is false). A key Secret that holds no usable key (not a private key, a passphrase, RSA), or a missing one with `optional: true`, is skipped with an ERROR in the backend log, and the password logins (`password`, `previous-password`, the lab login while `defaultFallback` is on) are tried instead. Generating the NMS key pair and copying the public key into every RAN namespace is probably a site deployment (galaxy) step; not settled yet. Needs nms-backend#286.
- **Rotation without a gap** (nms-backend#286): put the old password in key `previous-password` of the same Secret, restart the backend, then move the elements one by one; remove the key afterwards. The backend tries the login that last worked first, then the current, the previous and (while `defaultFallback` is not false) the lab login. The login that last worked is kept per process, so a rolling restart forgets it: keep `previous-password` until every element has moved. For keys: list the old and the new public key in `authorized_keys`, restart the elements, switch `keySecret` to the new key, then drop the old line.
- **Host keys.** With nms-backend#286 and `hostKeyStore: db` (its default) the backend pins each element's SSH host key in its database after the first successful login, and keeps the pins across restarts. A changed key is refused before any login is sent and raises `nms-o1-host-key-changed`; it is accepted by its exact fingerprint in the CM console (element page, O1 access) after comparing it with the element's log line "SSH host key in use". The RC2 build key that several elements shared is re-pinned on its own when they move to an RC3 image (accelleran/ocudu#724) and its own ECDSA key. With `hostKeyStore: tmp`, or a backend without nms-backend#286, the pins live in each pod's `/tmp` and a changed key is refused until the backend pods restart.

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

Bootstrap seeds the catalogue only when it is empty: `backend.config.seedDnnsJson` and `seedSliceJson` matter on the first install only.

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

- **Migrations run once, before new pods serve.** On an upgrade that changes the backend image, the old control plane stops first. That takes up to `backend.terminationGracePeriodSeconds` (660s by default), while it finishes in-flight work. The new control plane then migrates. New API and worker pods wait for the migrated schema; until then the old pods keep serving.
- **Timeouts.** New API and worker pods can wait for the grace period plus the migration, so their rollout deadline (`backend.progressDeadlineSeconds`, 1200s) must exceed the grace period; the chart refuses to render otherwise. Give `helm upgrade --timeout`, or the HelmRelease `spec.timeout`, at least 20m with the defaults, and more if you raise either value.
- **Rolling the image back across a migration needs a manual schema downgrade.** The backend starts only on exactly its own head revision. An older image on a newer schema stops in `check-schema` / `wait-for-schema`, with `database is at migration <rev>, ahead of this image (head <old head>)`, and stays down. The API pods of the newer image keep serving: with two replicas, the rollout cannot take one away. Downgrade the schema with the newer image, from one of those pods; the older pods then start on their next retry:

  ```sh
  kubectl -n firecell-nms exec deploy/nms-api -c api -- python -c \
    'import os; from nms_backend.platform.migrations import downgrade; downgrade(os.environ["FIRECELL_NMS_NG_DATABASE_URL"], "<old head>")'
  ```

  A downgrade can drop data that the newer schema added. Back up `nms-db-data` first.
- **Keep Flux upgrade remediation off** (`spec.upgrade.remediation`, off by default). An automatic rollback after a failed upgrade that migrated would hit exactly this case. This holds until the backend adopts expand/contract migrations and a compatibility check, instead of exact-head equality.

## 5. Gateway Identity

Behind oauth2-proxy, set `backend.config.trustGatewayHeaders=true` and `networkPolicy.enabled=true` (the first without the second fails the render). The backend then believes `X-Forwarded-User` / `-Groups` without checking a token, so the NetworkPolicies decide who can send them:

- `nms-api`: port 8080 from `nms-front`, oauth2-proxy (`app.kubernetes.io/name: <networkPolicy.oauth2ProxyLabel>`), every pod in `rbac.coreNamespace` (NFs post FCAPS notifications without a token) and `networkPolicy.extraFrom`. Add the Grafana that posts alerts and the platform monitor there.
- `nms-front`: port 80 from oauth2-proxy and `networkPolicy.frontExtraFrom`. nginx forwards the identity headers, so it is closed too.

Anything else that connects to `nms-front` or `nms-api` directly, such as a readiness probe from another namespace, needs its own entry in `frontExtraFrom` or `extraFrom`. It must not pass a client's `X-Forwarded-*` headers along.

Roles come only from `X-Forwarded-Groups`. The backend reads it as a JSON object whose keys are the role names, which is the shape of Zitadel's project roles claim (`urn:zitadel:iam:org:project:roles`), for example `{"operator": {"<org-id>": "<domain>"}}`:

- Reads need only an authenticated user. Writes need the `operator` role.
- A missing, empty or malformed header means no roles, so every write answers 403 `this action needs the 'operator' role`, even for a Zitadel admin.
- For the header to carry roles, users need a grant of the project's roles in Zitadel, Zitadel has to put the roles claim into the token (assert roles on authentication), and oauth2-proxy has to read that claim as its groups (`oidc_groups_claim`).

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

- **Environment.** Besides the three above, `FC_ACS_LOG_LEVEL` (`acs.logLevel`), `FC_ACS_SOUTHBOUND_HTTP_PORT` (7548, or 0 when `acs.southbound.plainHttp` is false) and `FC_ACS_NMS_URL` (the `nms-api` Service, where fc-acs posts faults to the FCAPS ingest).
- **Ports and probes.** `southbound` 7547 (CWMP), `southbound-http` 7548 (plain HTTP for CPE that cannot do TLS, each one allowed in the ACS itself; only with `acs.southbound.plainHttp`) and `northbound` 8080 (API; liveness `GET /api/v1/health`, readiness `GET /api/v1/ready`). One replica, replaced with `Recreate`.
- **NMS side.** With `acs.enabled`, nms-api, nms-worker and nms-control-plane (TR-069 supervision, PM collection and sync) get `FIRECELL_NMS_NG_ACS_URL` (`http://fc-acs:8080`) and `FIRECELL_NMS_NG_ACS_TOKEN_FILE`, the northbound token mounted read-only from Secret `fc-acs` (that key only).
- **Southbound Service.** `fc-acs-southbound` is a NodePort on `acs.southbound.nodePort` (30547) and, for plain HTTP, `acs.southbound.httpNodePort` (30548) with `externalTrafficPolicy: Local`, so fc-acs sees the CPE address. With `acs.southbound.loadBalancerIP` set it is a LoadBalancer on that address (`loadBalancerIP` and the Cilium LB-IPAM annotation `lbipam.cilium.io/ips`) with `externalTrafficPolicy: Local` too: on the single-node appliance the announcing node holds the pod, and the ACS rate-limits by source address, so the CPE address must not be rewritten to the node address.
- **NetworkPolicies.** With `networkPolicy.enabled`, fc-acs accepts 8080 from the `nms-api`, `nms-worker` and `nms-control-plane` pods only and 7547 (and 7548 with `acs.southbound.plainHttp`) from anywhere, and the `nms-api` policy admits fc-acs on 8080.

## 8. Configuration Parameters

The following table lists the configurable parameters of the firecell-nms chart and their default values.

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| acs.enabled | bool | `false` | Deploy fc-acs (Deployment, Services fc-acs and fc-acs-southbound, Secret fc-acs). |
| acs.image | object | `{"digest":"","registry":"docker.io","repository":"accelleran/nms-fc-acs","tag":"6.0.0"}` | fc-acs image. |
| acs.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| acs.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| acs.image.repository | string | `"accelleran/nms-fc-acs"` | Image repository path, including the org (kept when the registry is rewritten). |
| acs.image.tag | string | `"6.0.0"` | Image tag. |
| acs.logLevel | string | `"info"` | Log level of fc-acs (FC_ACS_LOG_LEVEL). |
| acs.resources.limits.cpu | string | `"1"` |  |
| acs.resources.limits.memory | string | `"512Mi"` |  |
| acs.resources.requests.cpu | string | `"100m"` |  |
| acs.resources.requests.memory | string | `"256Mi"` |  |
| acs.southbound.httpNodePort | int | `30548` | NodePort of the plain-HTTP listener when loadBalancerIP is empty. |
| acs.southbound.loadBalancerIP | string | `""` | When set, fc-acs-southbound is a LoadBalancer on this address (loadBalancerIP and the Cilium LB-IPAM annotation) instead of a NodePort. |
| acs.southbound.nodePort | int | `30547` | NodePort of fc-acs-southbound when loadBalancerIP is empty. |
| acs.southbound.plainHttp | bool | `true` | Open the plain-HTTP listener (port 7548) for CPE that cannot do TLS; each device must still be allowed to use it in the ACS. False sets FC_ACS_SOUTHBOUND_HTTP_PORT to 0 and exposes no port 7548. |
| backend.api.replicas | int | `2` | API replicas (at least 2). |
| backend.api.resources.limits.cpu | string | `"1"` |  |
| backend.api.resources.limits.memory | string | `"1Gi"` |  |
| backend.api.resources.requests.cpu | string | `"100m"` |  |
| backend.api.resources.requests.memory | string | `"256Mi"` |  |
| backend.branding.configMap | string | `"nms-branding"` | ConfigMap where the NMS keeps the site's logos and colours (CM console Branding, /api/branding); the console's sidebar reads them through the API, and the Flux recipe's OIDC ensure loop copies them to Zitadel's sign-in pages. The chart never creates it, so upgrades keep it. nms-api may get, update and delete it, and create ConfigMaps in the namespace (Kubernetes cannot narrow create by name). Empty turns the feature off. |
| backend.config.allowedWsOriginsJson | string | `"[]"` | JSON string array of allowed WebSocket origins. |
| backend.config.cmConfigMapKey | string | `"cm.json"` |  |
| backend.config.defaultPlmn | string | `"00101"` |  |
| backend.config.defaultSnssaisJson | string | `"[]"` | JSON object array of extra S-NSSAIs given to new subscribers. |
| backend.config.jobRetentionSeconds | int | `604800` | Finished jobs older than this are deleted. 0 keeps everything. |
| backend.config.observationRetentionSeconds | int | `3600` | nf_observed rows older than this are deleted (the newest 50 per instance always stay). One row per element per reconcile pass: a week was 1.2 GB on a 14-element lab. 0 keeps everything. |
| backend.config.qosMaxRules | int | `4` |  |
| backend.config.qosReconcileIntervalSeconds | int | `30` | How often the operator's PCC rules are re-asserted on the PCF. 0 disables it. |
| backend.config.reconcileTimeoutSeconds | int | `15` |  |
| backend.config.retentionIntervalSeconds | int | `3600` |  |
| backend.config.seedDnnsJson | string | `"[{\"dnn\":\"oai\",\"ipv4Subnet\":\"12.1.1.0/25\",\"pduSessionType\":\"IPV4\"},{\"dnn\":\"ims\",\"ipv4Subnet\":\"14.1.1.0/25\",\"pduSessionType\":\"IPV4V6\"}]"` | Level-1 "Data network" instances the bootstrap seeds on an EMPTY catalogue, in the order of firecell-core `coreConfig.dnns` (the order numbers the instances, and the SMF and UPF number their DNNs the same way). The default is firecell-core's default. Change both together. Empty keeps the backend's built-in seed (a DNN called "default"). |
| backend.config.seedSliceJson | string | `"{\"sst\":1,\"sd\":\"000001\"}"` | The first slice the bootstrap seeds: firecell-core's default `coreConfig.nssai[0]` and the RAN charts' `gnb.slices[0]`. |
| backend.config.southboundTimeoutSeconds | int | `6` |  |
| backend.config.trustGatewayHeaders | bool | `false` | Believe X-Forwarded-User / -Groups from oauth2-proxy. Requires networkPolicy.enabled: the backend does not check tokens on this path. |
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
| backend.endpoints.udr | string | `""` | UDR provisioning API. Empty: `http://oai-udr.<rbac.coreNamespace>.svc.cluster.local:8080`. |
| backend.endpoints.victoria | string | `""` | Where PM reports and alarm gauges are written. Empty: the in-chart VictoriaMetrics. Grafana alert rules read core_alarm_active from here and post to /api/alarms/webhook, so without it no alarm arrives. |
| backend.existingSecret | string | `"nms-secrets"` | Secret with the backend credentials, created before install; the chart never creates it. Required keys: `database-root-password`, `database-password`, `database-url`, `network-name`, `op`, `api-tokens-json`, `default-admin-user`, `default-admin-password` (see README). |
| backend.extraEnv | list | `[]` | Extra environment (EnvVar list) for the API, worker and control plane, e.g. FIRECELL_NMS_NG_ALARM_REASSERT_INTERVAL. |
| backend.image | object | `{"digest":"","registry":"docker.io","repository":"accelleran/nms-backend","tag":"6.0.0"}` | Backend image (API, worker, control plane, migration and bootstrap). |
| backend.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| backend.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| backend.image.repository | string | `"accelleran/nms-backend"` | Image repository path, including the org (kept when the registry is rewritten). |
| backend.image.tag | string | `"6.0.0"` | Image tag. |
| backend.initResources | object | `{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"50m","memory":"128Mi"}}` | Resources of the check-schema, migrate, bootstrap and wait-for-schema init containers. |
| backend.o1.netconf.defaultFallback | bool | `nil` | O1_NETCONF_DEFAULT_FALLBACK (true or false): the backend tries the built-in lab login last, for elements that have not taken the site credential yet. Unset: the backend default, true (RC3). Turn it off once every element uses the site credential; also changeable at runtime (PUT /api/settings). Needs nms-backend#286. |
| backend.o1.netconf.existingSecret | string | `""` | Existing Secret in the NMS namespace (a quoted string) with keys `username` and `password`, the same values as the RAN namespace's Secret (Secrets are namespaced, so it is a copy). Both keys are required unless `optional` is true: a missing Secret or key stops the backend pods (CreateContainerConfigError) rather than leaving the NMS on the lab login. Rendered as O1_NETCONF_USER and O1_NETCONF_PASSWORD into the API, worker and control plane; do not also set those in extraEnv. Read at start only: restart the backend after changing the Secret. Optional key `previous-password` (O1_NETCONF_PASSWORD_PREVIOUS, needs nms-backend#286): the password before a rotation, tried after the current one until every element has moved. Empty: what extraEnv sets, else the backend's built-in lab login. |
| backend.o1.netconf.hostKeyStore | string | `""` | O1_NETCONF_HOSTKEY_STORE: where the backend pins the elements' SSH host keys: db (kept across restarts, a changed key is accepted in the CM console) or tmp (each pod's /tmp, as before). Empty: the backend default, db. Needs nms-backend#286. |
| backend.o1.netconf.keySecret | string | `""` | Existing Secret in the NMS namespace (a quoted string) with key `private-key`: the NMS's ed25519 or ECDSA private key for key-based login (recommended for production: the RAN Secrets then carry only the public key in `authorized_keys`). Mounted read-only at /etc/firecell-nms/o1-netconf-key and passed as O1_NETCONF_KEY_FILE, the global credential tried first. A usable key replaces the password of `existingSecret`: the backend then tries the key, `previous-password` and, while the fallback is on, the lab login, not `password`. To move from the password to the key, also put the current password in `previous-password` until every element has the public key. The key logs in as O1_NETCONF_USER: the `username` of `existingSecret`, else the built-in user (for another user without `existingSecret`, set O1_NETCONF_USER in extraEnv). Required unless `optional` is true; a Secret whose key is unusable (RSA, passphrase, not a key) is skipped with an ERROR in the backend log. Read at every login, no restart needed. Needs a backend with nms-backend#286 (key login). |
| backend.o1.netconf.optional | bool | `false` | Whether the backend pods may start without the `existingSecret` or `keySecret` Secret or their keys (true or false). false (the default): they do not start, so a typo is seen at once. true: they start (core, subscriber and alarm management keep running) and the backend falls back to the next login, the built-in lab login at the end. |
| backend.progressDeadlineSeconds | int | `1200` | Rollout deadline of the API and worker Deployments. New pods wait for the old control plane to stop and the migration to finish, so it must exceed terminationGracePeriodSeconds plus the migration time. Keep the Helm / HelmRelease timeout above it. |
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
| front.image | object | `{"digest":"","registry":"docker.io","repository":"accelleran/nms-frontend","tag":"6.0.0"}` | NMS frontend (nginx) image. Needs a CM-enabled build that talks to the new backend. |
| front.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| front.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| front.image.repository | string | `"accelleran/nms-frontend"` | Image repository path, including the org (kept when the registry is rewritten). |
| front.image.tag | string | `"6.0.0"` | Image tag. |
| front.metricsUrl | string | `""` | VictoriaMetrics base URL for the Device Performance charts (/metrics-api/ -> <metricsUrl>/api/v1/). Empty: the in-chart VictoriaMetrics. |
| front.resources.limits.cpu | string | `"200m"` |  |
| front.resources.limits.memory | string | `"128Mi"` |  |
| front.resources.requests.cpu | string | `"50m"` |  |
| front.resources.requests.memory | string | `"64Mi"` |  |
| global.imagePullPolicy | string | `"IfNotPresent"` | Pull policy of every image in the chart. |
| global.imagePullSecrets | list | `[]` | Pull secrets of every pod in the chart, e.g. `[{name: ghcr-pull}]`. |
| global.imageRegistry | string | `""` | Registry (host[:port][/path]) replacing every image's registry, keeping its repository path. Empty: each image's own registry. |
| global.storageClass | string | `"local-path"` | StorageClass of every PVC. Must be non-empty: omitting storageClassName lets the API inject the default StorageClass, and Helm upgrades then try to unset it (immutable field). |
| networkPolicy.enabled | bool | `false` | Restrict who reaches the API (nms-api, port 8080), nms-front (port 80) and, with acs.enabled, fc-acs (port 8080). Needed for backend.config.trustGatewayHeaders. |
| networkPolicy.extraFrom | list | `[]` | More NetworkPolicyPeers allowed to the API besides nms-front, oauth2-proxy and rbac.coreNamespace: the Grafana that posts alerts to /api/alarms/webhook, the platform monitor that pushes FCAPS. |
| networkPolicy.frontExtraFrom | list | `[]` | More NetworkPolicyPeers allowed to nms-front besides oauth2-proxy, e.g. a landing page that probes /healthz. |
| networkPolicy.oauth2ProxyLabel | string | `"oauth2-proxy"` | app.kubernetes.io/name label of the oauth2-proxy pods in this namespace. |
| rbac.coreNamespace | string | `"firecell-core"` | Namespace of the 5GC NFs: CM intent ConfigMaps, the default southbound URLs and the NetworkPolicy. The chart renders nothing there, so it need not exist yet; the core chart grants the access (see the README). |
| rbac.ranNamespace | string | `""` | Namespace of all the CU-CPs, CU-UPs and DUs when they do not run in coreNamespace. When set, RAN-domain elements are rolled there. The chart renders nothing there; the RAN charts grant the access. |
| supportLogs.bundles.dir | string | `"/var/lib/nms/bundles"` | Where the worker builds a bundle (an emptyDir). |
| supportLogs.bundles.scratchSizeLimit | string | `"5Gi"` | Size limit of that emptyDir. A bundle is at most 2 GiB before compression by default, written once uncompressed and once packed. |
| supportLogs.bundles.storeMaxBytes | int | `1073741824` | Finished bundles kept in the database together, in bytes; the oldest go first. Each also expires after a day. |
| supportLogs.logStore.namespace | string | `"firecell-logs"` | Namespace of the per-node log stores. |
| supportLogs.logStore.port | int | `9428` | Port of every store. |
| supportLogs.logStore.service | string | `"vlogs-node"` | Headless Service of the stores; the backend reads its EndpointSlices to find the store of each node. |
| supportLogs.retention.configMap | string | `"firecell-node-logs-overrides"` | ConfigMap the backend writes store retention overrides to (the platform's logs stage substitutes it into the store flags). |
| supportLogs.retention.configMapNamespace | string | `"flux-system"` | Namespace of that ConfigMap. |
| victoriaMetrics.image | object | `{"digest":"","registry":"docker.io","repository":"victoriametrics/victoria-metrics","tag":"v1.156.0"}` | VictoriaMetrics image. |
| victoriaMetrics.image.digest | string | `""` | Optional. When set, used as registry/repository@digest instead of :tag. |
| victoriaMetrics.image.registry | string | `"docker.io"` | Image registry host. Replaced by global.imageRegistry when set. |
| victoriaMetrics.image.repository | string | `"victoriametrics/victoria-metrics"` | Image repository path, including the org (kept when the registry is rewritten). |
| victoriaMetrics.image.tag | string | `"v1.156.0"` | VictoriaMetrics image tag. |
| victoriaMetrics.maxConcurrentInserts | int | `16` |  |
| victoriaMetrics.maxLabelsPerTimeseries | int | `50` |  |
| victoriaMetrics.resources.limits.cpu | string | `"500m"` |  |
| victoriaMetrics.resources.limits.memory | string | `"1Gi"` |  |
| victoriaMetrics.resources.requests.cpu | string | `"100m"` |  |
| victoriaMetrics.resources.requests.memory | string | `"256Mi"` |  |
| victoriaMetrics.retentionPeriod | string | `"7d"` |  |
| victoriaMetrics.storage | string | `"20Gi"` | Size of PVC nms-vm-data. |

## 9. Upgrading from 0.1.x

There is no in-place upgrade from 0.1.x: uninstall the 0.1.x release and install this chart fresh. Nothing is migrated from the 0.1.x database.

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
