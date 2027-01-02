# Changelog

## [0.3.0](https://github.com/accelleran/helm-charts/compare/firecell-nms-0.2.2...firecell-nms-0.3.0) (2027-01-02)


### ⚠ BREAKING CHANGES

* **firecell-nms:** a release that sets O1_NETCONF_PASSWORD in backend.extraEnv must set backend.o1.netconf.key.source to none, or give the elements the public key and drop the password.
* **firecell-nms:** From 0.2.2 or older, upgrade the firecell-core, firecell-cu, firecell-du and cbrs-domain-proxy releases first and firecell-nms last. The control plane now runs as ServiceAccount nms-control-plane, and only the new versions of those charts give it its rights in their namespaces.

### Features

* **firecell-nms:** Add a plain-HTTP southbound listener to fc-acs ([14efad2](https://github.com/accelleran/helm-charts/commit/14efad24f5057f42b69c1f3ef685735937d44fae))
* **firecell-nms:** Add the optional fc-acs TR-069 ACS ([0cff35b](https://github.com/accelleran/helm-charts/commit/0cff35b314d7c77b34def9c1cda3ac4c2a1c6d18))
* **firecell-nms:** Keep alarm ingest off the gateway, mount the optional alarm secrets ([60b5901](https://github.com/accelleran/helm-charts/commit/60b5901de028124c8740c9342963e71984ef0a83))
* **firecell-nms:** Let nms-api keep the site's branding in the nms-branding ConfigMap ([9f5eea4](https://github.com/accelleran/helm-charts/commit/9f5eea43d58e67022148ce2e316b4b7619418ee2))
* **firecell-nms:** Let the chart render the nms-oidc ConfigMap for installs without the Flux recipe ([8c92679](https://github.com/accelleran/helm-charts/commit/8c92679c2e92c25bfe9f3541300d969945e81b63))
* **firecell-nms:** Make the query latency offset of VictoriaMetrics a value, recreate on upgrade ([bbda801](https://github.com/accelleran/helm-charts/commit/bbda8014d9c56812111ef0da5e7e8625fa5f5b7f))
* **firecell-nms:** Mount the core's SBI client certificate for TLS and OAuth2 ([89e6673](https://github.com/accelleran/helm-charts/commit/89e667371f02c54c867f08920441c74ac6753f1f))
* **firecell-nms:** Mount the nms-oidc ConfigMap as files for the API's project and client ids ([338b3bb](https://github.com/accelleran/helm-charts/commit/338b3bb4e278e0deb2245377365929b003426a70))
* **firecell-nms:** Open port 8443 on nms-api for MnS notifications over mutual TLS ([c07677b](https://github.com/accelleran/helm-charts/commit/c07677b3754dd0930dfa08024d085ca1e44f74fc))
* **firecell-nms:** Optional required spread for nms-api, nms-worker and nms-front ([13405c8](https://github.com/accelleran/helm-charts/commit/13405c84ae9980ce92c2299bd239017cab95aabf))
* **firecell-nms:** Own service account for the control plane, the only reader of the SNMP keys ([1eeec2e](https://github.com/accelleran/helm-charts/commit/1eeec2e1030749da91f0637a26c6d895c220cc8c))
* **firecell-nms:** Pass the UDM URL to the backend ([0a40b5d](https://github.com/accelleran/helm-charts/commit/0a40b5d046134ce69a73ca5945a3aa7c58f57d68))
* **firecell-nms:** Start without a default PLMN, slice and DNN ([14bb4a0](https://github.com/accelleran/helm-charts/commit/14bb4a07554a17e9648543c48f3079b46de0684a))
* **firecell-nms:** The chart makes the nms key for the o1 netconf login ([6513270](https://github.com/accelleran/helm-charts/commit/6513270080032fa4012144f63090c71b61d0dd05))
* **firecell-nms:** Turn on per-UE PM (RAN_PM_UE_ENABLED) by default ([cc45a6a](https://github.com/accelleran/helm-charts/commit/cc45a6a9b3d5b5a4b1c526030b09bbcd8f9314ba))
* **firecell-nms:** Validate Zitadel access tokens in the API and manage users through Zitadel ([50aba03](https://github.com/accelleran/helm-charts/commit/50aba032f95022260befc591d8b3e329c090f85f))


### Bug Fixes

* **deps:** Update docker.io/accelleran/nms-fc-acs docker tag to v6.0.1 ([dfc05ea](https://github.com/accelleran/helm-charts/commit/dfc05ea105e48d7ce3f4f6449f5ca7365e7325f9))
* **deps:** Update docker.io/victoriametrics/victoria-metrics docker tag to v1.157.0 ([40cd8d7](https://github.com/accelleran/helm-charts/commit/40cd8d7d7f951c9140e78f882f7e47d0cb67e477))
* **deps:** Update docker.io/victoriametrics/victoria-metrics docker tag to v1.158.0 ([9a2ba25](https://github.com/accelleran/helm-charts/commit/9a2ba25bed2862c5c6a907b445b63fad661d7b21))
* **deps:** Update docker.io/victoriametrics/victoria-metrics docker tag to v1.159.0 ([e7ea597](https://github.com/accelleran/helm-charts/commit/e7ea5977a7adf628eff0423428eb91c773e3c245))
* **firecell-nms:** Admit networkPolicy.extraFrom on nms-api 8443 too ([365f185](https://github.com/accelleran/helm-charts/commit/365f18539835aa744993c635f7c53e3a58604e82))
* **firecell-nms:** An upgrade from chart 0.2.2 with --reuse-values renders again ([04cb0a2](https://github.com/accelleran/helm-charts/commit/04cb0a2bbc98bb7669ffa858ad81b7f30f7a9cb3))
* **firecell-nms:** Ask for server auth in the cert-manager example of sbi-tls-nms ([5404696](https://github.com/accelleran/helm-charts/commit/5404696817bfd1f609036c55d2dd77b4271c57bb))
* **firecell-nms:** Drop backend.auth.introspection.clientId, the API reads it from the key file ([c2832b7](https://github.com/accelleran/helm-charts/commit/c2832b73ec825288be0e7f8366e92be8d39bc4f4))
* **firecell-nms:** Drop backend.auth.userManagement.usersOrgId, the API finds it itself ([776ce91](https://github.com/accelleran/helm-charts/commit/776ce9129a0e11182d3f9883e007e677b7cbe7e3))
* **firecell-nms:** Drop userManagement.projectOrgId and projectGrantId, the API finds both ([974213c](https://github.com/accelleran/helm-charts/commit/974213cda99c6b8fdeb71dbe4b241b2bfcb36f87))
* **firecell-nms:** Fc-acs image name and source address on the LoadBalancer ([8f3f09d](https://github.com/accelleran/helm-charts/commit/8f3f09d6d51cf0955f5fb70f6b4bc87deccb94a6))
* **firecell-nms:** Forward only the two query paths under /metrics-api/ ([ac2b1ac](https://github.com/accelleran/helm-charts/commit/ac2b1ac33d2af6ac99a187e8a58bcc5aac0da8ed))
* **firecell-nms:** Front.replicas defaults to 1 for reused values, string spread ([060c5aa](https://github.com/accelleran/helm-charts/commit/060c5aae4ed25173b08aafe8d5cf972710cdffdd))
* **firecell-nms:** Give nms-api and nms-worker the fc-acs URL and token ([6f611dc](https://github.com/accelleran/helm-charts/commit/6f611dcc5e57721ae3ed9ed5c722387f8a79d38c))
* **firecell-nms:** Give nms-control-plane the fc-acs URL and token ([f4f1f30](https://github.com/accelleran/helm-charts/commit/f4f1f30beca2e5396b054f4d7dc7a1774802565a))
* **firecell-nms:** Keep the seed defaults while the chart pins nms-backend 6.0.1 ([29b1615](https://github.com/accelleran/helm-charts/commit/29b1615c43d476518eb6daf2a3921f83de2bc89d))
* **firecell-nms:** No service links in the fc-acs pod ([1ee2d3c](https://github.com/accelleran/helm-charts/commit/1ee2d3cb17283d988677c80a1daf6d4ecaaf2c15))
* **firecell-nms:** Probe nms-api readiness on /readyz in JWT mode ([639f388](https://github.com/accelleran/helm-charts/commit/639f38839f828311b184f2448accea6d1bae90bc))
* **firecell-nms:** Set the fc-acs PM upload base URL ([2141160](https://github.com/accelleran/helm-charts/commit/2141160992a02f9cd1b5003d52c5aadf8b63d1cc))
* **firecell-nms:** Spread PDBs evict unready pods, front.replicas 0 fails ([9649fbd](https://github.com/accelleran/helm-charts/commit/9649fbdd29b2a10a99e489d5b9a55a44e6d29cb5))
* **firecell-nms:** Spread required needs Kubernetes 1.33, note the second worker ([6c8d982](https://github.com/accelleran/helm-charts/commit/6c8d9828b6695dd10663b401a8fa9494e72e7cc8))
* **firecell-nms:** Stop an upgrade that would replace a deleted o1 netconf key ([5f41180](https://github.com/accelleran/helm-charts/commit/5f41180e6078c0a815eb156cc1dc2422a91cb994))
* **firecell-nms:** Upgrade VictoriaMetrics from 0.2.2 with server-side apply ([22b436f](https://github.com/accelleran/helm-charts/commit/22b436fc992934423da94614ab1887b5cffeaba9))


### Documentation

* **firecell-nms:** Upgrade order, SBI Secret with cert-manager, webhook token ([7009050](https://github.com/accelleran/helm-charts/commit/700905086d69fbb6b9e0156f65baf47cc2162284))

## [0.2.2](https://github.com/accelleran/helm-charts/compare/firecell-nms-0.2.1...firecell-nms-0.2.2) (2026-11-24)


### Features

* **firecell-core,firecell-cu,firecell-du,firecell-nms:** Write a release-info ConfigMap ([10e3484](https://github.com/accelleran/helm-charts/commit/10e3484a062e8e84fd7b2ea61b590d10f2780518))
* **firecell-nms:** Add the support bundle scratch space and log store settings ([982fb19](https://github.com/accelleran/helm-charts/commit/982fb191f41df8c3ca3f3e3bedfaba1ad2e72468))
* **firecell-nms:** Let support bundles read workloads, events and nodes ([4af99bb](https://github.com/accelleran/helm-charts/commit/4af99bb0ea60e2c22a979206d331cbccdff0d668))


### Bug Fixes

* **deps:** Update dependency mysql to v8.4.13 ([2548f49](https://github.com/accelleran/helm-charts/commit/2548f49ad251a626a812a24cfd3b750f753fc659))
* **deps:** Update docker.io/library/mysql docker tag to v8.4.11 ([#1880](https://github.com/accelleran/helm-charts/issues/1880)) ([4696205](https://github.com/accelleran/helm-charts/commit/46962055add6033353f805786f5fcf4a5f86e602))
* **deps:** Update docker.io/victoriametrics/victoria-metrics docker tag to v1.156.0 ([2765887](https://github.com/accelleran/helm-charts/commit/2765887155564fada37df09d8cc1f4d5c5015597))
* **deps:** Update docker.io/victoriametrics/victoria-metrics docker tag to v1.93.16 ([7d8afc6](https://github.com/accelleran/helm-charts/commit/7d8afc635804ab6a052f84d7d004809ad3146a95))
* **deps:** Update firecell-nms images to v6.0.1 ([45ba71d](https://github.com/accelleran/helm-charts/commit/45ba71d0079d34b4379edee03fe516cc1140592f))
* **firecell-cu,firecell-nms:** Align the CU-UP gNB ID and the NMS seed with the other charts' defaults ([#1879](https://github.com/accelleran/helm-charts/issues/1879)) ([eeb9241](https://github.com/accelleran/helm-charts/commit/eeb9241b1c513e6cbdd2ccd71c806d596d89bbe5))
* **firecell-nms:** Keep an hour of CM observations, not a week ([708ecee](https://github.com/accelleran/helm-charts/commit/708ecee22cb0924f33126bbb5821f8eae3234479))
* **firecell-nms:** Let support bundles read Services ([7824f5b](https://github.com/accelleran/helm-charts/commit/7824f5b856176e009fab49ddc9226c8bc277a91c))
* **firecell-nms:** Let support bundles read the NMS's own namespace ([9a119e7](https://github.com/accelleran/helm-charts/commit/9a119e7cd0248d97238a3446cb1d192c920bc277))

## [0.2.1](https://github.com/accelleran/helm-charts/compare/firecell-nms-0.2.0...firecell-nms-0.2.1) (2026-11-05)


### Features

* **firecell-nms:** Default to published 6.0.0 Docker Hub images ([5ad8169](https://github.com/accelleran/helm-charts/commit/5ad816913f18adaee0c3767b0abfecbb281c1b03))

## [0.2.0](https://github.com/accelleran/helm-charts/compare/firecell-nms-0.1.1...firecell-nms-0.2.0) (2026-10-28)


### ⚠ BREAKING CHANGES

* Flask API, Redis, chart Grafana, Namespace and Ingress are removed. Values move to backend.*, rbac.* and networkPolicy.*. Service names are nms-api, nms-db, nms-front and nms-victoria-metrics.

### Features

* Converge firecell-nms on the new NMS backend ([#1776](https://github.com/accelleran/helm-charts/issues/1776)) ([bff6cd2](https://github.com/accelleran/helm-charts/commit/bff6cd2af91aa446a60a8629db9104f6dd9e6064))


### Bug Fixes

* **deps:** Update mysql docker tag ([#1797](https://github.com/accelleran/helm-charts/issues/1797)) ([aa13b4f](https://github.com/accelleran/helm-charts/commit/aa13b4f366f08938e78a7bfc05cda199fc29f79c))
* **deps:** Update mysql docker tag to v8.0.46 ([#1795](https://github.com/accelleran/helm-charts/issues/1795)) ([45b9c5c](https://github.com/accelleran/helm-charts/commit/45b9c5c83adb288aeb804e20102aa4210a917875))
