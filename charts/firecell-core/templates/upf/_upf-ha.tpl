{{- /*
  UPF hot-standby pairs (LLD-UPF-SEAMLESS-FAILOVER §4, PR plan HC-1).
  Everything here is behind upf.instances[].ha.mode; with no instance in HA mode
  none of these helpers writes anything, so the render is unchanged.

  Model (one upf.instances[] item = one real UPF = one Deployment):
  - pair: two items with the same ha.pairId, ha.member 0 and 1. Each member is an
    ordinary UPF to the SMF (own suffix, own N4 address, own upfs[] entry); the pair
    shares the N3/N6/N9 VIPs (ha.vips), which only the HA agent adds, under the
    witness role lease (§4.1, §4.3, §4.6). Each member is pinned to ha.nodes[member].
*/ -}}

{{- /* IPv4 address with a prefix length, as the agent adds it (GX-1 lease mode). */ -}}
{{- define "firecell-5gc.upfHaCidrRe" -}}
^(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])){3}/([0-9]|[12][0-9]|3[0-2])$
{{- end -}}

{{- /*
  Is HA mode set on this upf.instances[] item? "true" or "".
  Absent, "", false and "off" (YAML 1.1 reads an unquoted off as false) are off.
*/ -}}
{{- define "firecell-5gc.upfHaOn" -}}
{{- $m := dig "ha" "mode" "" (. | default dict) -}}
{{- if and (not (kindIs "bool" $m)) (not (kindIs "invalid" $m)) (ne (toString $m) "") (ne (toString $m) "off") -}}true{{- end -}}
{{- end -}}

{{- /* Any upf.instances[] item in HA mode? "true" or "". Context: root. */ -}}
{{- define "firecell-5gc.upfHaAny" -}}
{{- $on := false -}}
{{- if .Values.upf.enabled -}}
{{- range (.Values.upf.instances | default list) -}}
{{- if include "firecell-5gc.upfHaOn" . -}}{{- $on = true -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- if $on -}}true{{- end -}}
{{- end -}}

