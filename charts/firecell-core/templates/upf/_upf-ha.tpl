{{- /*
  UPF hot-standby pairs (LLD-UPF-SEAMLESS-FAILOVER §4, PR plan HC-1).
  Everything here is behind upf.instances[].ha.mode; with no instance in HA mode
  none of these helpers writes anything, so the render is unchanged.

  Model (one upf.instances[] item = one real UPF = one Deployment):
  - pair: two items with the same ha.pairId, ha.member 0 and 1. Each member is an
    ordinary UPF to the SMF (own suffix, own N4 address, own upfs[] entry); the pair
    shares the N3/N6/N9 VIPs (ha.vips), which only the HA agent adds, under the
    witness role lease (§4.1, §4.3, §4.6). Each member is pinned to ha.nodes[member].
  - takeover (UF-25, §15.7 rev 3a): one item, two Deployments of the same UPF with the
    same config (Node ID, N4, N3/N6/N9 addresses): oai-upf<suffix> on ha.nodes[0] and
    oai-upf<suffix>-takeover on ha.nodes[1]. Both agents wait fenced (no address, no
    XDP; the UPF process does not start). An instance claims only while it holds the
    UPF's single-mode lease: the witness grants epoch n+1 for the UPF identity under
    the expiry rule (holder silent for witness_dead_ms, plus upf_dead_fence_ms for a
    process death; never while relocated), one epoch per UPF, so of the two
    instances only one wins (§15.7 item 2). Then DAD, add the addresses, attach XDP,
    seed the TEIDs from the witness, start the UPF (§15.7 item 3, F-17). A returning
    instance at epoch n gets superseded(n+1), stays fenced and removes its addresses.
    There is no variant without the witness lease (the rev 3 node-watcher stand-in is
    withdrawn). Takeover needs UP-3, UP-5b, UP-13 and SM-8 (§15.7 item 8); with one
    witness, losing it stops the UPF (§15.7 item 4b, expected fail).
  - single (§4.13): one item, one Deployment on ha.nodes[0]; the agent holds the
    UPF's own service addresses under a single-member lease (claim before start).
*/ -}}

{{- /* IPv4 address with a prefix length, as the agent adds it (GX-1 lease mode). */ -}}
{{- define "firecell-5gc.upfHaCidrRe" -}}
^(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])){3}/([0-9]|[12][0-9]|3[0-2])$
{{- end -}}

