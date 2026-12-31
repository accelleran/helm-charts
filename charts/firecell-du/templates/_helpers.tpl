{{/*
Namespace for every object.
*/}}
{{- define "firecell-du.namespace" -}}
{{- .Values.global.namespace | default .Release.Namespace -}}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "firecell-du.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: firecell-ran
app.kubernetes.io/component: du
{{- end }}

{{/*
The DU: .Values with name defaulted to the release name. Returns JSON.
*/}}
{{- define "firecell-du.inst" -}}
{{- $i := omit .Values "global" "gnb" "preflight" "cuCpAddress" -}}
{{- $_ := set $i "name" (.Values.name | default .Release.Name | toString) -}}
{{- toJson $i -}}
{{- end }}

{{/*
Image. Pass (dict "root" $ "image" <override>).
*/}}
{{- define "firecell-du.image" -}}
{{- $img := .image | default .root.Values.global.image -}}
{{- if not $img }}
{{- fail "global.image (or image) is required" }}
{{- end }}
{{- $img -}}
{{- end }}

{{/*
F1-C target address.
*/}}
{{- define "firecell-du.cuCpAddress" -}}
{{- .Values.cuCpAddress | default (printf "cu-cp.%s.svc.cluster.local" (include "firecell-du.namespace" .)) -}}
{{- end }}

{{/*
Pod scheduling block. Pass (dict "root" $ "nodeSelector" <map> "tolerations" <list>).
*/}}
{{- define "firecell-du.scheduling" -}}
{{- $ns := .nodeSelector | default .root.Values.global.nodeSelector }}
{{- $tol := .tolerations | default .root.Values.global.tolerations }}
{{- with .root.Values.global.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $ns }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $tol }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Recursive map merge: src wins, nested maps merge, everything else (lists,
scalars, false, 0, "") replaces. Sprig mergeOverwrite skips zero values, so an
override could never turn a default true into false. Returns JSON.
Pass (dict "dst" <map> "src" <map>).
*/}}
{{- define "firecell-du.merge" -}}
{{- $out := deepCopy (.dst | default dict) -}}
{{- range $k, $v := (.src | default dict) }}
{{- $cur := get $out $k }}
{{- if and (kindIs "map" $v) (kindIs "map" $cur) }}
{{- $_ := set $out $k (include "firecell-du.merge" (dict "dst" $cur "src" $v) | fromJson) }}
{{- else }}
{{- $_ := set $out $k $v }}
{{- end }}
{{- end }}
{{- toJson $out -}}
{{- end }}

{{/*
Expand a CPU list string ("3,4,19-22") to a JSON list of ints.
*/}}
{{- define "firecell-du.cpuList" -}}
{{- $out := list -}}
{{- range (splitList "," (toString .)) }}
{{- $item := trim . }}
{{- if contains "-" $item }}
{{- $r := splitList "-" $item }}
{{- range (untilStep (atoi (first $r)) (add1 (atoi (last $r)) | int) 1) }}
{{- $out = append $out . }}
{{- end }}
{{- else if $item }}
{{- $out = append $out (atoi $item) }}
{{- end }}
{{- end }}
{{- toJson $out -}}
{{- end }}

{{/*
Radio family from ru.split and ru.vendor: "ofh" (split 7.2), "aw2s" (Swallow RRH over CPRI), "uhd" (USB B210) or
"zmq" (split 8 without hardware). Pass the DU.
*/}}
{{- define "firecell-du.ruType" -}}
{{- $ru := .ru | default dict -}}
{{- $vendor := toString (dig "vendor" "benetel" $ru) -}}
{{- if eq (toString (dig "split" "7.2" $ru)) "8" -}}
{{- ternary "uhd" $vendor (eq $vendor "b210") -}}
{{- else -}}
ofh
{{- end -}}
{{- end }}

{{/*
Vendor of the radio: the ru.vendor of the DU, or the deprecated ofh.ruType on a 7.2 DU. Pass the DU.
*/}}
{{- define "firecell-du.ruVendor" -}}
{{- $vendor := toString (dig "vendor" "benetel" (.ru | default dict)) -}}
{{- if and (eq (include "firecell-du.ruType" .) "ofh") (dig "ruType" "" (.ofh | default dict)) -}}
{{- toString .ofh.ruType -}}
{{- else -}}
{{- $vendor -}}
{{- end -}}
{{- end }}

{{/*
"true" for a split 8 radio (ru_sdr). Pass the DU.
*/}}
{{- define "firecell-du.sdr" -}}
{{- if ne (include "firecell-du.ruType" .) "ofh" }}true{{ end -}}
{{- end }}

{{/*
"true" when the DU writes the Swallow file itself (ru.sdr.aw2s.generate). Pass the DU.
*/}}
{{- define "firecell-du.aw2sGenerate" -}}
{{- if and (eq (include "firecell-du.ruType" .) "aw2s") (dig "sdr" "aw2s" "generate" false (.ru | default dict)) }}true{{ end -}}
{{- end }}

{{/*
"true" when the DU sends fronthaul over DPDK (ru.split "7.2", ofh.mode dpdk: the default). Pass the DU.
*/}}
{{- define "firecell-du.dpdk" -}}
{{- if and (eq (include "firecell-du.ruType" .) "ofh") (ne (toString (.ofh.mode | default "dpdk")) "socket") }}true{{ end -}}
{{- end }}

