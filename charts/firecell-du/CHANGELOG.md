# Changelog

## [0.3.0](https://github.com/accelleran/helm-charts/compare/firecell-du-0.2.2...firecell-du-0.3.0) (2027-01-02)


### ⚠ BREAKING CHANGES

* **firecell-du:** with o1.enabled the upgrade restarts the DU, and kubectl port-forward to port 830 stops working: use the Service. With a ran image after 0.2.0, NETCONF stays off until o1.netconf.existingSecret names a Secret, or o1.netconf.requireSecret is false (labs only). For the order of the upgrade see the README of firecell-nms, section 4.

### Features

* **firecell-du:** Take the o1 netconf login from a secret ([1f4f409](https://github.com/accelleran/helm-charts/commit/1f4f40930f6b9e6107a7337f4b8985be03cab889))
* **firecell-nms:** Own service account for the control plane, the only reader of the SNMP keys ([1eeec2e](https://github.com/accelleran/helm-charts/commit/1eeec2e1030749da91f0637a26c6d895c220cc8c))


### Bug Fixes

* **firecell-du,firecell-cu:** Keep O1 reachable while the DU or CU-UP is not ready ([fe01a71](https://github.com/accelleran/helm-charts/commit/fe01a718b4d0e97d64c01400cce0b92cefcd5905))
* **firecell-du,firecell-cu:** Probe the DU and the CU-UP for service, with a liveness probe ([e907920](https://github.com/accelleran/helm-charts/commit/e9079204ebc90bdb455ee2f053675626810a11d6))
* **firecell-du,firecell-cu:** Refuse an O1 state directory that another component on the node uses ([4d8dabc](https://github.com/accelleran/helm-charts/commit/4d8dabc36cb787b70554f16d763ba45afd3008eb))
* **firecell-du,firecell-cu:** Salt the o1 login checksum, stricter listen address ([ac26a92](https://github.com/accelleran/helm-charts/commit/ac26a925e9e5989b99b57384f1b5a58e551290d2))
* **firecell-du:** A clear error for a non-map extraConfig.ru_ofh, power-model tests ([948f1ac](https://github.com/accelleran/helm-charts/commit/948f1ac1280d080d69d810efb19c6b8a63a88fde))
* **firecell-du:** Count cpus.ealLcores as CPUs of the DU ([67716c0](https://github.com/accelleran/helm-charts/commit/67716c05cdb35c584558027fb6e4cc715564be00))
* **firecell-du:** Count only the DU's own F1-C association in the O2-off probe ([bb3c648](https://github.com/accelleran/helm-charts/commit/bb3c64872fc131f1909440665d5d04a93b30f540))
* **firecell-du:** Probe the F1-C association when O2 is off ([0c7a121](https://github.com/accelleran/helm-charts/commit/0c7a1218a177361cfc6d497e1070cd8d89f275cf))
* **firecell-du:** Refuse a pre-flight that may check another node than the DU's ([d9a7a90](https://github.com/accelleran/helm-charts/commit/d9a7a90be6da87e0d8a5b8cdef3b63bc69627f98))
* **firecell-du:** Render iq_scaling only when no dBFS power key is set (FCRD-537) ([734092e](https://github.com/accelleran/helm-charts/commit/734092e20c858d1982cf19d3608514b2196909e7))
* **firecell-du:** Salt the checksum of the chart's M-plane password ([ae4bcee](https://github.com/accelleran/helm-charts/commit/ae4bcee8b3e6fa68b0bfe85f8fcab432e21ad119))
* Remove an O1 password that is no longer set from the chart-made Secret ([9a67446](https://github.com/accelleran/helm-charts/commit/9a674462ebe04f06ba5ecc8d69b0475b5f641976))

## [0.2.2](https://github.com/accelleran/helm-charts/compare/firecell-du-0.2.1...firecell-du-0.2.2) (2026-11-30)


### Bug Fixes

* **firecell-du:** Turn OFH busy waiting off by default (KI-001) ([d35295e](https://github.com/accelleran/helm-charts/commit/d35295ebacb9c0e34eb265f5eca153bebb69eb58))

## [0.2.1](https://github.com/accelleran/helm-charts/compare/firecell-du-0.2.0...firecell-du-0.2.1) (2026-11-25)


### Features

* **firecell-core,firecell-cu,firecell-du,firecell-nms:** Write a release-info ConfigMap ([10e3484](https://github.com/accelleran/helm-charts/commit/10e3484a062e8e84fd7b2ea61b590d10f2780518))
* **firecell-cu,firecell-du:** Log to stdout by default ([f8c5b8d](https://github.com/accelleran/helm-charts/commit/f8c5b8d7e716606f7d86a6acc4ec8bee747e1cfb))
* **firecell-cu,firecell-du:** NetconfVerbosity sets the netopeer2 log level ([d201997](https://github.com/accelleran/helm-charts/commit/d201997506b9e103238440581ee851905c3c74c7))
* **firecell-du:** Liteon, vvdn and mti, and ofh.vendorProfile (FEAT-0016) ([5c084e9](https://github.com/accelleran/helm-charts/commit/5c084e94bf4ecabaab76b51a7356b1e6c4262ede))
* **firecell-du:** Ru.vendor simulator for an O-RU simulator (FEAT-0016) ([8217d9a](https://github.com/accelleran/helm-charts/commit/8217d9ad4c0c8d4895cb3312ba18d790f3698b64))
* **firecell-du:** Split 8 radios (AW2S, B210, ZMQ) and ru.split / ru.vendor / ru.sdr.* ([86b75f1](https://github.com/accelleran/helm-charts/commit/86b75f10dd71f1bfcc7b65ba0e39a84e9bc1aca8))


### Bug Fixes

* **deps:** Update docker.io/accelleran/ran docker tag to v0.2.0 ([497e93c](https://github.com/accelleran/helm-charts/commit/497e93cf852c54582c0391458b433de792c7b89f))
* **firecell-du:** Load liboai_device.so from the image and check the host Swallow libs ([15766f3](https://github.com/accelleran/helm-charts/commit/15766f35a8b262d18788667fc360f9221b685056))
* **firecell-du:** Log the MAC and scheduler at warning by default ([ea2389a](https://github.com/accelleran/helm-charts/commit/ea2389abcdc463160dd5b04da43b079db961f615))
* **firecell-du:** Set terminationGracePeriodSeconds so the DU can switch the RU off at stop ([33236a3](https://github.com/accelleran/helm-charts/commit/33236a38c2cfbba7fd19024c351773bb596a4224))

## [0.2.0](https://github.com/accelleran/helm-charts/compare/firecell-du-0.1.0...firecell-du-0.2.0) (2026-10-30)


### Features

* **firecell-core,firecell-cu,firecell-du:** Default to the published CI images ([#1801](https://github.com/accelleran/helm-charts/issues/1801)) ([50ae587](https://github.com/accelleran/helm-charts/commit/50ae5871ee06450fd24f2b725d640c73191fe422))
* **firecell-cu,firecell-du:** Default to the published ran 0.1.0 image ([f36f5ac](https://github.com/accelleran/helm-charts/commit/f36f5ac5c13c5fff9d983f91dc8865a7628624c6))


### Miscellaneous Chores

* Release firecell-du 0.2.0-rc.1 ([f230e10](https://github.com/accelleran/helm-charts/commit/f230e10748392405f057e924183aa200e81ddef4))