{{- /*
  Is HA mode set on this upf.instances[] item? "true" or "".
  Absent, "", false and "off" (YAML 1.1 reads an unquoted off as false) are off, and
  so is an empty "ha:" (null), which dig cannot walk into.
*/ -}}
{{- define "firecell-5gc.upfHaOn" -}}
{{- $ha := get (. | default dict) "ha" | default dict -}}
{{- if not (kindIs "map" $ha) -}}
{{- fail (printf "upf.instances[] (oai-upf%s): ha must be a map (got %v)" (get . "suffix" | default "" | toString) $ha) -}}
{{- end -}}
{{- $m := get $ha "mode" -}}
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
{{- $modes := list "pair" "single" "takeover" -}}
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
{{- /* Group name: the pair name (SMF upf_ha.pairs[].name, witness lease); single and
       takeover: the UPF's witness lease name, default the instance name. */ -}}
{{- $group := toString ($ha.pairId | default "") -}}
{{- if and (not $group) (ne $mode "pair") -}}{{- $group = $appName -}}{{- end -}}
{{- if not $group -}}
{{- fail (printf "%s.pairId is required in mode %s" $where $mode) -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" $group) -}}
{{- fail (printf "%s.pairId %q must be a DNS label (lower case, digits, -; it is a Kubernetes label value and the SMF pair name)" $where $group) -}}
{{- end -}}
{{- /* Nodes: pair = [node of member 0, node of member 1]; takeover = [node of the
       instance, node of the takeover instance]; single = [node]. */ -}}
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
{{- else if eq $mode "takeover" -}}
{{- if ne (len $nodes) 2 -}}
{{- fail (printf "%s.nodes must name two nodes, [instance, takeover instance] (got %v)" $where $nodes) -}}
{{- end -}}
{{- if eq (toString (index $nodes 0)) (toString (index $nodes 1)) -}}
{{- fail (printf "%s.nodes: the instance and its takeover instance both on node %s; restart elsewhere needs two nodes (LLD §15.7)" $where (toString (index $nodes 0))) -}}
{{- end -}}
{{- $node = toString (index $nodes 0) -}}
{{- $peerNode = toString (index $nodes 1) -}}
{{- else -}}
{{- if ne (len $nodes) 1 -}}
{{- fail (printf "%s.nodes must name one node in mode single (got %v)" $where $nodes) -}}
{{- end -}}
{{- $node = toString (index $nodes 0) -}}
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
{{- if and (eq $mode "takeover") (not (hasKey $vips "n4")) -}}
{{- fail (printf "%s.vips.n4 is required in mode takeover: the takeover instance claims the same N4 address (LLD §15.7; galaxy: upfc-n4 a lease item on both nodes)" $where) -}}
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
{{- if (coalesce $inst.n6Ipv6Cidr $v.upf.n6Ipv6Cidr | default "") | toString -}}
{{- fail (printf "%s: n6Ipv6Cidr must be empty: the chart would add that N6 address itself, and the HA service addresses are IPv4 VIPs only the agent adds (LLD §4.6)" $where) -}}
{{- end -}}
{{- if eq (include "firecell-5gc.flag" (list (coalesce $inst.autoCreateN3Macvlan $v.upf.autoCreateN3Macvlan false) false)) "true" -}}
{{- fail (printf "%s: autoCreateN3Macvlan must be false: in HA mode the host creates the macvlans (galaxy host_macvlans, lease mode)" $where) -}}
{{- end -}}
{{- /* SMF host of this UPF: the same expression as upf_pool[]/upfs[] in the SMF config. */ -}}
{{- $smfHost := toString ($inst.pfcpHost | default $inst.hostPfcpIP | default "") -}}
{{- if not $smfHost -}}
{{- fail (printf "%s: pfcpHost or hostPfcpIP is required: it is this UPF's PFCP address and its name in the SMF upfs[] and upf_ha" $where) -}}
{{- end -}}
{{- with get $vips "n4" -}}
{{- if ne $smfHost .ip -}}
{{- fail (printf "%s: vips.n4 %s must be the PFCP address the SMF uses (pfcpHost/hostPfcpIP %q): the same Node ID and N4 address move (LLD §15.7)" $where .ip $smfHost) -}}
{{- end -}}
{{- if coalesce $inst.hostPfcpMacvlan $v.upf.hostPfcpMacvlan -}}
{{- fail (printf "%s: hostPfcpMacvlan must be empty when vips.n4 is set: pfcp-macvlan-init would add the N4 address outside the lease; use n4Interface (the host macvlan)" $where) -}}
{{- end -}}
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
{{- /* Key references (LLD §15.1 item 3, §15.3; UF-29 incl. UF-30). The chart never
       creates or holds key bytes; the site creates these objects before the install.
       - authSecret: the group's HMAC-SHA256 probe key, mounted in every pod of the
         group (probes give liveness only, never a grant);
       - memberKeys: per pod, the Secret with that pod's own Ed25519 private key (FENCED
         tokens, YIELD, relocated requests), mounted only in that pod: "primary" is the
         item's pod (a pair member, the single UPF, the takeover primary), "takeover" the
         takeover pod. firecell-5gc.upfHaCheck refuses two pods on one member Secret;
       - publicKeys: the ConfigMap with the public keys of the group's signers and the
         witness, mounted in every pod of the group. */ -}}
{{- $auth := toString ($ha.authSecret | default (printf "%s-ha-key" $group)) -}}
{{- $memberKeys := dict "primary" (toString ($ha.memberKeySecret | default (printf "%s-ha-member-key" $appName))) -}}
{{- if eq $mode "takeover" -}}
{{- $_ := set $memberKeys "takeover" (toString ($ha.takeoverMemberKeySecret | default (printf "%s-takeover-ha-member-key" $appName))) -}}
{{- else if $ha.takeoverMemberKeySecret -}}
{{- fail (printf "%s.takeoverMemberKeySecret is only for mode takeover (got mode %s)" $where $mode) -}}
{{- end -}}
{{- $pubKeys := toString ($ha.publicKeys | default (printf "%s-ha-public-keys" $group)) -}}
{{- $names := dict "authSecret" $auth "memberKeySecret" (get $memberKeys "primary") "publicKeys" $pubKeys -}}
{{- with get $memberKeys "takeover" -}}{{- $_ := set $names "takeoverMemberKeySecret" . -}}{{- end -}}
{{- range $k, $n := $names -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$" $n) -}}
{{- fail (printf "%s.%s %q is not a Kubernetes object name (lower case, digits, - and ., at most 253)" $where $k $n) -}}
{{- end -}}
{{- end -}}
{{- toJson (dict
  "mode" $mode "group" $group "member" $member "nodes" $nodes "node" $node "peerNode" $peerNode
  "vips" $vips "vipCidrs" $vipCidrs "witness" $wl "teidLo" $lo "teidHi" $hi "teidSet" $teidSet
  "authSecret" $auth "memberKeys" $memberKeys "publicKeys" $pubKeys "ensEdge" (eq (include "firecell-5gc.flag" (list $ha.ensEdge false)) "true")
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
{{- $agent := dig "ha" "agent" dict $v.upf -}}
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
{{- /* Ed25519 member keys (LLD §15.1 item 3: "Each member's private key is in that
       member's own Secret only"; UF-29/UF-30): one Secret per pod, never shared by two
       pods, and never a group's HMAC Secret (that one is mounted in every pod of the
       group, so the peer would hold the key). */ -}}
{{- $memberKeyOwner := dict -}}
{{- $authOwner := dict -}}
{{- range $group, $members := $groups -}}
{{- range $members -}}
{{- $_ := set $authOwner .authSecret (printf "the HMAC Secret (ha.authSecret) of HA group %s" $group) -}}
{{- end -}}
{{- end -}}
{{- range $group, $members := $groups -}}
{{- range $h := $members -}}
{{- range $role := list "primary" "takeover" -}}
{{- with get $h.memberKeys $role -}}
{{- $pod := printf "%s.%s (pod %s%s)" $h.where (ternary "takeoverMemberKeySecret" "memberKeySecret" (eq $role "takeover")) $h.appName (ternary "-takeover" "" (eq $role "takeover")) -}}
{{- with get $authOwner . -}}
{{- fail (printf "%s: Secret %q is also %s, which every pod of that group mounts; each member's Ed25519 private key must be in that member's own Secret only (LLD §15.1 item 3, UF-29/UF-30)" $pod (get $h.memberKeys $role) .) -}}
{{- end -}}
{{- with get $memberKeyOwner . -}}
{{- fail (printf "%s: Secret %q is also the member key Secret of %s; each member's Ed25519 private key must be in that member's own Secret only, so two pods never share one (LLD §15.1 item 3, UF-29/UF-30)" $pod (get $h.memberKeys $role) .) -}}
{{- end -}}
{{- $_ := set $memberKeyOwner . $pod -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $group, $members := $groups -}}
{{- $m0 := index $members 0 -}}
{{- if and (ne $m0.mode "pair") (gt (len $members) 1) -}}
{{- fail (printf "HA group %s: %d upf.instances[] items use it; in mode single or takeover one item is one UPF (ha.pairId names its witness lease)" $group (len $members)) -}}
{{- end -}}
{{- if and (eq $m0.mode "takeover") (eq ($v.upf.fcaps.intentMode | default "configmap") "pvc") ($v.upf.fcaps.enabled | default false) -}}
{{- fail (printf "%s: upf.fcaps.intentMode pvc does not work with takeover: the node-local PVC cannot follow the takeover instance to the other node" $m0.where) -}}
{{- end -}}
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
{{- range $k := list "nodes" "vipCidrs" "witness" "ensEdge" "authSecret" "publicKeys" -}}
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
{{- include "firecell-5gc.upfHaAddrCheck" . -}}
{{- end -}}
{{- end -}}

{{- /*
  Service addresses unique across upf.instances[] (review of accelleran/helm-charts#1974,
  M3; LLD §4.6, §15.6, §15.7 item 3). Two owners of one address would each claim it
  under their own witness lease, and only DAD would separate them.
  Addresses compared (IP only, the prefix length is ignored):
  - HA item: ha.vips n3/n4/n6/n9 and its PFCP address (pfcpHost, hostPfcpIP);
  - item without HA: n3IP, n6Cidr, n6Ipv6Cidr, pfcpHost, hostPfcpIP (with the same
    upf.* fallbacks as the Deployment).
  Owners: the VIPs of a pair belong to the pair (both members carry them); the PFCP
  address of a pair member to that member (N4 never moves, §4.1); every address of a
  single or takeover item to that item. An address may repeat inside one owner (a
  takeover's vips.n4 is its pfcpHost). A clash between two items without HA is not
  checked here (unchanged behaviour). Called by firecell-5gc.upfHaCheck when HA is on.
  Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaAddrCheck" -}}
{{- $v := .Values -}}
{{- $seen := dict -}}
{{- range $idx, $inst := $v.upf.instances -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- $app := printf "oai-upf%s" ($inst.suffix | default "" | toString) -}}
{{- $item := printf "upf.instances[%d] (%s)" (int $idx) $app -}}
{{- $own := list -}}
{{- if $h.mode -}}
{{- $grp := ternary (printf "pair %s" $h.group) (printf "item %d" (int $idx)) (eq $h.mode "pair") -}}
{{- range $k := list "n3" "n4" "n6" "n9" -}}
{{- with get $h.vips $k -}}
{{- $own = append $own (dict "ip" .ip "owner" $grp "what" (printf "%s.ha.vips.%s" $item $k)) -}}
{{- end -}}
{{- end -}}
{{- range $k := list "pfcpHost" "hostPfcpIP" -}}
{{- with (get $inst $k | default "" | toString) -}}
{{- $own = append $own (dict "ip" . "owner" (printf "item %d" (int $idx)) "what" (printf "%s.%s" $item $k)) -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $cands := dict
    "n3IP" (coalesce $inst.n3IP $v.upf.n3IP "")
    "n6Cidr" (coalesce $inst.n6Cidr $v.upf.n6Cidr "")
    "n6Ipv6Cidr" (coalesce $inst.n6Ipv6Cidr $v.upf.n6Ipv6Cidr "")
    "pfcpHost" ($inst.pfcpHost | default "")
    "hostPfcpIP" (coalesce $inst.hostPfcpIP $v.upf.hostPfcpIP "") -}}
{{- range $k := list "n3IP" "n6Cidr" "n6Ipv6Cidr" "pfcpHost" "hostPfcpIP" -}}
{{- with (get $cands $k | toString | trim) -}}
{{- $own = append $own (dict "ip" (first (splitList "/" .)) "owner" (printf "item %d" (int $idx)) "what" (printf "%s.%s" $item $k) "noHa" true) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $a := $own -}}
{{- with get $seen $a.ip -}}
{{- if and (ne .owner $a.owner) (not (and .noHa $a.noHa)) -}}
{{- fail (printf "UPF service address %s clash: %s is also %s. Service addresses (HA VIPs and the N3/N4/N6/N9 own addresses) must be unique across upf.instances[]: each owner would claim the address under its own lease and only DAD would separate them (LLD §4.6, §15.6)" $a.ip $a.what .what) -}}
{{- end -}}
{{- else -}}
{{- $_ := set $seen $a.ip $a -}}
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

{{- /*
  The service addresses of one HA item as "<kind> <netdev> <cidr>" lines, n3 n4 n6 n9
  order, one per distinct address (an n9 VIP equal to the n3 VIP is listed once).
  dict keys: h (firecell-5gc.upfHa).
*/ -}}
{{- define "firecell-5gc.upfHaAddrLines" -}}
{{- $seen := list -}}
{{- range $k := list "n3" "n4" "n6" "n9" -}}
{{- with get $.h.vips $k -}}
{{- if not (has .ip $seen) -}}
{{- $seen = append $seen .ip }}
{{ $k }} {{ .dev }} {{ .cidr }}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  The signer names of an HA group, comma separated: m0, m1 (pair); primary (single);
  primary, takeover (takeover). dict: h (firecell-5gc.upfHa).
*/ -}}
{{- define "firecell-5gc.upfHaSigners" -}}
{{- if eq .mode "pair" -}}m0, m1{{- else if eq .mode "takeover" -}}primary, takeover{{- else -}}primary{{- end -}}
{{- end -}}

{{- /*
  Init step before every other container of an HA UPF pod (LLD §4.6 "VIP clean-up
  before start", §15.6 address hold): removes each service address of the item from
  every interface of the host network namespace, whatever its prefix length, and
  fails when one is still there. It runs on every pod start, so the UPF and the agent
  always start without them; the agent adds them only under its lease. Because it
  removes them on every start, the §15.6 rule (a relocated UPF removes its own
  service addresses) holds whether or not the agent's relocated mark is set; the mark
  is only reported here. It also checks that each data macvlan has the node's own
  address (galaxy host_macvlans own_address), which probes, ARP and next-hop
  discovery use (§4.1), and clears the agent's marker files on the shared emptyDir.
  The UPF itself refuses to start in pair mode while a VIP is present (P2-2).
  FIXME(limitation): the name of the relocated mark file (relocated in the agent
  state directory) is the chart's; the agent's state format is open (UP-7, UP-5b).
  dict keys: ctx, h, appName.
*/ -}}
{{- define "firecell-5gc.upfHaCleanupInit" -}}
{{- $v := .ctx.Values -}}
- name: upf-ha-addr-cleanup
  image: {{ $v.global.busyboxImage | default (printf "%s/busybox:stable" $v.global.imageRegistry) }}
  imagePullPolicy: {{ $v.global.imagePullPolicy }}
  securityContext:
    capabilities:
      drop: [ALL]
      add: [NET_ADMIN]
  command:
    - /bin/sh
    - -c
    - |
      set -e
      APP="{{ .appName }}"
      echo "[upf-ha-cleanup] ${APP}: mode {{ .h.mode }}, group {{ .h.group }}: service addresses off before the UPF starts"
      rm -f /run/upf-ha/agent.ready /run/upf-ha/agent.alive /run/upf-ha/claimed
      if [ -e /var/lib/upf-ha/relocated ]; then
        echo "[upf-ha-cleanup] ${APP}: relocated mark set: the service addresses stay off until the give-back"
      fi
      _addrs_of() {
        ip -4 -o addr show | awk -v ip="$1" '{sub(/@.*/, "", $2); split($4, a, "/"); if (a[1] == ip) print $2, $4}'
      }
      while read -r _kind _dev _cidr; do
        [ -n "${_kind}" ] || continue
        _ip="${_cidr%/*}"
        if ! ip link show dev "${_dev}" >/dev/null 2>&1; then
          echo "[upf-ha-cleanup] ${APP}: FATAL: ${_kind} interface ${_dev} does not exist (galaxy host_macvlans, lease mode)"
          exit 1
        fi
        _addrs_of "${_ip}" | while read -r _d _c; do
          echo "[upf-ha-cleanup] ${APP}: removing ${_kind} service address ${_c} from ${_d}"
          ip addr del "${_c}" dev "${_d}"
        done
        if [ -n "$(_addrs_of "${_ip}")" ]; then
          echo "[upf-ha-cleanup] ${APP}: FATAL: ${_ip} is still on: $(_addrs_of "${_ip}" | tr '\n' ' ')"
          exit 1
        fi
        _own=$(ip -4 -o addr show dev "${_dev}" | awk '{split($4, a, "/"); print a[1]; exit}')
        if [ -z "${_own}" ]; then
          echo "[upf-ha-cleanup] ${APP}: FATAL: ${_dev} has no own address (galaxy host_macvlans own_address)"
          exit 1
        fi
        echo "[upf-ha-cleanup] ${APP}: ${_kind} ${_dev}: ${_ip} off, own address ${_own}"
      done <<'UPF_HA_ADDRS'
      {{- include "firecell-5gc.upfHaAddrLines" (dict "h" .h) | trim | nindent 6 }}
      UPF_HA_ADDRS
      echo "[upf-ha-cleanup] ${APP}: OK"
  volumeMounts:
    - name: upf-ha-run
      mountPath: /run/upf-ha
    - name: upf-ha-state
      mountPath: /var/lib/upf-ha
      readOnly: true
{{- end -}}

{{- /*
  The HA agent as a native sidecar (initContainers[] with restartPolicy Always,
  Kubernetes 1.29+): it starts after the other init steps and before the UPF
  container (whose start waits for the startup probe), keeps running beside it, and
  stops after it. hostNetwork comes from the pod. No CPU limit (P2-10).
  FIXME(limitation): the agent's command line, environment and marker files are the
  chart's proposal; UP-7 (agent) defines them. Capabilities: NET_ADMIN (addresses),
  NET_RAW (gARP, ARP probes, DAD), BPF (the kernel lease map m_ha_role under the pin
  root, §4.14); SYS_ADMIN is not added.
  Keys (LLD §15.1 item 3, §15.3; UF-29/UF-30): /run/upf-ha-auth holds the group's
  HMAC probe key, /run/upf-ha-member-key this pod's own Ed25519 private key (no other
  pod mounts that Secret), /run/upf-ha-public-keys the public keys of the group's
  signers and the witness. UPF_HA_SIGNER names this pod's signer: m<member> in a pair,
  primary or takeover otherwise.
  FIXME(limitation): the file names inside the key Secrets and the public-key
  ConfigMap are the agent's (UP-7); the signer names are the chart's proposal.
  dict keys: ctx, h, appName, role (member in a pair; primary or takeover otherwise),
  keyRole (primary or takeover: which of h.memberKeys this pod mounts), peerNode (the
  node of the other pod of the group; "" in mode single).
*/ -}}
{{- define "firecell-5gc.upfHaAgentSidecar" -}}
{{- $v := .ctx.Values -}}
{{- $a := dig "ha" "agent" dict $v.upf -}}
- name: upf-ha-agent
  image: {{ $a.image }}
  imagePullPolicy: {{ $a.imagePullPolicy | default $v.global.imagePullPolicy }}
  restartPolicy: Always
  {{- with $a.command }}
  command:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $a.args }}
  args:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  env:
    - name: TZ
      value: {{ $v.global.timezone }}
    - name: NODE_NAME
      valueFrom:
        fieldRef:
          fieldPath: spec.nodeName
    - name: UPF_APP_NAME
      value: {{ .appName | quote }}
    - name: UPF_HA_MODE
      value: {{ .h.mode | quote }}
    - name: UPF_HA_ROLE
      value: {{ .role | quote }}
    - name: UPF_HA_GROUP
      value: {{ .h.group | quote }}
    - name: UPF_HA_MEMBER
      value: {{ int .h.member | toString | quote }}
    - name: UPF_HA_PEER_NODE
      value: {{ .peerNode | quote }}
    - name: UPF_HA_CONFIG
      value: /openair-upf/etc/config.yaml
    - name: UPF_HA_ADDRESSES
      value: {{ include "firecell-5gc.upfHaAddrLines" (dict "h" .h) | trim | splitList "\n" | join "," | quote }}
    - name: UPF_HA_READY_FILE
      value: /run/upf-ha/agent.ready
    {{- if dig "liveness" "enabled" true $a }}
    # CLOCK_BOOTTIME seconds (/proc/uptime format), written at least once a second.
    - name: UPF_HA_ALIVE_FILE
      value: /run/upf-ha/agent.alive
    {{- end }}
    {{- if has .h.mode (list "single" "takeover") }}
    # The UPF container starts its process only once this file exists (claim done).
    - name: UPF_HA_CLAIM_FILE
      value: /run/upf-ha/claimed
    {{- end }}
    - name: UPF_HA_STATE_DIR
      value: /var/lib/upf-ha
    - name: UPF_HA_AUTH_DIR
      value: /run/upf-ha-auth
    - name: UPF_HA_SIGNER
      value: {{ ternary (printf "m%d" (int .h.member)) .keyRole (eq .h.mode "pair") | quote }}
    - name: UPF_HA_MEMBER_KEY_DIR
      value: /run/upf-ha-member-key
    - name: UPF_HA_PUBLIC_KEYS_DIR
      value: /run/upf-ha-public-keys
    - name: UPF_BPF_PIN_PREFIX
      value: {{ printf "/sys/fs/bpf/%s" .appName | quote }}
  securityContext:
    capabilities:
      drop: [ALL]
      add: [NET_ADMIN, NET_RAW, BPF]
  resources:
    {{- toYaml $a.resources | nindent 4 }}
  startupProbe:
    exec:
      command: [/bin/sh, -c, test -e /run/upf-ha/agent.ready]
    periodSeconds: 1
    failureThreshold: {{ $a.startupWaitSeconds | default 120 | int }}
    timeoutSeconds: 1
  {{- $lv := $a.liveness | default dict }}
  {{- if dig "enabled" true $lv }}
  # Hung agent: its alive value (CLOCK_BOOTTIME) is older than maxAgeSeconds.
  livenessProbe:
    exec:
      command:
        - /bin/sh
        - -c
        - a=$(cut -d' ' -f1 /run/upf-ha/agent.alive) && n=$(cut -d' ' -f1 /proc/uptime) && [ $(( ${n%.*} - ${a%.*} )) -le {{ $lv.maxAgeSeconds | default 10 | int }} ]
    periodSeconds: {{ $lv.periodSeconds | default 2 | int }}
    failureThreshold: {{ $lv.failureThreshold | default 3 | int }}
    timeoutSeconds: 1
  {{- end }}
  volumeMounts:
    - name: oai-upf-hostnet-config
      mountPath: /openair-upf/etc/config.yaml
      subPath: basic_nrf_config_ebpf_oai_upf_hostnet.yaml
      readOnly: true
    - name: upf-ha-run
      mountPath: /run/upf-ha
    - name: upf-ha-state
      mountPath: /var/lib/upf-ha
    - name: upf-ha-auth
      mountPath: /run/upf-ha-auth
      readOnly: true
    - name: upf-ha-member-key
      mountPath: /run/upf-ha-member-key
      readOnly: true
    - name: upf-ha-public-keys
      mountPath: /run/upf-ha-public-keys
      readOnly: true
    - name: bpf-fs
      mountPath: /sys/fs/bpf
{{- end -}}

{{- /*
  Volumes of an HA UPF pod: the shared run directory (UPF control socket
  /run/upf-ha/ctl.sock, LLD §7.3; agent marker files), the agent state on the node
  (send counter /var/lib/upf-ha/counter and the relocated mark, kept across pod
  restarts, §7.3, §15.3, §15.6), the group's HMAC probe key Secret (§4.3, §15.3), this
  pod's own Ed25519 member key Secret (h.memberKeys[keyRole]; §15.1 item 3, UF-29/
  UF-30) and the group's public-key ConfigMap. All are references only: the chart
  never creates or holds key bytes (§7.3); the site creates them before the install.
  A missing one keeps the pod from starting (fail closed).
  FIXME(limitation): restart elsewhere (takeover): each node has its own state
  directory, so the takeover instance does not see the other node's send counter. Its
  agent must sign as its own sender (UPF_HA_ROLE takeover) or recover the counter
  from the witness (§15.3, UP-13/UP-7w); the chart cannot share the counter.
  dict keys: ctx, h, appName, keyRole (primary or takeover).
*/ -}}
{{- define "firecell-5gc.upfHaVolumes" -}}
- name: upf-ha-run
  emptyDir:
    medium: Memory
    sizeLimit: 1Mi
- name: upf-ha-state
  hostPath:
    path: {{ printf "%s/%s" (dig "ha" "agent" "stateHostPath" "/var/lib/firecell/upf-ha" .ctx.Values.upf | default "/var/lib/firecell/upf-ha" | trimSuffix "/") .appName }}
    type: DirectoryOrCreate
- name: upf-ha-auth
  secret:
    secretName: {{ .h.authSecret }}
    defaultMode: 0400
- name: upf-ha-member-key
  secret:
    secretName: {{ get .h.memberKeys .keyRole }}
    defaultMode: 0400
- name: upf-ha-public-keys
  configMap:
    name: {{ .h.publicKeys }}
    defaultMode: 0444
{{- end -}}

{{- /*
  UPF config of an HA item (LLD §7.3), two parts:
  part "upf": the keys under upf.ha (indent 2, inside the config's upf: map);
  part "agent": the top-level ha_agent map, which the agent reads from the same file.
  Key names are the LLD's. FIXME(limitation): cn5g-upf has not implemented them yet
  (UP-1 upf.ha keys and explicit VIP addresses; UP-7 ha_agent), so any rename there
  must follow here.
  dict keys: ctx, h, appName, part.
*/ -}}
{{- define "firecell-5gc.upfHaUpfConfig" -}}
{{- $v := .ctx.Values -}}
{{- $u := dig "ha" "upf" dict $v.upf -}}
{{- $a := dig "ha" "agent" "config" dict $v.upf -}}
{{- $h := .h -}}
{{- if eq .part "upf" }}
  # UPF hot-standby pair (LLD-UPF-SEAMLESS-FAILOVER §7.3). In pair mode the N3/N6/N9
  # addresses are these VIPs, not the interface addresses (§4.6); n9 "" = the N3 VIP.
  ha:
    enabled: true
    {{- if eq $h.mode "takeover" }}
    # Restart elsewhere (UF-25, §15.7): the UPF runs in single mode on whichever node
    # claimed; the agent (UPF_HA_MODE takeover, UP-13) decides when it starts.
    {{- end }}
    mode: {{ ternary "single" $h.mode (eq $h.mode "takeover") }}
    {{- if ne $h.mode "pair" }}
    # single mode: the name of this UPF's witness lease
    {{- end }}
    pair: {{ $h.group | quote }}
    member_id: {{ int $h.member }}
    # TEID range (§4.7): [{{ $h.teidLo }}, {{ $h.teidHi }}]{{ if $h.teidSet }}, ha.teidRange{{ else }}, from member_id{{ end }}
    {{- if $h.teidSet }}
    # FIXME(limitation): teid_range is not an LLD key (UP-1 derives the range from
    # member_id); written only for the ha.teidRange override.
    teid_range: {lo: {{ $h.teidLo }}, hi: {{ $h.teidHi }}}
    {{- end }}
    address:
      n3: {{ $h.vips.n3.ip | quote }}
      n6: {{ $h.vips.n6.ip | quote }}
      n9: {{ (dig "n9" "ip" "" $h.vips) | quote }}
      {{- with dig "n4" "ip" "" $h.vips }}
      # FIXME(limitation): n4 is not an LLD §7.3 address key. Restart elsewhere keeps the
      # same N4 address (§15.7); the UPF binds PFCP from n4.interface_name today.
      n4: {{ . | quote }}
      {{- end }}
    control_socket: /run/upf-ha/ctl.sock
    pin_root: {{ printf "/sys/fs/bpf/%s" .appName | quote }}
    n4_hb:
      interval_ms: {{ dig "n4Hb" "intervalMs" 1000 $u | int }}
      timeout_ms: {{ dig "n4Hb" "timeoutMs" 500 $u | int }}
      misses: {{ dig "n4Hb" "misses" 3 $u | int }}
    smf_silence_hold_s: {{ $u.smfSilenceHoldS | default 300 | int }}
    mirror_lease_ms: {{ $u.mirrorLeaseMs | default 1000 | int }}
{{- else if eq .part "agent" }}
{{- $w := splitList ":" (index $h.witness 0) }}
# UPF HA agent (LLD §7.3), read by the upf-ha-agent sidecar from this file.
ha_agent:
  probe_period_ms: {{ $a.probePeriodMs | default 50 | int }}
  t_lease_ms: {{ $a.tLeaseMs | default 150 | int }}
  t_req_ms: {{ $a.tReqMs | default 150 | int }}
  t_peer_only_max_ms: {{ $a.tPeerOnlyMaxMs | default 5000 | int }}
  # Kubernetes Secret with the group's HMAC-SHA256 probe key, mounted at
  # /run/upf-ha-auth in every pod of the group (liveness only, never a grant; §15.3).
  auth_secret: {{ $h.authSecret | quote }}
  # Ed25519 (§15.1 item 3, §15.3; UF-29/UF-30). FIXME(limitation): not LLD §7.3 keys;
  # UP-7 defines the agent's names. member_key_dir holds this pod's own private key,
  # from a Secret no other pod mounts (the pod's env UPF_HA_SIGNER names it):
  # {{ range $i, $r := list "primary" "takeover" }}{{ with get $h.memberKeys $r }}{{ if $i }}, {{ end }}{{ $r }} {{ . }}{{ end }}{{ end }}.
  member_key_dir: /run/upf-ha-member-key
  # ConfigMap with the public keys of the signers ({{ include "firecell-5gc.upfHaSigners" $h }}) and the witness.
  public_keys: {config_map: {{ $h.publicKeys | quote }}, dir: /run/upf-ha-public-keys}
  counter_state: /var/lib/upf-ha/counter
  n4_switch_hold_ms: {{ $a.n4SwitchHoldMs | default 10000 | int }}
  upf_dead_fence_ms: {{ $a.upfDeadFenceMs | default 2000 | int }}
  garp_ms: [{{ range $i, $g := ($a.garpMs | default (list 0 50 200)) }}{{ if $i }}, {{ end }}{{ int $g }}{{ end }}]
  witness: {address: {{ index $w 0 | quote }}, port: {{ index $w 1 | int }}}
{{- end }}
{{- end -}}

{{- /*
  smf.upf_ha of the SMF config (LLD §7.2; contract UPF-PAIR-SMF-CONTRACT §4, §5.1),
  indent 2 inside the smf: map. Written only when upf.instances[] has a pair; empty
  otherwise, so the SMF config is unchanged. Members are the members' SMF hosts
  (upf_pool[]/upfs[] host: pfcpHost, else hostPfcpIP), member 0 first. Pairs in the
  order of their first item.
  FIXME(limitation): cn5g-smf has not implemented upf_ha yet (SM-1); the key names
  are the LLD's and follow SM-1 if it renames them. The SMF's key material (the
  pair's HMAC Secret, the groups' public-key ConfigMaps, its witness mTLS
  certificate; §7.3, §15.1 item 3) is not mounted into the SMF yet.
  Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaSmfConfig" -}}
{{- $v := .Values -}}
{{- $s := dig "ha" "smf" dict $v.upf -}}
{{- $order := list -}}
{{- $pairs := dict -}}
{{- $witness := "" -}}
{{- if $v.upf.enabled -}}
{{- range $idx, $inst := ($v.upf.instances | default list) -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- if eq ($h.mode | default "") "pair" -}}
{{- if not (dig "inSmfPool" true $inst) -}}
{{- fail (printf "%s: inSmfPool must not be false: a pair member must be in the SMF upfs[] (LLD §7.2)" $h.where) -}}
{{- end -}}
{{- if not (hasKey $pairs $h.group) -}}
{{- $order = append $order $h.group -}}
{{- $_ := set $pairs $h.group (dict "h" $h "members" (dict)) -}}
{{- end -}}
{{- $_ := set (get (get $pairs $h.group) "members") (toString (int $h.member)) $h.smfHost -}}
{{- $witness = index $h.witness 0 -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $order }}
  # UPF hot-standby pairs (LLD-UPF-SEAMLESS-FAILOVER §7.2), from upf.instances[].ha
  upf_ha:
    enabled: true
    pairs:
    {{- range $name := $order }}
    {{- $p := get $pairs $name }}
      - name: {{ $name | quote }}
        members: [{{ get $p.members "0" | quote }}, {{ get $p.members "1" | quote }}]
        vip: {n3: {{ $p.h.vips.n3.ip | quote }}, n9: {{ (dig "n9" "ip" "" $p.h.vips) | quote }}, n6: {{ $p.h.vips.n6.ip | quote }}}
        ens_edge: {{ $p.h.ensEdge }}
    {{- end }}
    standby_write_timeout_ms: {{ $s.standbyWriteTimeoutMs | default 300 | int }}
    mirror_hb_interval_ms: {{ $s.mirrorHbIntervalMs | default 250 | int }}
    role_report_wait_ms: {{ $s.roleReportWaitMs | default 1000 | int }}
    {{- $w := splitList ":" $witness }}
    witness: {address: {{ index $w 0 | quote }}, port: {{ index $w 1 | int }}}
{{- end }}
{{- end -}}

{{- /*
  Rollout note for NOTES.txt (review of accelleran/helm-charts#1974, M4). The pods of
  one HA group are separate Recreate Deployments, and Kubernetes has no rollout order
  between Deployments, so an upgrade that changes the UPF pod template (image, config
  checksum, values) restarts them at the same time. The chart cannot order them
  declaratively: maxUnavailable acts inside one Deployment; a StatefulSet's ordered
  update would share one pod template (no per-pod member key Secret or node pin) and
  order by ordinal; a Helm hook runs around the whole release and cannot hold one
  Deployment; and which pod holds the lease is known only at run time (after a
  takeover the -takeover Deployment holds). LLD §15.7 gives no upgrade order; the
  documented constraint is: plan such an upgrade as a UPF restart. Empty when no item
  is in mode pair or takeover. Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaRolloutNote" -}}
{{- $groups := list -}}
{{- $members := dict -}}
{{- if include "firecell-5gc.upfHaAny" . -}}
{{- range $idx, $inst := .Values.upf.instances -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- if has ($h.mode | default "") (list "pair" "takeover") -}}
{{- $k := printf "%s %s" $h.mode $h.group -}}
{{- if not (hasKey $members $k) -}}{{- $groups = append $groups $k -}}{{- end -}}
{{- $apps := get $members $k | default list -}}
{{- $apps = append $apps $h.appName -}}
{{- if eq $h.mode "takeover" -}}{{- $apps = append $apps (printf "%s-takeover" $h.appName) -}}{{- end -}}
{{- $_ := set $members $k $apps -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $groups }}
WARNING: UPF HA rollout order (LLD-UPF-SEAMLESS-FAILOVER §15.7). The pods of each
group below are separate Recreate Deployments with no order between them, so an
upgrade that changes the UPF pod template (image, config, values) restarts them at
the same time:
{{- range $k := $groups }}
  - {{ $k }}: {{ join ", " (get $members $k) }}
{{- end }}
  takeover: both agents restart fenced and the first to reach the witness gets
  epoch n+1 (§15.7 item 2), so the UPF stops for the whole restart gap (§15.7 item 5,
  not measured yet) and may come back on the other node.
  pair: both members restart at once, so neither keeps forwarding, and the pair
  comes back through the cold-start rule (§15.2).
The chart cannot order these restarts (Kubernetes has no rollout order between
Deployments, and which pod holds the lease is known only at run time). Treat such an
upgrade as a UPF restart and run it in a maintenance window.
{{- end }}
{{- end -}}