{{/*
"true" for OFH over a kernel socket on a host netdev moved into the pod (ofh.mode socket). Pass the DU.
*/}}
{{- define "firecell-du.ofhSocket" -}}
{{- if and (eq (include "firecell-du.ruType" .) "ofh") (eq (toString (.ofh.mode | default "dpdk")) "socket") }}true{{ end -}}
{{- end }}

{{/*
"true" when the DU runs in the host network namespace (ru.vendor aw2s: the host Radio
Management Unit and the Swallow card netdevs stay on the host). Pass the DU.
*/}}
{{- define "firecell-du.hostNetwork" -}}
{{- if eq (include "firecell-du.ruType" .) "aw2s" }}true{{ end -}}
{{- end }}

{{/*
DU binary: `binary` when set, else odu_split_7_2 (split 7.2) or the dynamic odu (split 8). Pass the DU.
*/}}
{{- define "firecell-du.binary" -}}
{{- .binary | default (ternary "odu" "odu_split_7_2" (eq (include "firecell-du.sdr" .) "true")) -}}
{{- end }}

{{/*
All CPUs the DU uses (timing, txrx or ru, pool, and ealLcores with ofh.mode dpdk) as a comma list,
for taskset and the clash check. rte_eal_init pins the DU's main thread to ealLcores and starts
the EAL threads there; the launcher moves them to the pool only once ru_timing runs, so the DU
uses those CPUs at start-up. Pass the DU.
*/}}
{{- define "firecell-du.allCpus" -}}
{{- $c := .cpus -}}
{{- $sets := list $c.timing $c.txrx $c.ru $c.pool -}}
{{- if eq (include "firecell-du.dpdk" .) "true" }}
{{- $sets = append $sets $c.ealLcores -}}
{{- end }}
{{- $all := list -}}
{{- range $sets }}
{{- $all = concat $all (include "firecell-du.cpuList" . | fromJsonArray) }}
{{- end }}
{{- $strs := list -}}
{{- range (uniq $all) }}
{{- $strs = append $strs (toString (int .)) }}
{{- end }}
{{- join "," $strs -}}
{{- end }}

{{/*
2 MiB pages in a quantity like "2Gi" or "512Mi".
*/}}
{{- define "firecell-du.hugepages2MiCount" -}}
{{- $q := toString . -}}
{{- if hasSuffix "Gi" $q -}}
{{- mul (atoi (trimSuffix "Gi" $q)) 512 -}}
{{- else if hasSuffix "Mi" $q -}}
{{- div (atoi (trimSuffix "Mi" $q)) 2 -}}
{{- else -}}
{{- fail (printf "hugepages2Mi must end in Gi or Mi, got %q" $q) -}}
{{- end -}}
{{- end }}

{{/*
IP part of an address/prefix.
*/}}
{{- define "firecell-du.ip" -}}
{{- first (splitList "/" (toString .)) -}}
{{- end }}

{{/*
O1 state directory on the host. Pass the DU.
*/}}
{{- define "firecell-du.o1StatePath" -}}
{{- .o1.statePath | default (printf "/var/lib/firecell/ocudu/%s" .name) -}}
{{- end }}

{{/*
Name of the Secret holding the M-plane SSH password. Pass the DU.
*/}}
{{- define "firecell-du.mplaneSecretName" -}}
{{- .mplane.existingSecret | default (printf "%s-mplane" .name) -}}
{{- end }}

{{/*
Salt of the checksum/mplane-secret pod annotation, for the chart's own M-plane Secret. The
annotation rolls the DU when mplane.sshPassword changes; hashed with a salt that only Secret
readers see, it gives a reader of the Deployment nothing to test password guesses against.
Random on the first install, kept in the Secret (key checksum-salt) and read back from the live
Secret on every later render, so the annotation changes only with the password. lookup finds
nothing under helm template or a client-side dry run: those render a fresh salt. Kept on the
root context so the Secret and the Deployment of one render use the same salt. Pass the root.
*/}}
{{- define "firecell-du.mplaneSalt" -}}
{{- if not (hasKey . "firecellDuMplaneSalt") }}
{{- $i := include "firecell-du.inst" . | fromJson }}
{{- $live := lookup "v1" "Secret" (include "firecell-du.namespace" .) (include "firecell-du.mplaneSecretName" $i) }}
{{- $salt := index ($live.data | default dict) "checksum-salt" | default "" | b64dec }}
{{- $_ := set . "firecellDuMplaneSalt" ($salt | default (randAlphaNum 32)) }}
{{- end }}
{{- get . "firecellDuMplaneSalt" -}}
{{- end }}

{{/*
Node the DU is pinned to (kubernetes.io/hostname in its nodeSelector), or "".
Only two DUs pinned to the same hostname are known to share a node; any other
selector may match several nodes, so it gives no key.
*/}}
{{- define "firecell-du.nodeKey" -}}
{{- $sel := .Values.nodeSelector | default .Values.global.nodeSelector | default dict -}}
{{- get $sel "kubernetes.io/hostname" | default "" | toString -}}
{{- end }}

