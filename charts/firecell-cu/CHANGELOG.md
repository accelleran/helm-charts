# Changelog

## [0.3.0](https://github.com/accelleran/helm-charts/compare/firecell-cu-0.2.1...firecell-cu-0.3.0) (2027-01-02)


### ⚠ BREAKING CHANGES

* **firecell-cu:** with O1 on, the upgrade restarts the CU-CP and the CU-UP, and kubectl port-forward to port 830 stops working: use the Service. With a ran image after 0.2.0, NETCONF stays off until cuCp.o1.netconf.existingSecret and cuUp.o1.netconf.existingSecret name a Secret, or requireSecret next to them is false (labs only). For the order of the upgrade see the README of firecell-nms, section 4.

### Features

* **firecell-cu:** Add the N2 SCTP association max retransmissions key ([160edb2](https://github.com/accelleran/helm-charts/commit/160edb2dbe706b3ad9d8824bbfcb6ab908bc6244))
* **firecell-cu:** Handover from measurement reports on by default ([6f8f6e7](https://github.com/accelleran/helm-charts/commit/6f8f6e711d9d5f016110c52c3c2a846f30fbfd4a))
* **firecell-cu:** Render the CU-UP supported PLMNs and slices for its E1 Setup ([a6e74f5](https://github.com/accelleran/helm-charts/commit/a6e74f541492c9a30ca4c49f5c36044f33ca7193))
* **firecell-cu:** Take the o1 netconf login from a secret ([6bfb7ae](https://github.com/accelleran/helm-charts/commit/6bfb7ae9f8e3e6913c26cde62c5f36bbb708cc76))
* **firecell-nms:** Own service account for the control plane, the only reader of the SNMP keys ([1eeec2e](https://github.com/accelleran/helm-charts/commit/1eeec2e1030749da91f0637a26c6d895c220cc8c))


### Bug Fixes

* **firecell-cu:** Enforce the DL UE-AMBR on the CU-UP by default ([4ce1cf7](https://github.com/accelleran/helm-charts/commit/4ce1cf77a84823e798fce0f8ce81b463f6ca563a))
* **firecell-cu:** Take equal state paths when an element has its own claim ([0dedc87](https://github.com/accelleran/helm-charts/commit/0dedc876132de485a8f407b1f22a53bed2c67d2a))
* **firecell-cu:** The periodic report never triggers a handover; upgrade note ([7e184d1](https://github.com/accelleran/helm-charts/commit/7e184d1992cb8c749c1bdfd91785a03f1a257837))
* **firecell-du,firecell-cu:** Keep O1 reachable while the DU or CU-UP is not ready ([fe01a71](https://github.com/accelleran/helm-charts/commit/fe01a718b4d0e97d64c01400cce0b92cefcd5905))
* **firecell-du,firecell-cu:** Probe the DU and the CU-UP for service, with a liveness probe ([e907920](https://github.com/accelleran/helm-charts/commit/e9079204ebc90bdb455ee2f053675626810a11d6))
* **firecell-du,firecell-cu:** Refuse an O1 state directory that another component on the node uses ([4d8dabc](https://github.com/accelleran/helm-charts/commit/4d8dabc36cb787b70554f16d763ba45afd3008eb))
* **firecell-du,firecell-cu:** Salt the o1 login checksum, stricter listen address ([ac26a92](https://github.com/accelleran/helm-charts/commit/ac26a925e9e5989b99b57384f1b5a58e551290d2))
* Remove an O1 password that is no longer set from the chart-made Secret ([9a67446](https://github.com/accelleran/helm-charts/commit/9a674462ebe04f06ba5ecc8d69b0475b5f641976))

## [0.2.1](https://github.com/accelleran/helm-charts/compare/firecell-cu-0.2.0...firecell-cu-0.2.1) (2026-11-25)


### Features

* **firecell-core,firecell-cu,firecell-du,firecell-nms:** Write a release-info ConfigMap ([10e3484](https://github.com/accelleran/helm-charts/commit/10e3484a062e8e84fd7b2ea61b590d10f2780518))
* **firecell-cu,firecell-du:** Log to stdout by default ([f8c5b8d](https://github.com/accelleran/helm-charts/commit/f8c5b8d7e716606f7d86a6acc4ec8bee747e1cfb))
* **firecell-cu,firecell-du:** NetconfVerbosity sets the netopeer2 log level ([d201997](https://github.com/accelleran/helm-charts/commit/d201997506b9e103238440581ee851905c3c74c7))


### Bug Fixes

* **deps:** Update docker.io/accelleran/ran docker tag to v0.2.0 ([497e93c](https://github.com/accelleran/helm-charts/commit/497e93cf852c54582c0391458b433de792c7b89f))
* **firecell-cu,firecell-nms:** Align the CU-UP gNB ID and the NMS seed with the other charts' defaults ([#1879](https://github.com/accelleran/helm-charts/issues/1879)) ([eeb9241](https://github.com/accelleran/helm-charts/commit/eeb9241b1c513e6cbdd2ccd71c806d596d89bbe5))

## [0.2.0](https://github.com/accelleran/helm-charts/compare/firecell-cu-0.1.0...firecell-cu-0.2.0) (2026-11-05)


### Features

* **firecell-core,firecell-cu,firecell-du:** Default to the published CI images ([#1801](https://github.com/accelleran/helm-charts/issues/1801)) ([50ae587](https://github.com/accelleran/helm-charts/commit/50ae5871ee06450fd24f2b725d640c73191fe422))
* **firecell-cu,firecell-du:** Default to the published ran 0.1.0 image ([f36f5ac](https://github.com/accelleran/helm-charts/commit/f36f5ac5c13c5fff9d983f91dc8865a7628624c6))
* **firecell-cu:** CuUp.o1 to run O1 NETCONF on the CU-UP ([e0f9d76](https://github.com/accelleran/helm-charts/commit/e0f9d7640f8efd60b0252b805192ae14fc70cd4d))


### Miscellaneous Chores

* Release firecell-cu 0.2.0-rc.1 ([116b36d](https://github.com/accelleran/helm-charts/commit/116b36df7b872f672c540171b7dbfb2b744fd5dd))