{{- /*
  The HA facts of one upf.instances[] item, as JSON ("{}" when HA is off). Checks the
  item on its own; firecell-5gc.upfHaCheck checks the items against each other.
  dict keys: ctx (root), inst (the item), idx (its list index).
  Numbers that can pass 2^31 (TEIDs) are strings: fromJson turns numbers into float64.
*/ -}}
{{- define "firecell-5gc.upfHa" -}}
{{- $v := .ctx.Values -}}
{{- $inst := .inst -}}
{{- if not (include "firecell-5gc.upfHaOn" $inst) -}}
{}
{{- else -}}
{{- $ha := $inst.ha -}}
{{- $appName := printf "oai-upf%s" ($inst.suffix | default "" | toString) -}}
{{- $where := printf "upf.instances[%d] (%s).ha" (int .idx) $appName -}}
{{- $mode := toString $ha.mode -}}
{{- $modes := list "pair" -}}
{{- if not (has $mode $modes) -}}
{{- fail (printf "%s.mode must be one of %v (got %q)" $where $modes $mode) -}}
{{- end -}}
{{- /* Interfaces: the same coalesce chains as the UPF config (_oai-upf-hostnet-config.tpl). */ -}}
{{- $n3 := coalesce $inst.n3Interface $v.upf.n3Interface "eth0" | toString -}}
{{- $n6 := coalesce $inst.n6Interface $v.upf.n6Interface $n3 | toString -}}
{{- $n9 := coalesce $inst.n9Interface $v.upf.n9Interface $n3 | toString -}}
{{- $n4 := coalesce $inst.hostPfcpMacvlan $inst.n4Interface $v.upf.hostPfcpMacvlan $v.upf.n4Interface "eno1" | toString -}}
{{- range $k, $d := dict "n3" $n3 "n4" $n4 "n6" $n6 "n9" $n9 -}}
{{- if not (regexMatch "^[A-Za-z0-9_.-]{1,15}$" $d) -}}
{{- fail (printf "%s: the %s interface %q is not a netdev name (1-15 of A-Z a-z 0-9 _ . -)" $where $k $d) -}}
{{- end -}}
{{- end -}}
{{- /* Group name: the pair name (SMF upf_ha.pairs[].name, witness lease). */ -}}
{{- $group := toString ($ha.pairId | default "") -}}
{{- if not $group -}}
{{- fail (printf "%s.pairId is required in mode %s" $where $mode) -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" $group) -}}
{{- fail (printf "%s.pairId %q must be a DNS label (lower case, digits, -; it is a Kubernetes label value and the SMF pair name)" $where $group) -}}
{{- end -}}
{{- /* Nodes: pair = [node of member 0, node of member 1]. */ -}}
{{- $nodes := $ha.nodes | default list -}}
{{- if not (kindIs "slice" $nodes) -}}
{{- fail (printf "%s.nodes must be a list of node names (got %v)" $where $nodes) -}}
{{- end -}}
{{- range $nodes -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$" (toString .)) -}}
{{- fail (printf "%s.nodes: %q is not a Kubernetes node name" $where (toString .)) -}}
{{- end -}}
{{- end -}}
{{- $member := 0 -}}
{{- $node := "" -}}
{{- $peerNode := "" -}}
{{- if eq $mode "pair" -}}
{{- if ne (len $nodes) 2 -}}
{{- fail (printf "%s.nodes must name the two member nodes, [member 0, member 1] (got %v)" $where $nodes) -}}
{{- end -}}
{{- if eq (toString (index $nodes 0)) (toString (index $nodes 1)) -}}
{{- fail (printf "%s.nodes: both members on node %s; the members of a pair must run on two nodes (LLD §4.1)" $where (toString (index $nodes 0))) -}}
{{- end -}}
{{- $m := include "firecell-5gc.wholeNumber" $ha.member -}}
{{- if not (has $m (list "0" "1")) -}}
{{- fail (printf "%s.member must be 0 or 1 (got %v)" $where $ha.member) -}}
{{- end -}}
{{- $member = int $m -}}
{{- $node = toString (index $nodes $member) -}}
{{- $peerNode = toString (index $nodes (sub 1 $member)) -}}
{{- end -}}
{{- with $ha.peerNode -}}
{{- if ne (toString .) $peerNode -}}
{{- fail (printf "%s.peerNode %q is not the other node of ha.nodes (%q)" $where (toString .) $peerNode) -}}
{{- end -}}
{{- end -}}
{{- /* Service addresses (VIPs in a pair): only the agent adds them, never the boot unit,
       the CNI or an init container (GX-1 lease mode; LLD §4.6, §15.6). */ -}}
{{- $vipsIn := $ha.vips | default dict -}}
{{- $vips := dict -}}
{{- $vipCidrs := dict -}}
{{- range $k := list "n3" "n4" "n6" "n9" -}}
{{- $c := toString (get $vipsIn $k | default "") -}}
{{- if $c -}}
{{- if not (regexMatch (include "firecell-5gc.upfHaCidrRe" $) $c) -}}
{{- fail (printf "%s.vips.%s must be an IPv4 address with its prefix length, e.g. 192.0.2.10/24 (got %q)" $where $k $c) -}}
{{- end -}}
{{- $_ := set $vipCidrs $k $c -}}
{{- $_ := set $vips $k (dict "cidr" $c "ip" (index (splitList "/" $c) 0) "dev" (get (dict "n3" $n3 "n4" $n4 "n6" $n6 "n9" $n9) $k)) -}}
{{- end -}}
{{- end -}}
{{- range $k := list "n3" "n6" -}}
{{- if not (hasKey $vips $k) -}}
{{- fail (printf "%s.vips.%s is required in mode %s" $where $k $mode) -}}
{{- end -}}
{{- end -}}
{{- if and (eq $mode "pair") (hasKey $vips "n4") -}}
{{- fail (printf "%s.vips.n4 must be empty in a pair: N4 never moves, each member keeps its own PFCP address and Node ID (LLD §4.1)" $where) -}}
{{- end -}}
{{- /* The values the rest of the chart reads must be the VIPs. */ -}}
{{- $n3ip := (coalesce $inst.n3IP $v.upf.n3IP | default "") | toString -}}
{{- if ne $n3ip (get $vips "n3").ip -}}
{{- fail (printf "%s: n3IP (%q) must be the N3 VIP %s: the SMF puts it in n3_local_ipv4 and the pre-flight hook needs it" $where $n3ip (get $vips "n3").ip) -}}
{{- end -}}
{{- $n6cidr := (coalesce $inst.n6Cidr $v.upf.n6Cidr | default "") | toString -}}
{{- if and $n6cidr (ne $n6cidr (get $vips "n6").cidr) -}}
{{- fail (printf "%s: n6Cidr (%q) must be empty or the N6 VIP %s" $where $n6cidr (get $vips "n6").cidr) -}}
{{- end -}}
{{- if eq (include "firecell-5gc.flag" (list (coalesce $inst.autoCreateN3Macvlan $v.upf.autoCreateN3Macvlan false) false)) "true" -}}
{{- fail (printf "%s: autoCreateN3Macvlan must be false: in HA mode the host creates the macvlans (galaxy host_macvlans, lease mode)" $where) -}}
{{- end -}}
{{- /* SMF host of this UPF: the same expression as upf_pool[]/upfs[] in the SMF config. */ -}}
{{- $smfHost := toString ($inst.pfcpHost | default $inst.hostPfcpIP | default "") -}}
{{- if not $smfHost -}}
{{- fail (printf "%s: pfcpHost or hostPfcpIP is required: it is this UPF's PFCP address and its name in the SMF upfs[] and upf_ha" $where) -}}
{{- end -}}
{{- /* Witness: host:port list. */ -}}
{{- $witness := $ha.witness | default list -}}
{{- if not (kindIs "slice" $witness) -}}{{- $witness = list $witness -}}{{- end -}}
{{- if not $witness -}}
{{- fail (printf "%s.witness is required: a list of host:port (LLD §4.3)" $where) -}}
{{- end -}}
{{- $wl := list -}}
{{- range $witness -}}
{{- $w := toString . -}}
{{- if not (regexMatch "^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?:[0-9]{1,5}$" $w) -}}
{{- fail (printf "%s.witness: %q is not host:port" $where $w) -}}
{{- end -}}
{{- $p := int (last (splitList ":" $w)) -}}
{{- if or (lt $p 1) (gt $p 65535) -}}
{{- fail (printf "%s.witness: port of %q must be 1-65535" $where $w) -}}
{{- end -}}
{{- $wl = append $wl $w -}}
{{- end -}}
{{- /* FIXME(limitation): the LLD's agent and SMF configs (§7.2, §7.3) carry one witness
       {address, port}. Three witnesses with a majority (§15.5 option (b), UF-26) have no
       config shape yet, so the list holds one entry for now. */ -}}
{{- if gt (len $wl) 1 -}}
{{- fail (printf "%s.witness: one witness for now (got %d): the agent and SMF configs of LLD §7.2/§7.3 hold one {address, port}; the majority of §15.5 (b) has no config shape yet" $where (len $wl)) -}}
{{- end -}}
{{- /* TEID range (LLD §4.7): pair member 0 [1, 2^31-1], member 1 [2^31, 2^32-1].
       ha.teidRange {lo, hi} overrides it; the pair check refuses overlaps. */ -}}
{{- $lo := "1" -}}{{- $hi := "4294967295" -}}
{{- if eq $mode "pair" -}}
{{- if eq $member 0 -}}{{- $hi = "2147483647" -}}{{- else -}}{{- $lo = "2147483648" -}}{{- end -}}
{{- end -}}
{{- $teidSet := false -}}
{{- with $ha.teidRange -}}
{{- $lo = include "firecell-5gc.wholeNumber" .lo -}}
{{- $hi = include "firecell-5gc.wholeNumber" .hi -}}
{{- if or (not $lo) (not $hi) (lt (int64 $lo) 1) (gt (int64 $hi) 4294967295) (gt (int64 $lo) (int64 $hi)) -}}
{{- fail (printf "%s.teidRange must be {lo, hi} with 1 <= lo <= hi <= 4294967295 (got %v)" $where .) -}}
{{- end -}}
{{- $teidSet = true -}}
{{- end -}}
{{- $auth := toString ($ha.authSecret | default (printf "%s-ha-key" $group)) -}}
{{- toJson (dict
  "mode" $mode "group" $group "member" $member "nodes" $nodes "node" $node "peerNode" $peerNode
  "vips" $vips "vipCidrs" $vipCidrs "witness" $wl "teidLo" $lo "teidHi" $hi "teidSet" $teidSet
  "authSecret" $auth "ensEdge" (eq (include "firecell-5gc.flag" (list $ha.ensEdge false)) "true")
  "smfHost" $smfHost "appName" $appName "where" $where
  "devs" (dict "n3" $n3 "n4" $n4 "n6" $n6 "n9" $n9)) -}}
{{- end -}}
{{- end -}}

{{- /*
  Checks across upf.instances[] (pairs complete, members on two nodes, TEID ranges
  apart, one witness) and the chart settings HA mode needs. Writes nothing.
  Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaCheck" -}}
{{- if include "firecell-5gc.upfHaAny" . -}}
{{- $v := .Values -}}
{{- if not $v.upf.hostNetwork -}}
{{- fail "upf.instances[].ha needs upf.hostNetwork true: the HA agent moves the service addresses on the host macvlans (galaxy host_macvlans, LLD §4.1, §4.6)" -}}
{{- end -}}
{{- if eq ($v.upf.serviceType | default "LoadBalancer") "LoadBalancer" -}}
{{- fail "upf.instances[].ha needs upf.serviceType other than LoadBalancer: both members carry the N3 VIP as n3IP, and the data path is XDP on host macvlans, not a Service (LLD §4.6 V4)" -}}
{{- end -}}
{{- $agent := $v.upf.ha.agent | default dict -}}
{{- if not $agent.image -}}
{{- fail "upf.ha.agent.image is required when an upf.instances[] item sets ha.mode (the HA agent: cn5g-upf UP-7; no default image exists yet)" -}}
{{- end -}}
{{- if dig "resources" "limits" "cpu" "" $agent -}}
{{- fail "upf.ha.agent.resources.limits.cpu must not be set: a CPU limit throttles the agent (CFS) and its lease runs out on a healthy member (LLD P2-10, R-5)" -}}
{{- end -}}
{{- /* The agent is a native sidecar (initContainers[].restartPolicy Always). */ -}}
{{- if not (semverCompare ">=1.29.0-0" .Capabilities.KubeVersion.Version) -}}
{{- fail (printf "upf.instances[].ha needs Kubernetes 1.29 or later for the native sidecar of the HA agent (got %s)" .Capabilities.KubeVersion.Version) -}}
{{- end -}}
{{- $groups := dict -}}
{{- $witness := "" -}}
{{- $hosts := list -}}
{{- range $idx, $inst := $v.upf.instances -}}
{{- $hosts = append $hosts (toString ($inst.pfcpHost | default $inst.hostPfcpIP | default "")) -}}
{{- end -}}
{{- range $idx, $inst := $v.upf.instances -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- if $h.mode -}}
{{- $w := toJson $h.witness -}}
{{- if and $witness (ne $w $witness) -}}
{{- fail (printf "%s.witness %s differs from another HA instance (%s): the SMF has one witness (LLD §7.2)" $h.where $w $witness) -}}
{{- end -}}
{{- $witness = $w -}}
{{- if has $h.group $hosts -}}
{{- fail (printf "%s.pairId %q is also an SMF UPF host: pair names must be distinct from hosts (LLD §7.2)" $h.where $h.group) -}}
{{- end -}}
{{- $_ := set $groups $h.group (append (get $groups $h.group | default list) $h) -}}
{{- end -}}
{{- end -}}
{{- range $group, $members := $groups -}}
{{- $m0 := index $members 0 -}}
{{- if eq $m0.mode "pair" -}}
{{- if ne (len $members) 2 -}}
{{- fail (printf "pair %s: needs exactly two upf.instances[] items with ha.pairId %s (members 0 and 1), got %d" $group $group (len $members)) -}}
{{- end -}}
{{- $m1 := index $members 1 -}}
{{- if ne $m1.mode "pair" -}}
{{- fail (printf "pair %s: %s is mode %s; ha.pairId names one pair" $group $m1.where $m1.mode) -}}
{{- end -}}
{{- if eq (int $m0.member) (int $m1.member) -}}
{{- fail (printf "pair %s: %s and %s are both member %d; one must be 0 and the other 1" $group $m0.where $m1.where (int $m0.member)) -}}
{{- end -}}
{{- if eq $m0.node $m1.node -}}
{{- fail (printf "pair %s: both members on node %s; the members of a pair must run on two nodes (LLD §4.1)" $group $m0.node) -}}
{{- end -}}
{{- range $k := list "nodes" "vipCidrs" "witness" "ensEdge" -}}
{{- if ne (toJson (get $m0 $k)) (toJson (get $m1 $k)) -}}
{{- fail (printf "pair %s: ha.%s differs between the members (%s vs %s); both items must carry the same value" $group (ternary "vips" $k (eq $k "vipCidrs")) (toJson (get $m0 $k)) (toJson (get $m1 $k))) -}}
{{- end -}}
{{- end -}}
{{- if eq $m0.smfHost $m1.smfHost -}}
{{- fail (printf "pair %s: both members use the PFCP address %s; each member has its own N4 address and Node ID (LLD §4.1)" $group $m0.smfHost) -}}
{{- end -}}
{{- if and (le (int64 $m0.teidLo) (int64 $m1.teidHi)) (le (int64 $m1.teidLo) (int64 $m0.teidHi)) -}}
{{- fail (printf "pair %s: TEID ranges overlap (%s [%s, %s], %s [%s, %s]); the members must never hand out the same TEID (LLD §4.7)" $group $m0.where $m0.teidLo $m0.teidHi $m1.where $m1.teidLo $m1.teidHi) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  Pod placement of one HA Deployment: pinned to its node, with a hard anti-affinity
  against the other pods of its group, so two members never share a node (LLD §4.1).
  upf.nodeSelector is not used here (the node is explicit); upf.affinity is kept and
  the anti-affinity term is added to it. upf.tolerations apply as before.
  dict keys: ctx, h (firecell-5gc.upfHa), node.
*/ -}}
{{- define "firecell-5gc.upfHaPlacement" -}}
{{- $aff := deepCopy (.ctx.Values.upf.affinity | default dict) -}}
{{- $paa := get $aff "podAntiAffinity" | default dict -}}
{{- $req := get $paa "requiredDuringSchedulingIgnoredDuringExecution" | default list -}}
{{- $req = append $req (dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "firecell.io/upf-ha-group" .h.group))) -}}
{{- $_ := set $paa "requiredDuringSchedulingIgnoredDuringExecution" $req -}}
{{- $_ := set $aff "podAntiAffinity" $paa -}}
nodeSelector:
  kubernetes.io/hostname: {{ .node | quote }}
affinity:
  {{- toYaml $aff | nindent 2 }}
{{- end -}}