{{/*
True ("true") unless the value is null or empty. 0 counts as set.
*/}}
{{- define "firecell-du.isSet" -}}
{{- if not (or (kindIs "invalid" .) (eq (toString .) "")) }}true{{ end -}}
{{- end }}

{{/*
"true" when two device claims name the same device. A B210 DU without a serial takes the first UHD device
(usb:any), so it clashes with every other B210 DU on the node. Pass (list claimA claimB).
*/}}
{{- define "firecell-du.deviceClash" -}}
{{- $a := toString (index . 0) -}}
{{- $b := toString (index . 1) -}}
{{- if or (eq $a $b) (and (hasPrefix "usb:" $a) (hasPrefix "usb:" $b) (or (eq $a "usb:any") (eq $b "usb:any"))) }}true{{ end -}}
{{- end }}

{{/*
Annotations on the Deployment that let the next DU release check for clashes.
*/}}
{{- define "firecell-du.claims" -}}
{{- $i := include "firecell-du.inst" . | fromJson -}}
firecell.io/du-id: {{ toString $i.duId | quote }}
firecell.io/node: {{ include "firecell-du.nodeKey" . | quote }}
firecell.io/cpus: {{ include "firecell-du.allCpus" $i | quote }}
{{- $dev := printf "netdev:%s" $i.ofh.interface }}
{{- if eq (include "firecell-du.ruType" $i) "aw2s" }}
{{- $dev = printf "aw2s:%s/%s" $i.ru.sdr.aw2s.configDir $i.ru.sdr.aw2s.rfConfigFile }}
{{- else if eq (include "firecell-du.ruType" $i) "uhd" }}
{{- $dev = printf "usb:%s" (default "any" $i.ru.sdr.b210.serial) }}
{{- else if eq (include "firecell-du.ruType" $i) "zmq" }}
{{- /* No shared hardware: each DU has its own pod network and ports. Claim a name only this DU has, so that two
       ZMQ DUs on one node do not clash on the device; the CPU check still applies. */ -}}
{{- $dev = printf "zmq:%s" $i.name }}
{{- else if eq (include "firecell-du.dpdk" $i) "true" }}
{{- $dev = toString $i.ofh.vfPciAddr }}
{{- end }}
firecell.io/vf: {{ $dev | quote }}
{{- if and $i.mplane.enabled $i.mplane.dhcp.enabled }}
firecell.io/mplane-dhcp: {{ toString $i.mplane.parentInterface | quote }}
{{- end }}
{{- if $i.o1.enabled }}
firecell.io/o1-state: {{ include "firecell-du.o1StatePath" $i | quote }}
{{- end }}
{{- end }}

{{/*
Template-time validation. Rendered from validate.yaml (emits nothing).
The clash checks read the other firecell-du Deployments in the namespace, so
they run on install/upgrade against a cluster and are skipped by helm template.
*/}}
{{- define "firecell-du.validate" -}}
{{- $i := include "firecell-du.inst" . | fromJson }}
{{- $n := $i.name }}
{{- if not (regexMatch "^[a-z]([-a-z0-9]*[a-z0-9])?$" $n) }}
{{- fail (printf "name %q is not a DNS-1123 label" $n) }}
{{- end }}
{{- if not (include "firecell-du.isSet" $i.duId) }}{{ fail (printf "%s: duId is required" $n) }}{{ end }}
{{- $ru := $i.ru | default dict }}
{{- $split := toString (dig "split" "7.2" $ru) }}
{{- $vendor := toString (dig "vendor" "benetel" $ru) }}
{{- if not (has $split (list "7.2" "8")) }}
{{- fail (printf "%s: ru.split must be \"7.2\" or \"8\" (got %q)" $n $split) }}
{{- end }}
{{- if and (eq $split "7.2") (not (has $vendor (list "benetel" "comba" "eridan" "liteon" "vvdn" "mti" "simulator"))) }}
{{- fail (printf "%s: ru.vendor %q needs ru.split \"8\"; with ru.split \"7.2\" use benetel, comba, eridan, liteon, vvdn, mti or simulator" $n $vendor) }}
{{- end }}
{{- if and (eq $split "8") (not (has $vendor (list "aw2s" "b210" "zmq"))) }}
{{- fail (printf "%s: ru.vendor %q needs ru.split \"7.2\"; with ru.split \"8\" use aw2s, b210 or zmq" $n $vendor) }}
{{- end }}
{{- $ruType := include "firecell-du.ruType" $i }}
{{- if and (eq $ruType "ofh") (dig "ruType" "" ($i.ofh | default dict)) (not (has (toString $i.ofh.ruType) (list "benetel" "comba" "eridan" "liteon" "vvdn" "mti" "simulator"))) }}
{{- fail (printf "%s: ofh.ruType must be benetel, comba, eridan, liteon, vvdn, mti or simulator (got %q)" $n (toString $i.ofh.ruType)) }}
{{- end }}
{{- if and $i.mplane.enabled (eq $ruType "ofh") (not (has (include "firecell-du.ruVendor" $i) (list "benetel" "comba" "eridan"))) }}
{{- fail (printf "%s: ru.vendor %q has no M-plane profile in the DU: set mplane.enabled false (its timing and compression profile still applies with ofh.vendorProfile)" $n (include "firecell-du.ruVendor" $i)) }}
{{- end }}
{{- if and $i.ofh.vendorProfile (ne $ruType "ofh") }}
{{- fail (printf "%s: ofh.vendorProfile is for ru.split \"7.2\"" $n) }}
{{- end }}
{{- $tx := $i.txPower | default dict }}
{{- if and (kindIs "invalid" (dig "dbm" nil $tx) | not) (ne (include "firecell-du.aw2sGenerate" $i) "true") }}
{{- fail (printf "%s: txPower.dbm needs ru.vendor aw2s with ru.sdr.aw2s.generate true (the DU writes it into the Swallow file)" $n) }}
{{- end }}
{{- $mode := toString ($i.ofh.mode | default "dpdk") }}
{{- if ne $ruType "ofh" }}
{{- if eq $ruType "aw2s" }}
{{- $a := dig "sdr" "aw2s" dict $ru }}
{{- range (list "configDir" "rfConfigFile" "hostLibDir" "lib") }}
{{- if not (get $a .) }}{{ fail (printf "%s: ru.sdr.aw2s.%s is required with ru.vendor aw2s" $n .) }}{{ end }}
{{- end }}
{{- if eq (include "firecell-du.aw2sGenerate" $i) "true" }}
{{- if not (get $a "antennas") }}{{ fail (printf "%s: ru.sdr.aw2s.antennas is required with ru.sdr.aw2s.generate (one entry per antenna of the cell)" $n) }}{{ end }}
{{- if not (has (toString $a.sku) (list "panther" "jaguar" "neo")) }}{{ fail (printf "%s: ru.sdr.aw2s.sku must be panther, jaguar or neo (got %q)" $n (toString $a.sku)) }}{{ end }}
{{- end }}
{{- end }}
{{- range (list $i.cpus.ru $i.cpus.pool) }}
{{- if not (include "firecell-du.isSet" .) }}
{{- fail (printf "%s: cpus.ru and cpus.pool are required with ru.split \"8\"" $n) }}
{{- end }}
{{- end }}
{{- if or (include "firecell-du.isSet" $i.cpus.timing) (include "firecell-du.isSet" $i.cpus.txrx) }}
{{- fail (printf "%s: cpus.timing/cpus.txrx are OFH threads; ru.split \"8\" uses cpus.ru for the radio threads" $n) }}
{{- end }}
{{- if $i.mplane.enabled }}{{ fail (printf "%s: mplane is for O-RAN 7.2 O-RUs (ru.split \"7.2\"), not %s" $n $vendor) }}{{ end }}
{{- if and (eq $ruType "aw2s") (dig "network" "enabled" false ($i.f1u | default dict)) }}
{{- fail (printf "%s: f1u.network needs a pod network namespace; ru.vendor aw2s runs in the host network. Use f1u.bindAddress (a host address, e.g. on br-f1u) instead" $n) }}
{{- end }}
{{- else if not (has $mode (list "dpdk" "socket")) }}
{{- fail (printf "%s: ofh.mode must be dpdk or socket (got %q)" $n $mode) }}
{{- else if eq $mode "dpdk" }}
{{- if not $i.ofh.vfPciAddr }}{{ fail (printf "%s: ofh.vfPciAddr is required with ofh.mode dpdk" $n) }}{{ end }}
{{- range (list $i.cpus.timing $i.cpus.txrx $i.cpus.pool $i.cpus.ealLcores) }}
{{- if not (include "firecell-du.isSet" .) }}
{{- fail (printf "%s: cpus.timing, cpus.txrx, cpus.pool and cpus.ealLcores are required" $n) }}
{{- end }}
{{- end }}
{{- else }}
{{- if not $i.ofh.interface }}{{ fail (printf "%s: ofh.interface (host netdev, e.g. veth-du1) is required with ofh.mode socket" $n) }}{{ end }}
{{- if not (regexMatch "^[A-Za-z0-9_.-]{1,15}$" (toString $i.ofh.interface)) }}
{{- fail (printf "%s: ofh.interface %q is not a valid netdev name" $n (toString $i.ofh.interface)) }}
{{- end }}
{{- if has (toString $i.ofh.interface) (list "eth0" "f1u0" "mplane0") }}
{{- fail (printf "%s: ofh.interface %q clashes with an interface the chart creates in the pod" $n (toString $i.ofh.interface)) }}
{{- end }}
{{- range (list $i.cpus.timing $i.cpus.txrx $i.cpus.pool) }}
{{- if not (include "firecell-du.isSet" .) }}
{{- fail (printf "%s: cpus.timing, cpus.txrx and cpus.pool are required" $n) }}
{{- end }}
{{- end }}
{{- end }}
{{- if $i.mplane.enabled }}
{{- if or (not $i.mplane.parentInterface) (not $i.mplane.duCidr) }}
{{- fail (printf "%s: mplane.parentInterface and mplane.duCidr are required" $n) }}
{{- end }}
{{- if not (contains "/" (toString $i.mplane.duCidr)) }}
{{- fail (printf "%s: mplane.duCidr needs a prefix (e.g. 10.10.0.24/24)" $n) }}
{{- end }}
{{- if and (not $i.mplane.existingSecret) (not $i.mplane.sshPassword) }}
{{- fail (printf "%s: mplane needs sshPassword or existingSecret" $n) }}
{{- end }}
{{- if and $i.mplane.dhcp.enabled (or (not $i.mplane.dhcp.ruIp) (not $i.ofh.ruMac)) }}
{{- fail (printf "%s: mplane.dhcp needs mplane.dhcp.ruIp and ofh.ruMac" $n) }}
{{- end }}
{{- end }}
{{- $grace := $i.terminationGracePeriodSeconds }}
{{- if or (not (kindIs "float64" $grace)) (lt $grace 0.0) (ne (floor $grace) $grace) }}
{{- fail (printf "%s: terminationGracePeriodSeconds must be a whole number of seconds >= 0 (got %v)" $n $grace) }}
{{- end }}
{{- /* The carrier ready timeout is only known to the chart when it is set; extraConfig.mplane wins over mplane.extra. */}}
{{- $crt := dig "mplane" "carrier_ready_timeout_ms" (dig "carrier_ready_timeout_ms" nil ($i.mplane.extra | default dict)) ($i.extraConfig | default dict) }}
{{- if and $i.mplane.enabled $crt }}
{{- $stopS := add (divf ($crt | float64) 1000 | ceil | int) 10 }}
{{- if le ($grace | int) $stopS }}
{{- fail (printf "%s: terminationGracePeriodSeconds %v must exceed %v s (carrier_ready_timeout_ms + 10 s to switch the carriers off at stop, without CBRS; with CBRS the stop takes longer)" $n $grace $stopS) }}
{{- end }}
{{- end }}
{{- $f1uNet := dig "network" dict ($i.f1u | default dict) }}
{{- if dig "enabled" false $f1uNet }}
{{- if or (not $f1uNet.master) (not (contains "/" (toString $f1uNet.cidr))) }}
{{- fail (printf "%s: f1u.network needs master and cidr with a prefix (e.g. 10.6.0.1/24)" $n) }}
{{- end }}
{{- $f1uType := toString ($f1uNet.cniType | default "macvlan") }}
{{- if not (has $f1uType (list "macvlan" "bridge")) }}
{{- fail (printf "%s: f1u.network.cniType must be macvlan or bridge (got %q)" $n $f1uType) }}
{{- end }}
{{- with $f1uNet.rpsCpus }}
{{- if not (kindIs "string" .) }}
{{- fail (printf "%s: f1u.network.rpsCpus must be a quoted hex CPU mask such as \"c00000\" (got %v, a %s: YAML reads unquoted digits and 0x values as numbers)" $n . (kindOf .)) }}
{{- end }}
{{- if not (regexMatch "^[0-9a-fA-F,]+$" .) }}
{{- fail (printf "%s: f1u.network.rpsCpus must be a hex CPU mask like c00000 (got %q)" $n .) }}
{{- end }}
{{- if ne $f1uType "bridge" }}
{{- fail (printf "%s: f1u.network.rpsCpus needs f1u.network.cniType bridge: RPS has no effect on a macvlan, whose receive runs in the parent NIC's softirq (pin that NIC's IRQs on the host)" $n) }}
{{- end }}
{{- end }}
{{- else if dig "rpsCpus" "" $f1uNet }}
{{- fail (printf "%s: f1u.network.rpsCpus needs f1u.network.enabled" $n) }}
{{- end }}
{{- $uePm := $i.o1.ueMetrics | default dict }}
{{- if and $i.o1.enabled (dig "enabled" false $uePm) }}
{{- $hw := dig "historyWindows" 40 $uePm | int }}
{{- if or (lt $hw 1) (gt $hw 60) }}
{{- fail (printf "%s: o1.ueMetrics.historyWindows must be 1-60 (got %v)" $n $hw) }}
{{- end }}
{{- $mu := dig "maxUes" 256 $uePm | int }}
{{- if or (lt $mu 1) (gt $mu 1024) }}
{{- fail (printf "%s: o1.ueMetrics.maxUes must be 1-1024 (got %v)" $n $mu) }}
{{- end }}
{{- end }}
{{- /* The pre-flight Job gets the DU's nodeSelector, but the scheduler places it on its own: when
       the selector matches several nodes, it may check another node than the one the DU runs on.
       A kubernetes.io/hostname pin needs no lookup; else count the nodes the selector matches. */}}
{{- if and .Values.preflight.enabled (not (include "firecell-du.nodeKey" .)) }}
{{- $sel := $i.nodeSelector | default .Values.global.nodeSelector | default dict }}
{{- $tols := $i.tolerations | default .Values.global.tolerations | default list }}
{{- $nodes := list }}
{{- range ((lookup "v1" "Node" "" "").items | default list) }}
{{- $labels := .metadata.labels | default dict }}
{{- /* Cordoned nodes, and nodes with a NoSchedule/NoExecute taint the DU does not tolerate, take neither pod. */}}
{{- $match := not (dig "unschedulable" false (.spec | default dict)) }}
{{- range $k, $v := $sel }}
{{- if or (not (hasKey $labels $k)) (ne (toString (get $labels $k)) (toString $v)) }}{{ $match = false }}{{ end }}
{{- end }}
{{- range $t := (dig "taints" list (.spec | default dict)) }}
{{- if has (toString $t.effect) (list "NoSchedule" "NoExecute") }}
{{- $tolerated := false }}
{{- range $tol := $tols }}
{{- $op := toString ($tol.operator | default "Equal") }}
{{- $keyOk := or (eq (toString ($tol.key | default "")) (toString $t.key)) (and (not $tol.key) (eq $op "Exists")) }}
{{- $valOk := or (eq $op "Exists") (eq (toString ($tol.value | default "")) (toString ($t.value | default ""))) }}
{{- $effOk := or (not $tol.effect) (eq (toString $tol.effect) (toString $t.effect)) }}
{{- if and $keyOk $valOk $effOk }}{{ $tolerated = true }}{{ end }}
{{- end }}
{{- if not $tolerated }}{{ $match = false }}{{ end }}
{{- end }}
{{- end }}
{{- if $match }}{{ $nodes = append $nodes .metadata.name }}{{ end }}
{{- end }}
{{- if gt (len $nodes) 1 }}
{{- fail (printf "%s: preflight.enabled checks the node its Job lands on, one of %d nodes (%s) that the DU's nodeSelector matches, not necessarily the DU's node. Pin the DU with nodeSelector kubernetes.io/hostname, or set preflight.enabled false" $n (len $nodes) (join ", " $nodes)) }}
{{- end }}
{{- end }}
{{- $mine := include "firecell-du.claims" . | fromYaml }}
{{- $myCpus := splitList "," (get $mine "firecell.io/cpus") }}
{{- $existing := lookup "apps/v1" "Deployment" (include "firecell-du.namespace" .) "" }}
{{- range ($existing.items | default list) }}
{{- $other := .metadata.name }}
{{- $a := .metadata.annotations | default dict }}
{{- if and (ne $other $n) (eq (index (.metadata.labels | default dict) "app.kubernetes.io/name" | default "") "firecell-du") }}
{{- if eq (get $a "firecell.io/du-id") (get $mine "firecell.io/du-id") }}
{{- fail (printf "%s: duId %s is already used by DU %s" $n (get $mine "firecell.io/du-id") $other) }}
{{- end }}
{{- $node := get $mine "firecell.io/node" }}
{{- if and $node (eq (get $a "firecell.io/node" | default "") $node) }}
{{- if eq (include "firecell-du.deviceClash" (list (get $a "firecell.io/vf") (get $mine "firecell.io/vf"))) "true" }}
{{- fail (printf "%s: device %s is already used by DU %s (%s)" $n (get $mine "firecell.io/vf") $other (get $a "firecell.io/vf")) }}
{{- end }}
{{- $theirs := splitList "," (get $a "firecell.io/cpus" | default "") }}
{{- range $cpu := $myCpus }}
{{- if has $cpu $theirs }}
{{- $from := list }}
{{- $keys := list "timing" "txrx" "ru" "pool" }}
{{- if eq (include "firecell-du.dpdk" $i) "true" }}{{ $keys = append $keys "ealLcores" }}{{ end }}
{{- range $k := $keys }}
{{- if has $cpu (include "firecell-du.cpuList" (get ($i.cpus | default dict) $k) | fromJsonArray | toStrings) }}{{ $from = append $from (printf "cpus.%s" $k) }}{{ end }}
{{- end }}
{{- fail (printf "%s: CPU %s (%s) is already used by DU %s" $n $cpu (join ", " $from) $other) }}
{{- end }}
{{- end }}
{{- with (get $mine "firecell.io/o1-state") }}
{{- if eq (get $a "firecell.io/o1-state" | default "") . }}
{{- fail (printf "%s: O1 state directory %s is already used by DU %s on this node; set o1.statePath" $n . $other) }}
{{- end }}
{{- end }}
{{- with (get $mine "firecell.io/mplane-dhcp") }}
{{- if eq (get $a "firecell.io/mplane-dhcp" | default "") . }}
{{- fail (printf "%s: M-plane parent %s already has a DHCP server (DU %s); one O-RU per M-plane segment" $n . $other) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
netopeer2 log level for NETCONF_VERBOSITY: error, warning, info, debug or 0-3. Pass the value.
*/}}
{{- define "firecell-du.netconfVerbosity" -}}
{{- $v := toString . | lower -}}
{{- if not (has $v (list "error" "warning" "info" "debug" "0" "1" "2" "3")) -}}
{{- fail (printf "netconfVerbosity %q: use error, warning, info, debug or 0-3" $v) -}}
{{- end -}}
{{- $v -}}
{{- end }}

{{/*
O1 NETCONF settings. Every helper below takes (dict "netconf" <o1.netconf map>
"name" <element name> "path" <values path, e.g. o1.netconf> "root" $).
*/}}

{{/*
Refuses O1 NETCONF values the element would not take, so that the mistake shows when the
chart renders and not later as NETCONF that stays off. The form of a password hash and the
length of a password are left to the element, which logs an ERROR.
*/}}
{{- define "firecell-du.o1NetconfCheck" -}}
{{- $n := .netconf | default dict -}}
{{- $p := .path -}}
{{- $strings := list "existingSecret" "group" "listenAddress" "password" "username" -}}
{{- $bools := list "keepRsaHostKey" "nacm" "requireSecret" -}}
{{- $known := concat $strings $bools (list "authorizedKeys") | sortAlpha -}}
{{- range $k, $v := $n }}
{{- if not (has $k $known) }}
{{- fail (printf "%s.%s: unknown key (known: %s)" $p $k (join ", " $known)) }}
{{- end }}
{{- if and (has $k $strings) (not (kindIs "invalid" $v)) (not (kindIs "string" $v)) }}
{{- fail (printf "%s.%s must be a string; quote it (got %v)" $p $k $v) }}
{{- end }}
{{- if and (has $k $bools) (not (kindIs "invalid" $v)) (not (kindIs "bool" $v)) }}
{{- fail (printf "%s.%s must be true or false (got %v)" $p $k $v) }}
{{- end }}
{{- end }}
{{- with $n.authorizedKeys }}
{{- if not (or (kindIs "string" .) (kindIs "slice" .)) }}
{{- fail (printf "%s.authorizedKeys must be a string (one key per line) or a list of strings" $p) }}
{{- end }}
{{- $found := false }}
{{- range $l := splitList "\n" (include "firecell-du.o1NetconfKeys" .) }}
{{- $t := trim $l }}
{{- if and $t (not (hasPrefix "#" $t)) }}
{{- $found = true }}
{{- if not (regexMatch "^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))[ \t]+[A-Za-z0-9+/]+=*([ \t].*)?$" $t) }}
{{- fail (printf "%s.authorizedKeys: %q is not \"<type> <base64 key> [comment]\" with type ssh-ed25519, ssh-rsa or ecdsa-sha2-nistp256/384/521; the element does not take options (from=, command=, ...)" $p (trunc 40 $t)) }}
{{- end }}
{{- end }}
{{- end }}
{{- if and (not $found) (not $n.password) }}
{{- fail (printf "%s.authorizedKeys has no key line, and there is no password" $p) }}
{{- end }}
{{- end }}
{{- with $n.username }}
{{- if or (not (regexMatch "^[A-Za-z0-9._-]{1,64}$" .)) (eq . "root") }}
{{- fail (printf "%s.username %q: letters, digits, . _ - only, at most 64 characters, not root" $p .) }}
{{- end }}
{{- end }}
{{- with $n.password }}
{{- $pw := include "firecell-du.o1NetconfPassword" . }}
{{- if or (not (trim $pw)) (regexMatch "[\r\n]" $pw) }}
{{- fail (printf "%s.password must be one line that is not blank" $p) }}
{{- end }}
{{- end }}
{{- with $n.group }}
{{- if not (has . (list "admin" "operator" "read-only")) }}
{{- fail (printf "%s.group %q: use admin, operator or read-only" $p .) }}
{{- end }}
{{- end }}
{{- with $n.listenAddress }}
{{- $octet := "(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])" }}
{{- if not (or (regexMatch (printf "^(%s\\.){3}%s$" $octet $octet) .) (and (contains ":" .) (regexMatch "^[0-9A-Fa-f:.]{2,45}$" .) (regexMatch ":.*:" .) (not (contains ":::" .)))) }}
{{- fail (printf "%s.listenAddress %q is not an IPv4 or IPv6 address" $p .) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
The password without the newlines at its end, which --set-file and "password: |" leave there.
*/}}
{{- define "firecell-du.o1NetconfPassword" -}}
{{- regexReplaceAll "[\r\n]+$" (. | default "") "" -}}
{{- end }}

{{/*
Content of authorized_keys: the string, or the list one key per line.
*/}}
{{- define "firecell-du.o1NetconfKeys" -}}
{{- if kindIs "slice" . }}{{ join "\n" . }}{{ else }}{{ . | default "" }}{{ end -}}
{{- end }}

{{/*
Name of the Secret mounted at /etc/ocudu/o1-netconf: existingSecret, or <name>-o1-netconf
when the chart makes it (username, password or authorizedKeys set), or "". Runs the checks.
*/}}
{{- define "firecell-du.o1NetconfSecret" -}}
{{- include "firecell-du.o1NetconfCheck" . -}}
{{- $n := .netconf | default dict -}}
{{- $own := or $n.username $n.password $n.authorizedKeys -}}
{{- if and $n.existingSecret $own -}}
{{- fail (printf "%s: set existingSecret, or username/password/authorizedKeys for a chart-made Secret, not both" .path) -}}
{{- end -}}
{{- if and $own (not (or $n.password $n.authorizedKeys)) -}}
{{- fail (printf "%s: a chart-made Secret needs authorizedKeys or password" .path) -}}
{{- end -}}
{{- if and (or $n.existingSecret $own) (eq (toString $n.requireSecret) "false") -}}
{{- fail (printf "%s.requireSecret is false, but a Secret is set: set requireSecret to true (helm upgrade --reuse-values keeps an earlier false)" .path) -}}
{{- end -}}
{{- if $n.existingSecret }}{{ $n.existingSecret }}{{ else if $own }}{{ .name }}-o1-netconf{{ end -}}
{{- end }}

{{/*
Chart-made Secret, or nothing. The argument also carries "namespace" and "labels" (YAML).
data and not stringData: Helm then removes a key that is no longer set, such as the password
after a change to authorizedKeys.
*/}}
{{- define "firecell-du.o1NetconfSecretObject" -}}
{{- $n := .netconf | default dict }}
{{- $name := include "firecell-du.o1NetconfSecret" . }}
{{- if and $name (not $n.existingSecret) }}
apiVersion: v1
kind: Secret
metadata:
  name: {{ $name | quote }}
  namespace: {{ .namespace }}
  labels:
    {{- .labels | nindent 4 }}
type: Opaque
data:
  {{- with $n.username }}
  username: {{ . | b64enc | quote }}
  {{- end }}
  {{- with include "firecell-du.o1NetconfPassword" $n.password }}
  password: {{ . | b64enc | quote }}
  checksum-salt: {{ include "firecell-du.o1NetconfSalt" $ | b64enc | quote }}
  {{- end }}
  {{- with include "firecell-du.o1NetconfKeys" $n.authorizedKeys }}
  authorized_keys: {{ . | b64enc | quote }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Salt of the pod annotation below, for a chart-made Secret with a password. Random when the Secret
is made, kept in it (key checksum-salt, not mounted) and read back on every later render, so that
the annotation changes only with the login. lookup finds nothing under helm template or a
client-side dry run: those render a new salt. Kept on the root context, so that the Secret and the
pod of one render have the same salt.
*/}}
{{- define "firecell-du.o1NetconfSalt" -}}
{{- $k := printf "o1NetconfSalt/%s" .name }}
{{- if not (hasKey .root $k) }}
{{- $live := lookup "v1" "Secret" (include "firecell-du.namespace" .root) (printf "%s-o1-netconf" .name) }}
{{- $salt := index ($live.data | default dict) "checksum-salt" | default "" | b64dec }}
{{- $_ := set .root $k ($salt | default (randAlphaNum 32)) }}
{{- end }}
{{- get .root $k -}}
{{- end }}

{{/*
Pod annotation that rolls the pod when a chart-made Secret changes: the element reads it at
start only. Nothing for an existingSecret.
*/}}
{{- define "firecell-du.o1NetconfChecksum" -}}
{{- $n := .netconf | default dict }}
{{- if and (include "firecell-du.o1NetconfSecret" .) (not $n.existingSecret) }}
{{- $pw := include "firecell-du.o1NetconfPassword" $n.password }}
{{- $text := list ($n.username | default "") (include "firecell-du.o1NetconfKeys" $n.authorizedKeys) $pw | toJson }}
{{- if $pw }}{{ $text = printf "%s/%s" (include "firecell-du.o1NetconfSalt" .) $text }}{{ end }}
checksum/o1-netconf-secret: {{ sha256sum $text }}
{{- end }}
{{- end }}

{{/*
Environment of the O1 container; needs POD_IP earlier in the same list. O1_REQUIRE_SECRET is
true with a Secret, so that a deleted Secret keeps NETCONF off. NETCONF listens on the pod IP
and not on the image's 0.0.0.0, which includes the Multus interfaces.
*/}}
{{- define "firecell-du.o1NetconfEnv" -}}
{{- $n := .netconf | default dict -}}
{{- if include "firecell-du.o1NetconfSecret" . }}
- name: O1_REQUIRE_SECRET
  value: "true"
{{- else if not (kindIs "invalid" $n.requireSecret) }}
- name: O1_REQUIRE_SECRET
  value: {{ $n.requireSecret | quote }}
{{- end }}
{{- with $n.group }}
- name: O1_NETCONF_GROUP
  value: {{ . | quote }}
{{- end }}
{{- if not (kindIs "invalid" $n.nacm) }}
- name: O1_NACM_ENABLED
  value: {{ $n.nacm | quote }}
{{- end }}
{{- if not (kindIs "invalid" $n.keepRsaHostKey) }}
- name: O1_HOSTKEY_KEEP_RSA
  value: {{ $n.keepRsaHostKey | quote }}
{{- end }}
- name: NETCONF_LISTEN_ADDRESS
  value: {{ $n.listenAddress | default "$(POD_IP)" | quote }}
{{- end }}

{{/*
Secret volume mount, or nothing.
*/}}
{{- define "firecell-du.o1NetconfMount" -}}
{{- if include "firecell-du.o1NetconfSecret" . }}
- name: o1-netconf
  mountPath: /etc/ocudu/o1-netconf
  readOnly: true
{{- end }}
{{- end }}

{{/*
Secret volume, or nothing. optional: without the Secret the pod and the radio still start, and
only NETCONF stays off. Of a chart-made Secret only the login is mounted, not the salt.
*/}}
{{- define "firecell-du.o1NetconfVolume" -}}
{{- $n := .netconf | default dict }}
{{- with include "firecell-du.o1NetconfSecret" . }}
- name: o1-netconf
  secret:
    secretName: {{ . | quote }}
    optional: true
    defaultMode: 0400
    {{- if not $n.existingSecret }}
    items:
      {{- range $key, $v := dict "authorized_keys" $n.authorizedKeys "password" $n.password "username" $n.username }}
      {{- if $v }}
      - {key: {{ $key }}, path: {{ $key }}}
      {{- end }}
      {{- end }}
    {{- end }}
{{- end }}
{{- end }}
