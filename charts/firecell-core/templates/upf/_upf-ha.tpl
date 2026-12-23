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
    witness, losing it stops the UPF (§15.7 item 4b, expected fail); with three (one per
    server, AD-551) the lease needs two grants, so any one server can go.
  - single (§4.13): one item, one Deployment on ha.nodes[0]; the agent holds the
    UPF's own service addresses under a single-member lease (claim before start).
*/ -}}

{{- /* A PFCP Node ID FQDN the UPF accepts ("true" or ""): the rule of
       firecell-5gc.upfPfcpNodeIdFqdn (3-253 characters, DNS labels, last label not all
       digits, so never an IPv4 literal). */ -}}
{{- define "firecell-5gc.upfHaFqdnOk" -}}
{{- $label := "[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?" -}}
{{- if and (ge (len .) 3) (le (len .) 253) (regexMatch (printf "^%s(\\.%s)*$" $label $label) .) (not (regexMatch "(^|\\.)[0-9]+$" .)) -}}true{{- end -}}
{{- end -}}

{{- /* Is IPv4 address (index 0) inside CIDR (index 1)? "true" or "". */ -}}
{{- define "firecell-5gc.ipv4InCidr" -}}
{{- $ip := index . 0 -}}
{{- $parts := splitList "/" (index . 1) -}}
{{- $toInt := dict -}}
{{- range $k, $a := dict "ip" $ip "net" (index $parts 0) -}}
{{- $o := splitList "." $a -}}
{{- $_ := set $toInt $k (add (mul (atoi (index $o 0)) 16777216) (mul (atoi (index $o 1)) 65536) (mul (atoi (index $o 2)) 256) (atoi (index $o 3))) -}}
{{- end -}}
{{- $size := 1 -}}
{{- range until (sub 32 (atoi (index $parts 1)) | int) -}}{{- $size = mul $size 2 -}}{{- end -}}
{{- if eq (div $toInt.ip $size) (div $toInt.net $size) -}}true{{- end -}}
{{- end -}}

{{- /* IPv4 address with a prefix length, as the agent adds it (GX-1 lease mode). */ -}}
{{- define "firecell-5gc.upfHaCidrRe" -}}
^(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])){3}/([0-9]|[12][0-9]|3[0-2])$
{{- end -}}

{{- /*
  The HA strategy of one upf.instances[] item: its ha.mode, else the chart-wide
  upf.ha.strategy. Returns the mode ("pair", "single", "takeover", "nplus1" or any other
  string, which firecell-5gc.upfHa refuses), or "" for no HA.
  - ha.mode false, "off" or "none": no HA, whatever upf.ha.strategy says (an item opts
    out). YAML 1.1 reads an unquoted off as false.
  - ha.mode absent, null or "", or an empty "ha:" (null, which dig cannot walk into):
    upf.ha.strategy (default none, which is no HA: today's render).
  - ha.mode true (YAML 1.1 on, yes, true): refused.
  dict keys: ctx (root), inst (the item).
*/ -}}
{{- define "firecell-5gc.upfHaModeOf" -}}
{{- $inst := .inst | default dict -}}
{{- $ha := get $inst "ha" | default dict -}}
{{- if not (kindIs "map" $ha) -}}
{{- fail (printf "upf.instances[] (oai-upf%s): ha must be a map (got %v)" (get $inst "suffix" | default "" | toString) $ha) -}}
{{- end -}}
{{- $m := get $ha "mode" -}}
{{- if and (kindIs "bool" $m) $m -}}
{{- fail (printf "upf.instances[] (oai-upf%s): ha.mode is the boolean true (YAML 1.1 reads an unquoted on, yes or true as true); set pair, single or takeover, or false/off/none for no HA" (get $inst "suffix" | default "" | toString)) -}}
{{- end -}}
{{- $mode := "" -}}
{{- if or (kindIs "bool" $m) (has (toString $m) (list "off" "none")) -}}
{{- $mode = "" -}}
{{- else if and (not (kindIs "invalid" $m)) (ne (toString $m) "") -}}
{{- $mode = toString $m -}}
{{- else -}}
{{- $s := include "firecell-5gc.upfHaStrategy" .ctx -}}
{{- if ne $s "none" -}}{{- $mode = $s -}}{{- end -}}
{{- end -}}
{{- $mode -}}
{{- end -}}

{{- /*
  upf.ha.strategy (AD-551; BRIEF design rule: one strategy key per concern): the HA
  strategy of every upf.instances[] item that sets no ha.mode of its own.
  none (default, today's render) | takeover | pair | nplus1 (reserved: refused until
  the SMF provider for N+1 restoration exists). Returns the value. Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaStrategy" -}}
{{- $s := dig "ha" "strategy" "none" (.Values.upf | default dict) -}}
{{- if or (kindIs "invalid" $s) (eq (toString $s) "") -}}{{- $s = "none" -}}{{- end -}}
{{- $s = toString $s -}}
{{- $ok := list "none" "takeover" "pair" "nplus1" -}}
{{- if not (has $s $ok) -}}
{{- fail (printf "upf.ha.strategy must be one of %v (got %q)" $ok $s) -}}
{{- end -}}
{{- if eq $s "nplus1" -}}
{{- fail "upf.ha.strategy nplus1 is reserved: N+1 restoration needs the SMF continuity provider nplus1 (SMF_UPF_CONTINUITY), which does not exist yet; use none, takeover or pair" -}}
{{- end -}}
{{- $s -}}
{{- end -}}

{{- /*
  Is HA on for this upf.instances[] item (firecell-5gc.upfHaModeOf not "")? "true" or "".
  dict keys: ctx (root), inst (the item).
*/ -}}
{{- define "firecell-5gc.upfHaOn" -}}
{{- if not (and (kindIs "map" .) (hasKey . "ctx") (hasKey . "inst")) -}}
{{- fail "firecell-5gc.upfHaOn takes (dict \"ctx\" $ \"inst\" <upf.instances[] item>) (chart bug)" -}}
{{- end -}}
{{- if include "firecell-5gc.upfHaModeOf" . -}}true{{- end -}}
{{- end -}}

{{- /* Any upf.instances[] item in HA mode? "true" or "". Context: root. Also checks
       upf.ha.strategy whenever the UPF is on (a strategy without upf.instances[] has
       nothing to apply to). */ -}}
{{- define "firecell-5gc.upfHaAny" -}}
{{- $on := false -}}
{{- if .Values.upf.enabled -}}
{{- $s := include "firecell-5gc.upfHaStrategy" . -}}
{{- if and (ne $s "none") (not (.Values.upf.instances | default list)) -}}
{{- fail (printf "upf.ha.strategy %s needs upf.instances[]: the strategy applies to the items of that list (the single legacy UPF has no HA)" $s) -}}
{{- end -}}
{{- range (.Values.upf.instances | default list) -}}
{{- if include "firecell-5gc.upfHaOn" (dict "ctx" $ "inst" .) -}}{{- $on = true -}}{{- end -}}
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
{{- $mode := include "firecell-5gc.upfHaModeOf" (dict "ctx" .ctx "inst" $inst) -}}
{{- if not $mode -}}
{}
{{- else -}}
{{- $ha := get $inst "ha" | default dict -}}
{{- $appName := printf "oai-upf%s" ($inst.suffix | default "" | toString) -}}
{{- $where := printf "upf.instances[%d] (%s).ha" (int .idx) $appName -}}
{{- $modes := list "pair" "single" "takeover" -}}
{{- if eq $mode "nplus1" -}}
{{- fail (printf "%s.mode nplus1 is reserved: N+1 restoration needs the SMF continuity provider nplus1 (SMF_UPF_CONTINUITY), which does not exist yet" $where) -}}
{{- end -}}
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
{{- $vip := index (splitList "/" $c) 0 -}}
{{- if or (eq $vip "0.0.0.0") (eq $vip "255.255.255.255") (hasPrefix "127." $vip) -}}
{{- fail (printf "%s.vips.%s %q is unspecified, broadcast or loopback; the UPF reads 0.0.0.0 as unset" $where $k $c) -}}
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
{{- /* N9 in a pair (cn5g-upf UP-11, accelleran/cn5g-upf#143, merged 6f0517a9): with
       nfs.upf.n9.enabled true the UPF refuses to load a pair without upf.ha.address.n9
       ("" counts as unset; upf_ha_n9_vip_error) and exits, so the pod crash-loops. The
       chart writes n9.enabled from upf.instances[].n9.enabled (helm-charts#1969); read
       here as false when that key is absent. A pair without N9 is a PSA pair only: its
       N9 F-TEIDs fall back to the N3 VIP, and it has no N9 supervision, N9 GTP-U
       entity, N9 XDP ingress or fast path, so it cannot be a UL CL edge pair. */ -}}
{{- /* One service address on two devices is not supported: the agent's address list
       (upfHaAddrLines) keeps one line per address, so the second device would never
       get it. vips.n9 empty means the N3 VIP on N3. */ -}}
{{- range $i, $ka := list "n3" "n4" "n6" "n9" -}}
{{- range $j, $kb := list "n3" "n4" "n6" "n9" -}}
{{- $a := get $vips $ka -}}{{- $b := get $vips $kb -}}
{{- if and (lt $i $j) $a $b (eq $a.ip $b.ip) (ne $a.dev $b.dev) -}}
{{- fail (printf "%s.vips.%s and vips.%s are the same address %s on two interfaces (%s, %s): one service address on two devices is not supported; give each its own address" $where $ka $kb $a.ip $a.dev $b.dev) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $n9cfg := $inst.n9 | default dict -}}
{{- if not (kindIs "map" $n9cfg) -}}
{{- fail (printf "%s: n9 must be a map {enabled, peers, failover} (got %v)" $where $n9cfg) -}}
{{- end -}}
{{- $n9on := eq (include "firecell-5gc.flag" (list (get $n9cfg "enabled") false)) "true" -}}
{{- if and (eq $mode "pair") $n9on (not (hasKey $vips "n9")) -}}
{{- fail (printf "%s.vips.n9 is required in a pair with n9.enabled true: the UPF (UP-11) refuses a pair with N9 on and no upf.ha.address.n9 and exits at load. Set ha.vips.n9, or n9.enabled false for a PSA-only pair" $where) -}}
{{- end -}}
{{- if and (eq $mode "pair") (hasKey $vips "n4") -}}
{{- fail (printf "%s.vips.n4 must be empty in a pair: N4 never moves, each member keeps its own PFCP address and Node ID (LLD §4.1)" $where) -}}
{{- end -}}
{{- if and (eq $mode "takeover") (not (hasKey $vips "n4")) -}}
{{- fail (printf "%s.vips.n4 is required in mode takeover: the takeover instance claims the same N4 address (LLD §15.7; galaxy: upfc-n4 a lease item on both nodes)" $where) -}}
{{- end -}}
{{- /* The values the rest of the chart reads must be the VIPs. */ -}}
{{- /* The item's own n3IP: the SMF's upfs[] writes n3_local_ipv4 from the item only, so a
       global upf.n3IP would leave the pair with no N3 address in the SMF config. */ -}}
{{- $n3ip := ($inst.n3IP | default "") | toString -}}
{{- if not $n3ip -}}
{{- fail (printf "%s: n3IP is required on each HA item and must be the N3 VIP %s: the SMF's upfs[] writes n3_local_ipv4 from the item's own n3IP only (upf.n3IP is not used for upf.instances[])" $where (get $vips "n3").ip) -}}
{{- end -}}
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
{{- /* PFCP address (N4 IPv4) of this UPF: pfcpHost, else hostPfcpIP. */ -}}
{{- $pfcpAddr := toString ($inst.pfcpHost | default $inst.hostPfcpIP | default "") -}}
{{- if not $pfcpAddr -}}
{{- fail (printf "%s: pfcpHost or hostPfcpIP is required: it is this UPF's PFCP (N4) address (ha.pfcpNodeId: this address, or an FQDN that resolves to it)" $where) -}}
{{- end -}}
{{- if not (regexMatch "^(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(\\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])){3}$" $pfcpAddr) -}}
{{- fail (printf "%s: the PFCP address %q (pfcpHost, else hostPfcpIP) must be an IPv4 address in HA mode: it is the UPF's N4 bind address and the address checks compare it; put a name in ha.pfcpNodeId instead" $where $pfcpAddr) -}}
{{- end -}}
{{- if or (eq $pfcpAddr "0.0.0.0") (eq $pfcpAddr "255.255.255.255") (hasPrefix "127." $pfcpAddr) -}}
{{- fail (printf "%s: the PFCP address %q is unspecified, broadcast or loopback; it must be this UPF's own N4 address (bind address and Node ID)" $where $pfcpAddr) -}}
{{- end -}}
{{- /* N4 never shares an address with N3 or N9 (user decision Q7, 9 Nov 2026; the UPF
       opens its N4-u GTP-U endpoint on the N4 address). The N4 address is the PFCP
       address in every mode (vips.n4, when set, must equal it), so it is compared
       itself: firecell-5gc.upfN4N3Check does not compare addresses for HA items, and
       upfHaAddrCheck lets one item own its VIPs and its PFCP address. */ -}}
{{- range $k := list "n3" "n9" -}}
{{- with get $vips $k -}}
{{- if eq .ip $pfcpAddr -}}
{{- fail (printf "%s: the N4 (PFCP) address %s is also vips.%s: N4 and %s must not share an IP address (user decision Q7, 9 Nov 2026)" $where $pfcpAddr $k (upper $k)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- with get $vips "n4" -}}
{{- if ne $pfcpAddr .ip -}}
{{- fail (printf "%s: vips.n4 %s must be the PFCP address the SMF uses (pfcpHost/hostPfcpIP %q): the same Node ID and N4 address move (LLD §15.7)" $where .ip $pfcpAddr) -}}
{{- end -}}
{{- end -}}
{{- /* Every HA item uses the host's N4 macvlan (galaxy host_macvlans; n4Interface): a
       chart-created one (hostPfcpMacvlan, pfcp-macvlan-init) would add the N4 address
       outside the lease with vips.n4, and in a pair it would stay on both nodes after an
       uninstall (the post-delete hook leaves HA items alone). */ -}}
{{- if coalesce $inst.hostPfcpMacvlan $v.upf.hostPfcpMacvlan -}}
{{- fail (printf "%s: hostPfcpMacvlan must be empty in HA mode: pfcp-macvlan-init would create the N4 macvlan and address outside the host's lease setup (with vips.n4 outside the lease), and an uninstall leaves HA host interfaces alone; use n4Interface (the host macvlan, galaxy host_macvlans)" $where) -}}
{{- end -}}
{{- /* PFCP Node ID (proposed UF-37; LLD §4.1, §7.3, §15.7 item 1; lane12 I-27 D3/D4): set
       per item, an FQDN or an IPv4 address, never a pod or ClusterIP address, distinct
       across upf.instances[] (each pair member has its own; the two pods of a takeover
       item are one UPF and share it; firecell-5gc.upfHaCheck refuses any reuse). It
       is this UPF's host in the SMF upf_pool[], upfs[] and upf_ha members: the SMF
       compares the Node ID with the host exactly and resolves it for N4.
       - FQDN: upf.pfcp_node_id_fqdn. It must resolve to this UPF's N4 address (pair:
         the member's own pinned pfcpHost; single/takeover: the N4 address, vips.n4
         when set, which moves with the lease). Not a ClusterIP Service: a ClusterIP is a
         virtual Service address the UPF does not own (no local interface carries it;
         PFCP replies leave from the pod or host address), so it cannot be a stable
         PFCP Node ID or N4 peer address.
         FIXME(limitation): the chart cannot check what the name resolves to.
       - IPv4: upf.ha.node_id_ipv4 (LLD §7.3; UP-1, accelleran/cn5g-upf#139, checks that it equals the N4 address), so
         it must be pfcpHost/hostPfcpIP: pair the member's own pinned N4 address,
         never a pair VIP; single/takeover the N4 address, which is vips.n4 when set
         (the lease-moved address keeps the Node ID across a restart elsewhere,
         UF-25). Refused inside upf.ha.podCidr or upf.ha.serviceCidr (ClusterIPs).
         FIXME(limitation): UF-37 is proposed, not decided; for FQDN-only Node IDs
         delete the IPv4 branch below. */ -}}
{{- $nodeId := toString ($ha.pfcpNodeId | default "") | trim -}}
{{- if not $nodeId -}}
{{- fail (printf "%s.pfcpNodeId is required in HA mode (UF-37): this UPF's PFCP Node ID, an FQDN that resolves to its N4 address, or its N4 IPv4 address (%s); never a pod or ClusterIP address" $where $pfcpAddr) -}}
{{- end -}}
{{- $nodeIdFqdn := "" -}}
{{- $nodeIdIpv4 := "" -}}
{{- if regexMatch "^(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(\\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])){3}$" $nodeId -}}
{{- /* IPv4 branch (delete for FQDN-only Node IDs). */ -}}
{{- range $k, $d := dict "podCidr" "the pod network: a pod address is not a stable Node ID" "serviceCidr" "the Service network: a ClusterIP is a virtual Service address the UPF does not own (no local interface carries it; PFCP replies leave from the pod or host address), so it cannot be a stable PFCP Node ID or N4 peer address" -}}
{{- $c := toString (dig "ha" $k (ternary "10.42.0.0/16" "10.43.0.0/16" (eq $k "podCidr")) $v.upf) -}}
{{- if not (regexMatch (include "firecell-5gc.upfHaCidrRe" $) $c) -}}
{{- fail (printf "upf.ha.%s must be an IPv4 CIDR such as %s (got %q)" $k (ternary "10.42.0.0/16" "10.43.0.0/16" (eq $k "podCidr")) $c) -}}
{{- end -}}
{{- if include "firecell-5gc.ipv4InCidr" (list $nodeId $c) -}}
{{- fail (printf "%s.pfcpNodeId %s is in %s (upf.ha.%s %s; default the k3s one)" $where $nodeId $d $k $c) -}}
{{- end -}}
{{- end -}}
{{- if eq $mode "pair" -}}
{{- range $k, $a := $vips -}}
{{- if eq $nodeId $a.ip -}}
{{- fail (printf "%s.pfcpNodeId %s is the pair's %s VIP: a pair member's Node ID is its own pinned N4 address (pfcpHost) or its own FQDN, never a pair VIP (UF-37)" $where $nodeId $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if ne $nodeId $pfcpAddr -}}
{{- fail (printf "%s.pfcpNodeId %s must be this UPF's N4 address, pfcpHost/hostPfcpIP (%s): UF-37: upf.ha.node_id_ipv4 must equal the N4 address (UP-1 checks it)" $where $nodeId $pfcpAddr) -}}
{{- end -}}
{{- $nodeIdIpv4 = $nodeId -}}
{{- else -}}
{{- if not (include "firecell-5gc.upfHaFqdnOk" $nodeId) -}}
{{- fail (printf "%s.pfcpNodeId %q is neither an IPv4 address nor an FQDN the UPF accepts (3 to 253 characters, labels of 1 to 63 letters, digits or '-', not at either end, last label not all digits)" $where $nodeId) -}}
{{- end -}}
{{- $cd := toString (dig "ha" "clusterDomain" "cluster.local" $v.upf | default "cluster.local") | trimSuffix "." | lower -}}
{{- $lc := lower $nodeId -}}
{{- if or (hasSuffix ".svc" $lc) (eq $lc $cd) (hasSuffix (printf ".%s" $cd) $lc) -}}
{{- fail (printf "%s.pfcpNodeId %q is a cluster DNS name (.svc, or upf.ha.clusterDomain %s): it resolves to a ClusterIP or a pod IP, neither of which the UPF owns as a stable N4 address; use a name that resolves to its N4 address (UF-37)" $where $nodeId $cd) -}}
{{- end -}}
{{- $nodeIdFqdn = $nodeId -}}
{{- end -}}
{{- $smfHost := $nodeId -}}
{{- /* Per-host resources (UP-10, F-8/UF-38): two hostNetwork UPFs on one node must not
       share the TUN device or the BPF pin root. Defaults from the instance name:
       tun-<suffix> (at most 15 characters, IFNAMSIZ; else tun-<8 hex of its sha256>)
       and /sys/fs/bpf/<instance>, the pin prefix the chart already gives the UPF
       (UPF_BPF_PIN_PREFIX). firecell-5gc.upfHaNodeShareCheck refuses a clash between
       instances that can run on one node. */ -}}
{{- $tunBase := trimPrefix "-" ($inst.suffix | default "" | toString) | default "upf" -}}
{{- $tunDef := printf "tun-%s" $tunBase -}}
{{- if not (regexMatch "^[A-Za-z0-9_-]{1,15}$" $tunDef) -}}
{{- $tunDef = printf "tun-%s" (trunc 8 (sha256sum $appName)) -}}
{{- end -}}
{{- $tun := toString ($ha.tunDevice | default $tunDef) -}}
{{- if not (regexMatch "^[A-Za-z0-9_-]{1,15}$" $tun) -}}
{{- fail (printf "%s.tunDevice %q is not a name the UPF accepts for its TUN device (1-15 of A-Z a-z 0-9 _ -; no '.')" $where $tun) -}}
{{- end -}}
{{- /* UP-10 (accelleran/cn5g-upf#140, merged 3642a03c): in pair mode the UPF refuses tun_device tun0 and
       the peer's own default name tun-m<1-member_id>. */ -}}
{{- if and (eq $mode "pair") (has $tun (list "tun0" (printf "tun-m%d" (sub 1 $member)))) -}}
{{- fail (printf "%s.tunDevice %q: in pair mode the UPF refuses tun0 and the peer member's default name (UP-10); leave ha.tunDevice empty or use another name" $where $tun) -}}
{{- end -}}
{{- range $k, $d := dict "n3" $n3 "n4" $n4 "n6" $n6 "n9" $n9 -}}
{{- if eq $d $tun -}}
{{- fail (printf "%s.tunDevice %q is also the %s interface" $where $tun $k) -}}
{{- end -}}
{{- end -}}
{{- $pinRoot := toString ($ha.pinRoot | default (printf "/sys/fs/bpf/%s" $appName)) | trimSuffix "/" -}}
{{- if or (not (regexMatch "^/sys/fs/bpf(/[A-Za-z0-9_.-]+)+$" $pinRoot)) (regexMatch "/\\.\\.?(/|$)" $pinRoot) -}}
{{- fail (printf "%s.pinRoot %q must be a directory under /sys/fs/bpf (the bpf-fs mount), e.g. /sys/fs/bpf/%s" $where $pinRoot $appName) -}}
{{- end -}}
{{- /* Pins (two-release upgrade of a pair or takeover group, see firecell-5gc.upfHaRolloutNote):
       ha.pin holds the item's pod (takeover: the primary), ha.takeoverPin the takeover pod,
       at the values of its live Deployment and ConfigMap, so its pod template does not
       change while the other pod of the group moves. All keys are required: a partial
       pin would let the held pod change after all. */ -}}
{{- $pins := dict -}}
{{- range $r, $key := dict "primary" "pin" "takeover" "takeoverPin" -}}
{{- $p := get $ha $key -}}
{{- if and $p (not (kindIs "map" $p)) -}}
{{- fail (printf "%s.%s must be a map {upfImage, agentImage, config} (got %v)" $where $key $p) -}}
{{- end -}}
{{- if $p -}}
{{- if and (eq $r "takeover") (ne $mode "takeover") -}}
{{- fail (printf "%s.takeoverPin is only for mode takeover (got mode %s); ha.pin holds this item's pod" $where $mode) -}}
{{- end -}}
{{- range $pk, $_ := $p -}}
{{- if eq $pk "checksums" -}}
{{- fail (printf "%s.%s.checksums is not a pin key any more: an HA pod carries no checksum/config or checksum/healthz (only checksum/oai-upf-hostnet, which follows from %s.config)" $where $key $key) -}}
{{- end -}}
{{- if not (has $pk (list "upfImage" "agentImage" "config")) -}}
{{- fail (printf "%s.%s.%s is not a pin key (upfImage, agentImage, config)" $where $key $pk) -}}
{{- end -}}
{{- end -}}
{{- range $pk := list "upfImage" "agentImage" "config" -}}
{{- if not (get $p $pk) -}}
{{- fail (printf "%s.%s.%s is required: a pin holds the pod at the values of its live Deployment and ConfigMap, all of them (values.yaml, upf.instances[].ha.pin)" $where $key $pk) -}}
{{- end -}}
{{- end -}}
{{- range $pk := list "upfImage" "agentImage" -}}
{{- if not (regexMatch "^[^\\s]+$" (toString (get $p $pk))) -}}
{{- fail (printf "%s.%s.%s %q is not an image reference" $where $key $pk (toString (get $p $pk))) -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "string" (get $p "config")) -}}
{{- fail (printf "%s.%s.config must be the text of the live hostnet ConfigMap (key basic_nrf_config_ebpf_oai_upf_hostnet.yaml)" $where $key) -}}
{{- end -}}
{{- $_ := set $pins $r (dict "key" $key "upfImage" (toString $p.upfImage) "agentImage" (toString $p.agentImage) "config" $p.config) -}}
{{- end -}}
{{- end -}}
{{- /* Witnesses: a host:port list, the item's ha.witness, else the chart-wide
       upf.ha.witness. One witness (today's shape) or three with a majority (AD-551;
       LLD §15.5 option (b), UF-26): an instance holds its lease only while two of the
       three grant it, so losing any one server (its witness included) never stops a
       UPF that still reaches the other two. Two witnesses are refused (a majority of
       two is both, so either loss stops the UPF), and so are more than three (only
       three servers). The hosts must differ: two entries on one host fall together. */ -}}
{{- $witness := $ha.witness | default (dig "ha" "witness" list $v.upf) | default list -}}
{{- if not (kindIs "slice" $witness) -}}{{- $witness = list $witness -}}{{- end -}}
{{- if not $witness -}}
{{- fail (printf "%s.witness is required (or upf.ha.witness for every item): a list of host:port, one witness or three (LLD §4.3, §15.5)" $where) -}}
{{- end -}}
{{- $wl := list -}}
{{- $wHosts := list -}}
{{- range $witness -}}
{{- $w := toString . -}}
{{- if not (regexMatch "^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?:[0-9]{1,5}$" $w) -}}
{{- fail (printf "%s.witness: %q is not host:port" $where $w) -}}
{{- end -}}
{{- $p := int (last (splitList ":" $w)) -}}
{{- if or (lt $p 1) (gt $p 65535) -}}
{{- fail (printf "%s.witness: port of %q must be 1-65535" $where $w) -}}
{{- end -}}
{{- $wh := lower (first (splitList ":" $w)) -}}
{{- if has $wh $wHosts -}}
{{- fail (printf "%s.witness: host %s is listed twice; each witness runs on its own server" $where $wh) -}}
{{- end -}}
{{- $wHosts = append $wHosts $wh -}}
{{- $wl = append $wl $w -}}
{{- end -}}
{{- if not (has (len $wl) (list 1 3)) -}}
{{- fail (printf "%s.witness: one witness or three (got %d): with three the lease needs a majority of two; two witnesses would need both, so losing either would stop the UPF" $where (len $wl)) -}}
{{- end -}}
{{- /* UPF-PAIR-WITNESS-SHAPE: the UPF HA agent refuses a witness list in pair mode
       (cn5g-upf agent_config.hpp): a pair keeps one witness and its peer lease. */ -}}
{{- if and (eq $mode "pair") (gt (len $wl) 1) -}}
{{- fail (printf "%s.witness: a pair takes one witness (got %d); a list of three is for single mode and takeover only, and the UPF HA agent refuses it in pair mode (a pair keeps one witness and its peer lease)" $where (len $wl)) -}}
{{- end -}}
{{- /* TEID range (LLD §4.7): pair member 0 [1, 2^31-1], member 1 [2^31, 2^32-1], single
       and takeover [1, 2^32-1]. The UPF derives it from member_id and mode
       (upf_ha_teid_range, cn5g-upf 02095c17 upf_ha_config.hpp); the chart only
       repeats it in a rendered comment. There is no override (AD-208): UP-1 has no
       teid_range key and refuses unknown upf.ha keys. */ -}}
{{- $lo := "1" -}}{{- $hi := "4294967295" -}}
{{- if eq $mode "pair" -}}
{{- if eq $member 0 -}}{{- $hi = "2147483647" -}}{{- else -}}{{- $lo = "2147483648" -}}{{- end -}}
{{- end -}}
{{- /* Takeover TEIDs (upf.ha.upf.takeoverTeid): shared (default, today) gives both pods
       [1, 2^32-1]; halves gives the primary pod [1, 2^31-1] and the takeover pod
       [2^31, 2^32-1] (upf.ha.teid_half low / high), so a session the takeover pod
       creates during the restore never takes a TEID the restore still needs (the UPF
       reserves restored TEIDs outside its half without moving its counter). */ -}}
{{- $teidSplit := toString (dig "ha" "upf" "takeoverTeid" "shared" $v.upf | default "shared") -}}
{{- if not (has $teidSplit (list "shared" "halves")) -}}
{{- fail (printf "upf.ha.upf.takeoverTeid must be shared or halves (got %q)" $teidSplit) -}}
{{- end -}}
{{- $teidHalves := and (eq $mode "takeover") (eq $teidSplit "halves") -}}
{{- if hasKey $ha "teidRange" -}}
{{- fail (printf "%s.teidRange: not supported by the UPF; it derives the TEID range from member_id (pair member 0 [1, 2^31-1], member 1 [2^31, 2^32-1], single [1, 2^32-1]) and refuses an unknown upf.ha key at start (cn5g-upf parse_ha, AD-208)" $where) -}}
{{- end -}}
{{- /* Key references (LLD §15.1 item 3, §15.3; UF-29 incl. UF-30; UF-45 (a)). The chart
       never creates or holds key bytes; the site creates these objects before the install.
       - links: one HMAC link Secret per link (UF-45 (a), work/lane4/uf45-secret-names.md):
         w-m0 (witness <-> member 0), w-m1 (witness <-> member 1, pair only) and m0-m1
         (the two members, pair only). A pod mounts only its own links: pair member m
         w-m<m> and m0-m1; single w-m0; takeover: both pods w-m0 (the takeover pod is
         member 0 with a new incarnation, UF-25). Data keys secret (>= 32 bytes) and
         key_id, plus next_secret/next_key_id during a rotation (the agent's names).
         The old one-key-per-group ha.authSecret is refused;
       - memberKeys: the Secret with the pod's Ed25519 private key (FENCED tokens, YIELD,
         relocated requests): "primary" is the item's pod (a pair member, the single UPF,
         the takeover primary). In takeover the takeover pod is member 0 too and mounts
         the same Secret (UF-25, lane4 NM1: "the same UPF identity as the primary");
         otherwise firecell-5gc.upfHaCheck refuses two pods on one member Secret;
       - publicKeys: the ConfigMap with the public keys of the group's signers and the
         witness, mounted in every pod of the group. */ -}}
{{- if hasKey $ha "authSecret" -}}
{{- fail (printf "%s.authSecret (one HMAC key for the whole group) is replaced by ha.linkSecrets (UF-45 (a): one Secret per link, witnessM0, witnessM1, m0M1; each pod mounts only its own links)" $where) -}}
{{- end -}}
{{- if hasKey $ha "takeoverMemberKeySecret" -}}
{{- fail (printf "%s.takeoverMemberKeySecret is gone: in mode takeover the takeover pod is member 0 (UF-25, lane4 NM1) and mounts ha.memberKeySecret, like the primary" $where) -}}
{{- end -}}
{{- $ls := $ha.linkSecrets | default dict -}}
{{- if not (kindIs "map" $ls) -}}
{{- fail (printf "%s.linkSecrets must be a map {witnessM0, witnessM1, m0M1}" $where) -}}
{{- end -}}
{{- $linkKeys := dict "witnessM0" "w-m0" "witnessM1" "w-m1" "m0M1" "m0-m1" -}}
{{- $modeLinks := ternary (list "witnessM0" "witnessM1" "m0M1") (list "witnessM0") (eq $mode "pair") -}}
{{- range $k, $_ := $ls -}}
{{- if not (hasKey $linkKeys $k) -}}
{{- fail (printf "%s.linkSecrets.%s is not a link (witnessM0, witnessM1, m0M1)" $where $k) -}}
{{- end -}}
{{- if not (has $k $modeLinks) -}}
{{- fail (printf "%s.linkSecrets.%s is only for mode pair (mode %s has the link witnessM0 only)" $where $k $mode) -}}
{{- end -}}
{{- end -}}
{{- $links := dict -}}
{{- range $k := $modeLinks -}}
{{- $l := get $linkKeys $k -}}
{{- $_ := set $links $l (toString (get $ls $k | default (printf "%s-ha-link-%s" $group $l))) -}}
{{- end -}}
{{- $seenLink := dict -}}
{{- range $l, $n := $links -}}
{{- with get $seenLink $n -}}
{{- fail (printf "%s.linkSecrets: links %s and %s both name Secret %q; each link has its own Secret (UF-45 (a))" $where . $l $n) -}}
{{- end -}}
{{- $_ := set $seenLink $n $l -}}
{{- end -}}
{{- $memberKeys := dict "primary" (toString ($ha.memberKeySecret | default (printf "%s-ha-member-key" $appName))) -}}
{{- if eq $mode "takeover" -}}
{{- $_ := set $memberKeys "takeover" (get $memberKeys "primary") -}}
{{- end -}}
{{- $pubKeys := toString ($ha.publicKeys | default (printf "%s-ha-public-keys" $group)) -}}
{{- $names := dict "memberKeySecret" (get $memberKeys "primary") "publicKeys" $pubKeys -}}
{{- range $l, $n := $links -}}{{- $_ := set $names (printf "linkSecrets (link %s)" $l) $n -}}{{- end -}}
{{- range $k, $n := $names -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$" $n) -}}
{{- fail (printf "%s.%s %q is not a Kubernetes object name (lower case, digits, - and ., at most 253)" $where $k $n) -}}
{{- end -}}
{{- end -}}
{{- /* UF-68 path probe (accelleran/cn5g-upf#159, merged into rc-03 as 40b64a08; head 8bf483e1;
       src/upf_ha/agent_config.hpp L377 probe_port, L379 own {n4, n3}, L393 peer
       {n4, n3, port}, start checks from L553). ha.probe {port, addrs} gives each node's
       own N4 and N3 macvlan addresses (galaxy host_macvlans), never a service address:
       - pair: own = addrs[this member's node], own.n4 = its pinned N4 address
         (pfcpHost/hostPfcpIP, the same value as node_id_ipv4, UF-37); peer = addrs[the
         other member's node]; n4 and n3 required;
       - single: own = addrs[its node]; takeover: the primary pod own = addrs[nodes[0]],
         the takeover pod own = addrs[nodes[1]]; n4 required, n3 optional; no peer;
       - IPv4 unicast only; own and peer never share an address on a path; no probe
         address is a service address (the VIPs, and in single/takeover the
         lease-moved N4 address).
       port: the agent's probe_port (default 7790, 1024-65535), rendered only when set;
       peer.port is not rendered (the agent defaults it to probe_port; both members carry
       the same ha.probe, upfHaCheck). ha.probe is required on every HA item: the agent
       from #159 on refuses to start without own.n4 (agent_config.hpp L554). */ -}}
{{- $probe := dict -}}
{{- if not (hasKey $ha "probe") -}}
{{- fail (printf "%s.probe is required: the HA agent (accelleran/cn5g-upf#159, rc-03 40b64a08) refuses to start without ha_agent.own.n4; set ha.probe.addrs to each node's own N4 (and in a pair N3) macvlan address (values.yaml, upf.instances[].ha.probe)" $where) -}}
{{- end -}}
{{- if hasKey $ha "probe" -}}
{{- $pr := $ha.probe -}}
{{- if not (kindIs "map" $pr) -}}
{{- fail (printf "%s.probe must be a map {port, addrs} (got %v)" $where $pr) -}}
{{- end -}}
{{- range $k, $_ := $pr -}}
{{- if not (has $k (list "port" "addrs")) -}}
{{- fail (printf "%s.probe.%s is not a key (port, addrs)" $where $k) -}}
{{- end -}}
{{- end -}}
{{- $port := "" -}}
{{- if hasKey $pr "port" -}}
{{- $port = include "firecell-5gc.wholeNumber" $pr.port -}}
{{- if or (not $port) (lt (int64 $port) 1024) (gt (int64 $port) 65535) -}}
{{- fail (printf "%s.probe.port %v: the agent's probe_port, 1024-65535 (default 7790 when unset)" $where $pr.port) -}}
{{- end -}}
{{- end -}}
{{- $addrsIn := $pr.addrs | default dict -}}
{{- if not (kindIs "map" $addrsIn) -}}
{{- fail (printf "%s.probe.addrs must be a map of node name to {n4, n3} (got %v)" $where $addrsIn) -}}
{{- end -}}
{{- $podNodes := ternary (list $node) (list $node $peerNode) (eq $mode "single") -}}
{{- range $n, $_ := $addrsIn -}}
{{- if not (has (toString $n) $podNodes) -}}
{{- fail (printf "%s.probe.addrs.%s: not a node of ha.nodes (%v)" $where $n $podNodes) -}}
{{- end -}}
{{- end -}}
{{- $svc := dict -}}
{{- range $k, $a := $vips -}}{{- $_ := set $svc $a.ip (printf "vips.%s" $k) -}}{{- end -}}
{{- if ne $mode "pair" -}}{{- $_ := set $svc $pfcpAddr "the N4 service address (pfcpHost/hostPfcpIP)" -}}{{- end -}}
{{- $ipRe := "^(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(\\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])){3}$" -}}
{{- $addrs := dict -}}
{{- range $n := $podNodes -}}
{{- $e := get $addrsIn $n -}}
{{- if not $e -}}
{{- fail (printf "%s.probe.addrs.%s is required: the own N4%s address of the UPF pod on node %s" $where $n (ternary " and N3" "" (eq $mode "pair")) $n) -}}
{{- end -}}
{{- if not (kindIs "map" $e) -}}
{{- fail (printf "%s.probe.addrs.%s must be a map {n4, n3} (got %v)" $where $n $e) -}}
{{- end -}}
{{- range $k, $_ := $e -}}
{{- if not (has $k (list "n4" "n3")) -}}
{{- fail (printf "%s.probe.addrs.%s.%s is not a key (n4, n3)" $where $n $k) -}}
{{- end -}}
{{- end -}}
{{- $req := ternary (list "n4" "n3") (list "n4") (eq $mode "pair") -}}
{{- $out := dict -}}
{{- range $k := list "n4" "n3" -}}
{{- $ip := toString (get $e $k | default "") -}}
{{- if and (not $ip) (has $k $req) -}}
{{- fail (printf "%s.probe.addrs.%s.%s is required in mode %s" $where $n $k $mode) -}}
{{- end -}}
{{- if $ip -}}
{{- if not (regexMatch $ipRe $ip) -}}
{{- fail (printf "%s.probe.addrs.%s.%s %q must be an IPv4 address (no name, no prefix length)" $where $n $k $ip) -}}
{{- end -}}
{{- $o1 := int (index (splitList "." $ip) 0) -}}
{{- if or (eq $ip "0.0.0.0") (eq $o1 127) (ge $o1 224) -}}
{{- fail (printf "%s.probe.addrs.%s.%s %s is not a unicast address (unspecified, loopback, multicast, reserved or broadcast); the agent binds and sends its probes on it" $where $n $k $ip) -}}
{{- end -}}
{{- with get $svc $ip -}}
{{- fail (printf "%s.probe.addrs.%s.%s %s is %s: a probe address is the node's own macvlan address, never a service address the agent moves (UPF_HA_ADDRESSES)" $where $n $k $ip .) -}}
{{- end -}}
{{- $_ := set $out $k $ip -}}
{{- end -}}
{{- end -}}
{{- $_ := set $addrs $n $out -}}
{{- end -}}
{{- if eq $mode "pair" -}}
{{- if ne (get (get $addrs $node) "n4") $pfcpAddr -}}
{{- fail (printf "%s.probe.addrs.%s.n4 %s must be this member's pinned N4 address, pfcpHost/hostPfcpIP %s (the same value as node_id_ipv4, UF-37)" $where $node (get (get $addrs $node) "n4") $pfcpAddr) -}}
{{- end -}}
{{- end -}}
{{- if ne $mode "single" -}}
{{- range $k := list "n4" "n3" -}}
{{- $a := get (get $addrs $node) $k -}}
{{- if and $a (eq $a (get (get $addrs $peerNode) $k)) -}}
{{- fail (printf "%s.probe.addrs: nodes %s and %s both have %s %s; each node has its own probe address on a path" $where $node $peerNode $k $a) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $probe = dict "port" $port "addrs" $addrs -}}
{{- end -}}
{{- toJson (dict
  "mode" $mode "group" $group "member" $member "nodes" $nodes "node" $node "peerNode" $peerNode
  "vips" $vips "vipCidrs" $vipCidrs "witness" $wl "teidLo" $lo "teidHi" $hi
  "links" $links "memberKeys" $memberKeys "publicKeys" $pubKeys "ensEdge" (eq (include "firecell-5gc.flag" (list $ha.ensEdge false)) "true")
  "smfHost" $smfHost "pfcpAddr" $pfcpAddr "pfcpNodeId" $nodeId "pfcpNodeIdFqdn" $nodeIdFqdn "pfcpNodeIdIpv4" $nodeIdIpv4 "appName" $appName "where" $where
  "tunDevice" $tun "pinRoot" $pinRoot "pins" $pins "probe" $probe "teidHalves" $teidHalves
  "devs" (dict "n3" $n3 "n4" $n4 "n6" $n6 "n9" $n9) "n9on" $n9on) -}}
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
{{- if include "firecell-5gc.upfHaOn" (dict "ctx" $ "inst" $inst) -}}
{{- $hosts = append $hosts (toString (get (get $inst "ha" | default dict) "pfcpNodeId" | default "")) -}}
{{- end -}}
{{- end -}}
{{- /* PFCP Node IDs: an HA item's ha.pfcpNodeId, an item without HA its SMF host
       (pfcpHost, hostPfcpIP); one owner each (a takeover's two pods are one UPF). */ -}}
{{- $nodeIds := dict -}}
{{- range $idx, $inst := $v.upf.instances -}}
{{- if not (include "firecell-5gc.upfHaOn" (dict "ctx" $ "inst" $inst)) -}}
{{- with toString ($inst.pfcpHost | default $inst.hostPfcpIP | default "") -}}
{{- $_ := set $nodeIds . (printf "upf.instances[%d] (oai-upf%s), its SMF host" (int $idx) ($inst.suffix | default "" | toString)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $idx, $inst := $v.upf.instances -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- if $h.mode -}}
{{- $w := toJson $h.witness -}}
{{- if and $witness (ne $w $witness) -}}
{{- fail (printf "%s.witness %s differs from another HA instance (%s): every HA item uses the same witness set (the SMF has one, LLD §7.2; galaxy runs the set on its servers)" $h.where $w $witness) -}}
{{- end -}}
{{- $witness = $w -}}
{{- if has $h.group $hosts -}}
{{- fail (printf "%s.pairId %q is also an SMF UPF host: pair names must be distinct from hosts (LLD §7.2)" $h.where $h.group) -}}
{{- end -}}
{{- with get $nodeIds $h.pfcpNodeId -}}
{{- fail (printf "%s.pfcpNodeId %q is also the PFCP Node ID of %s: each UPF (each pair member) has its own Node ID, and the SMF tells the UPFs apart by it (LLD §4.1, UF-37)" $h.where $h.pfcpNodeId .) -}}
{{- end -}}
{{- $_ := set $nodeIds $h.pfcpNodeId $h.where -}}
{{- /* What the member serves, which both members of a pair must share: a standby that
       takes over serves the active's sessions with its own SMF entry and UPF config.
       poolState is left out on purpose (an operator may drain one member). */ -}}
{{- $snat := ternary $inst.enableSnat $v.upf.enableSnat (hasKey $inst "enableSnat") -}}
{{- $served := dict "dnns" ($inst.dnns | default list) "nssai" ($inst.nssai | default list) "n9.enabled" $h.n9on "enableSnat" (include "firecell-5gc.flag" (list $snat true)) -}}
{{- $_ := set $groups $h.group (append (get $groups $h.group | default list) (merge (dict "served" $served) $h)) -}}
{{- end -}}
{{- end -}}
{{- /* Ed25519 member keys (LLD §15.1 item 3: "Each member's private key is in that
       member's own Secret only"; UF-29/UF-30): one Secret per member, never shared by
       two members (the takeover pod is member 0 and shares the primary's, UF-25), and
       never an HMAC link Secret (a link Secret is mounted at both ends of the link).
       HMAC link Secrets (UF-45 (a)): one per link, so never in two groups. */ -}}
{{- $memberKeyOwner := dict -}}
{{- $authOwner := dict -}}
{{- range $group, $members := $groups -}}
{{- range $members -}}
{{- range $l, $n := .links -}}
{{- $o := printf "the HMAC link Secret %s (ha.linkSecrets) of HA group %s" $l $group -}}
{{- with get $authOwner $n -}}
{{- if ne . $o -}}
{{- fail (printf "HA group %s: Secret %q is %s and also %s; each link has its own Secret (UF-45 (a))" $group $n $o .) -}}
{{- end -}}
{{- end -}}
{{- $_ := set $authOwner $n $o -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $group, $members := $groups -}}
{{- range $h := $members -}}
{{- range $role := list "primary" -}}
{{- with get $h.memberKeys $role -}}
{{- $pod := printf "%s.%s (pod %s%s)" $h.where (ternary "takeoverMemberKeySecret" "memberKeySecret" (eq $role "takeover")) $h.appName (ternary "-takeover" "" (eq $role "takeover")) -}}
{{- with get $authOwner . -}}
{{- fail (printf "%s: Secret %q is also %s, which both ends of that link mount; each member's Ed25519 private key must be in that member's own Secret only (LLD §15.1 item 3, UF-29/UF-30)" $pod (get $h.memberKeys $role) .) -}}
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
{{- range $k := list "nodes" "vipCidrs" "witness" "ensEdge" "links" "publicKeys" "probe" -}}
{{- if ne (toJson (get $m0 $k)) (toJson (get $m1 $k)) -}}
{{- fail (printf "pair %s: ha.%s differs between the members (%s vs %s); both items must carry the same value" $group (ternary "vips" (ternary "linkSecrets" $k (eq $k "links")) (eq $k "vipCidrs")) (toJson (get $m0 $k)) (toJson (get $m1 $k))) -}}
{{- end -}}
{{- end -}}
{{- range $k, $a := $m0.served -}}
{{- if ne (toJson $a) (toJson (get $m1.served $k)) -}}
{{- fail (printf "pair %s: %s differs between the members (%s: %s, %s: %s); a hot-standby member must serve what the active serves (its SMF entry and UPF config take over the sessions)" $group $k $m0.where (toJson $a) $m1.where (toJson (get $m1.served $k))) -}}
{{- end -}}
{{- end -}}
{{- if eq $m0.pfcpAddr $m1.pfcpAddr -}}
{{- fail (printf "pair %s: both members use the PFCP address %s; each member has its own N4 address and Node ID (LLD §4.1)" $group $m0.pfcpAddr) -}}
{{- end -}}
{{- if and (le (int64 $m0.teidLo) (int64 $m1.teidHi)) (le (int64 $m1.teidLo) (int64 $m0.teidHi)) -}}
{{- fail (printf "pair %s: TEID ranges overlap (%s [%s, %s], %s [%s, %s]); the members must never hand out the same TEID (LLD §4.7)" $group $m0.where $m0.teidLo $m0.teidHi $m1.where $m1.teidLo $m1.teidHi) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- include "firecell-5gc.upfHaAddrCheck" . -}}
{{- include "firecell-5gc.upfHaNodeShareCheck" . -}}
{{- $live := dig "ha" "liveFingerprints" dict $v.upf | default dict -}}
{{- if not (kindIs "map" $live) -}}
{{- fail (printf "upf.ha.liveFingerprints must be a map of Deployment name to the firecell.io/upf-ha-pod-template annotation of the live Deployment (got %v)" $live) -}}
{{- end -}}
{{- range $n, $e := $live -}}
{{- if kindIs "map" $e -}}
{{- range $k, $_ := $e -}}
{{- if not (has $k (list "podTemplate" "pinned" "available")) -}}
{{- fail (printf "upf.ha.liveFingerprints.%s.%s is not a key (podTemplate, pinned, available)" $n $k) -}}
{{- end -}}
{{- end -}}
{{- else if not (or (kindIs "string" $e) (kindIs "invalid" $e)) -}}
{{- fail (printf "upf.ha.liveFingerprints.%s must be the annotation string or {podTemplate, pinned, available} (got %v)" $n $e) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  Per-host resources (UP-10, F-8/UF-38): two hostNetwork UPFs that can run on one node
  must not share the TUN device (upf.ha.tun_device) or the BPF pin root (upf.ha.pin_root,
  UPF_BPF_PIN_PREFIX; one may not be inside the other either).
  Nodes an item can run on: HA pair ha.nodes[member], takeover both ha.nodes, single
  ha.nodes[0]; an item without HA the node of upf.nodeSelector kubernetes.io/hostname,
  else any node (conservative: upf.affinity and other node labels are not evaluated).
  An item without HA uses tun0 (the UPF default) and /sys/fs/bpf/oai-upf<suffix>.
  FIXME(limitation): two items without HA are not checked against each other
  (unchanged behaviour; the UPF config of an item without HA has no upf.ha keys).
  Called by firecell-5gc.upfHaCheck. Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaNodeShareCheck" -}}
{{- $v := .Values -}}
{{- $anyNode := "" -}}
{{- with dig "nodeSelector" "kubernetes.io/hostname" "" $v.upf -}}{{- $anyNode = toString . -}}{{- end -}}
{{- $items := list -}}
{{- range $idx, $inst := $v.upf.instances -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- $app := printf "oai-upf%s" ($inst.suffix | default "" | toString) -}}
{{- if $h.mode -}}
{{- $nodes := list $h.node -}}
{{- if eq $h.mode "takeover" -}}{{- $nodes = list $h.node $h.peerNode -}}{{- end -}}
{{- $items = append $items (dict "what" (printf "upf.instances[%d] (%s)" (int $idx) $app) "ha" true "nodes" $nodes "tun" $h.tunDevice "pin" $h.pinRoot "group" $h.group "devs" (uniq (concat (list $h.devs.n3 $h.devs.n6) (ternary (list $h.devs.n9) (list) $h.n9on)))) -}}
{{- else -}}
{{- $pn3 := coalesce $inst.n3Interface $v.upf.n3Interface "eth0" | toString -}}
{{- /* N9 counts only with N9 on (the UPF opens no N9 datapath otherwise), so an item
       that only inherits a global upf.n9Interface is not refused (review R8-2). */ -}}
{{- $pn9cfg := $inst.n9 | default dict -}}
{{- $pn9on := and (kindIs "map" $pn9cfg) (eq (include "firecell-5gc.flag" (list (get $pn9cfg "enabled") false)) "true") -}}
{{- $pdevs := uniq (concat (list $pn3 (coalesce $inst.n6Interface $v.upf.n6Interface $pn3 | toString)) (ternary (list (coalesce $inst.n9Interface $v.upf.n9Interface $pn3 | toString)) (list) $pn9on)) -}}
{{- $items = append $items (dict "what" (printf "upf.instances[%d] (%s)" (int $idx) $app) "ha" false "nodes" (ternary (list $anyNode) (list) (ne $anyNode "")) "tun" "tun0" "pin" (printf "/sys/fs/bpf/%s" $app) "group" "" "devs" $pdevs) -}}
{{- end -}}
{{- end -}}
{{- range $i, $a := $items -}}
{{- range $j, $b := $items -}}
{{- if and (lt $i $j) (or $a.ha $b.ha) -}}
{{- $where := "" -}}
{{- if not $a.nodes -}}{{- $where = printf "%s has no node constraint" $a.what -}}
{{- else if not $b.nodes -}}{{- $where = printf "%s has no node constraint" $b.what -}}
{{- else -}}
{{- range $n := $a.nodes -}}{{- if and (not $where) (has $n $b.nodes) -}}{{- $where = printf "both can run on node %s" $n -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if $where -}}
{{- if eq $a.tun $b.tun -}}
{{- fail (printf "%s and %s both use the TUN device %q and can run on one node (%s): two hostNetwork UPFs on one host need distinct upf.ha.tun_device (UP-10); set ha.tunDevice (at most 15 characters) on the HA item" $b.what $a.what $a.tun $where) -}}
{{- end -}}
{{- /* Data netdevs (N3/N6/N9): one XDP program per device, and a UPF's preStop
       detaches it, so two UPFs that can run on one node must not share a device.
       The two pods of one HA group (a pair's members, a takeover item's primary
       and takeover pods) never run on one node, so they may use the same names. */ -}}
{{- if not (and $a.group (eq $a.group $b.group)) -}}
{{- range $d := $a.devs -}}
{{- if has $d $b.devs -}}
{{- fail (printf "%s and %s both use the data interface %q (N3/N6/N9) and can run on one node (%s): each hostNetwork UPF attaches its own XDP program and detaches it on stop, so they need distinct macvlans (n3Interface/n6Interface/n9Interface; galaxy host_macvlans)" $b.what $a.what $d $where) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if or (eq $a.pin $b.pin) (hasPrefix (printf "%s/" $a.pin) $b.pin) (hasPrefix (printf "%s/" $b.pin) $a.pin) -}}
{{- fail (printf "%s (BPF pin root %s) and %s (%s) can run on one node (%s): two hostNetwork UPFs on one host need distinct, non-nested pin roots (UP-10, upf.ha.pin_root = UPF_BPF_PIN_PREFIX); set ha.pinRoot on the HA item" $b.what $b.pin $a.what $a.pin $where) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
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
  against the other pods of its group, so two members never share a node and a takeover
  pod never shares one with its own primary (LLD §4.1, §15.7). upf.nodeSelector is not
  used here (the node is explicit); upf.affinity is kept and the anti-affinity terms are
  added to it. upf.tolerations apply as before. With upf.ha.antiAffinity primaries,
  every pod but a takeover pod also gets firecell-5gc.upfPrimariesApartTerm.
  dict keys: ctx, h (firecell-5gc.upfHa), node, role (primary, takeover; default primary).
*/ -}}
{{- define "firecell-5gc.upfHaPlacement" -}}
{{- $aff := deepCopy (.ctx.Values.upf.affinity | default dict) -}}
{{- $paa := get $aff "podAntiAffinity" | default dict -}}
{{- $req := get $paa "requiredDuringSchedulingIgnoredDuringExecution" | default list -}}
{{- $req = append $req (dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "firecell.io/upf-ha-group" .h.group))) -}}
{{- if and (eq (include "firecell-5gc.upfAntiAffinity" .ctx) "primaries") (ne (.role | default "primary") "takeover") -}}
{{- $req = append $req (include "firecell-5gc.upfPrimariesApartTerm" . | fromJson) -}}
{{- end -}}
{{- $_ := set $paa "requiredDuringSchedulingIgnoredDuringExecution" $req -}}
{{- $_ := set $aff "podAntiAffinity" $paa -}}
nodeSelector:
  kubernetes.io/hostname: {{ .node | quote }}
affinity:
  {{- toYaml $aff | nindent 2 }}
{{- end -}}

{{- /*
  upf.ha.antiAffinity (one strategy key for how UPF pods share servers):
  - group (default, today): HA pods stay apart from the pods of their own group only;
    pods without HA keep upf.affinity / their own affinity.
  - primaries: in addition, every UPF pod that is not a takeover pod (items without HA,
    pair members, single and takeover primaries) stays apart from every other such UPF
    pod. A takeover pod waits fenced and holds nothing until it claims, so it may run
    next to another UPF instance (never next to its own primary: the group rule).
  Returns the value. Context: root.
*/ -}}
{{- define "firecell-5gc.upfAntiAffinity" -}}
{{- $m := toString (dig "ha" "antiAffinity" "group" .Values.upf | default "group") -}}
{{- if not (has $m (list "group" "primaries")) -}}
{{- fail (printf "upf.ha.antiAffinity must be group or primaries (got %q)" $m) -}}
{{- end -}}
{{- $m -}}
{{- end -}}

{{- /* The required anti-affinity term of upf.ha.antiAffinity primaries, as JSON: no
       other UPF pod of this chart (label firecell.io/upf-instance) that is not a
       takeover pod (label firecell.io/upf-ha-role takeover; NotIn also selects pods
       without the label) on the same host. */ -}}
{{- define "firecell-5gc.upfPrimariesApartTerm" -}}
{{- toJson (dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchExpressions" (list (dict "key" "firecell.io/upf-instance" "operator" "Exists") (dict "key" "firecell.io/upf-ha-role" "operator" "NotIn" "values" (list "takeover"))))) -}}
{{- end -}}

{{- /*
  SMF_UPF_CONTINUITY for the SMF pods: the SMF's UPF continuity provider, read once at
  start (none | takeover | pair | nplus1; the SMF's default is none). pair when any item
  is in mode pair (the pair provider; takeover items behave as with none there),
  takeover when any item is in mode takeover, else none (single is today's code path).
  The chart writes the env only when it is not none, so the default render is unchanged.
  Context: root.
*/ -}}
{{- define "firecell-5gc.upfContinuity" -}}
{{- $modes := list -}}
{{- if .Values.upf.enabled -}}
{{- range (.Values.upf.instances | default list) -}}
{{- $modes = append $modes (include "firecell-5gc.upfHaModeOf" (dict "ctx" $ "inst" .)) -}}
{{- end -}}
{{- end -}}
{{- if has "pair" $modes -}}pair{{- else if has "takeover" $modes -}}takeover{{- else -}}none{{- end -}}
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
  The signer names of an HA group, comma separated: m0, m1 (pair); primary (single and
  takeover: the takeover pod is member 0 and signs as primary with the same key, UF-25;
  never add a second takeover signer: the agent's verify map is keyed by (pair, node,
  key_id), so a second key under signer 0 would silently replace the first).
  dict: h (firecell-5gc.upfHa).
*/ -}}
{{- define "firecell-5gc.upfHaSigners" -}}
{{- if eq .mode "pair" -}}m0, m1{{- else -}}primary{{- end -}}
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
  Pair mode: the UPF does not refuse to start while a VIP is present (UP-11 binds the
  VIPs with IP_FREEBIND either way, cn5g-upf #143). The UP-7 agent adds VIPs only after
  the UPF is connected on ctl.sock and healthy, and a ctl.sock disconnect fences it
  (removes the VIPs) (LLD UF-46), so a VIP never draws traffic to a UPF that is still
  loading. No claimed-style gate file for pair mode. FIXME(limitation, UP-7 daemon):
  not in the merged image yet; until then this init step's clean-up is the only
  guard at pod start.
  FIXME(limitation): the name of the relocated mark file (relocated in the agent
  state directory) is the chart's; the agent's state format is open (UP-7, UP-5b).
  dict keys: ctx, h, appName.
*/ -}}
{{- define "firecell-5gc.upfHaCleanupInit" -}}
{{- $v := .ctx.Values -}}
- name: upf-ha-addr-cleanup
  image: {{ $v.global.busyboxImage | default (printf "%s/busybox:stable" $v.global.imageRegistry) }}
  imagePullPolicy: {{ $v.global.imagePullPolicy }}
  # UID 0 stated, not inherited from the busybox image (lane12 r10 n2): NET_ADMIN is
  # effective only for root (AD-203), and the step removes files on /run/upf-ha.
  securityContext:
    runAsUser: 0
    runAsNonRoot: false
    allowPrivilegeEscalation: false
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
      rm -f /run/upf-ha/agent.ready /run/upf-ha/agent.alive /run/upf-ha/agent.start /run/upf-ha/claimed /run/upf-ha/yield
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
  Exec probe test of an agent marker file holding a CLOCK_BOOTTIME value (seconds,
  /proc/uptime format), shell builtins only (read, parameter expansion, test). UF-39
  (lane12 review, 2 Dec): the value is checked against the WRITER's start, the
  CLOCK_BOOTTIME value the agent writes atomically to /run/upf-ha/agent.start as its
  first step after removing ready and claimed. It passes when agent.start exists, the
  value is at or after it and not later than now + 2 s (a future or epoch value
  fails), and, when maxAge > 0, not older than maxAge seconds. A missing or
  malformed agent.start or marker fails. Whole seconds: a marker written in the same
  second as agent.start passes (by design). A file without a trailing newline is read
  like one with it (read returns non-zero at EOF but sets the value). dict keys: file,
  maxAge.
*/ -}}
{{- define "firecell-5gc.upfHaBoottimeTest" -}}
read -r n _ < /proc/uptime && n=${n%.*} && { read -r s _ < /run/upf-ha/agent.start || [ -n "$s" ]; } && case "$s" in ''|*[!0-9.]*) exit 1;; esac && s=${s%.*} && [ "$s" -le $(( n + 2 )) ] && { read -r a _ < {{ .file }} || [ -n "$a" ]; } && case "$a" in ''|*[!0-9.]*) exit 1;; esac && a=${a%.*} && [ "$a" -ge "$s" ] && [ "$a" -le $(( n + 2 )) ]{{ if gt (int .maxAge) 0 }} && [ $(( n - a )) -le {{ int .maxAge }} ]{{ end }}
{{- end -}}

{{- /*
  The HA agent as a native sidecar (initContainers[] with restartPolicy Always,
  Kubernetes 1.29+): it starts after the other init steps and before the UPF
  container (whose start waits for the startup probe), keeps running beside it, and
  stops after it. hostNetwork comes from the pod. No CPU limit (P2-10).
  FIXME(limitation): the agent's command line, environment and marker files are the
  chart's proposal; UP-7 (agent) defines them. Capabilities (AD-211-upd, lane4): NET_ADMIN
  (rtnetlink add/delete of the VIPs) and NET_RAW (AF_PACKET for gARP and the DAD ARP
  probes) only. No BPF: under LLD §15.15.5 option (ii) the agent never calls bpf(); it
  maps the lease map through the fd the UPF passes in HELLO. So the agent has no bpf-fs
  mount either. No DAC_OVERRIDE, SYS_ADMIN, privileged or hostPID. Writable: only
  /run/upf-ha (Memory emptyDir, shared with the UPF for ctl.sock; markers and their
  .tmp files) and /var/lib/upf-ha (hostPath, the dirname of ha_agent.counter_state);
  everything else is read-only (readOnlyRootFilesystem).
  Keys (LLD §15.1 item 3, §15.3; UF-29/UF-30; UF-45 (a)): /run/upf-ha-auth/<link>
  holds this pod's HMAC link Secrets only (pair member m: w-m<m> and m0-m1; single and
  takeover: w-m0), /run/upf-ha-member-key this member's Ed25519 private key (no other
  member mounts that Secret; the takeover pod is member 0 too, UF-25),
  /run/upf-ha-public-keys the public keys of the group's signers and the witness.
  UPF_HA_SIGNER names this pod's signer: m<member> in a pair, primary otherwise.
  FIXME(limitation): the file names inside the key Secrets and the public-key
  ConfigMap are the agent's (UP-7); the signer names are the chart's proposal.
  dict keys: ctx, h, appName, role (member in a pair; primary or takeover otherwise),
  keyRole (primary or takeover: the pod's role; both mount h.memberKeys primary), peerNode (the
  node of the other pod of the group; "" in mode single), image (optional: the agent
  image of a pinned pod, ha.pin / ha.takeoverPin agentImage; "" = upf.ha.agent.image).
*/ -}}
{{- define "firecell-5gc.upfHaAgentSidecar" -}}
{{- $v := .ctx.Values -}}
{{- $a := dig "ha" "agent" dict $v.upf -}}
- name: upf-ha-agent
  image: {{ .image | default $a.image }}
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
    # Marker files on the pod's Memory emptyDir /run/upf-ha, which outlives an agent
    # container restart (only the clean-up init step clears it, at pod start).
    # FIXME(UP-7, lane4): agent contract the probes below and the UPF claim wait rely on:
    # - at start, before anything else, the agent removes agent.ready, claimed and
    #   yield, then writes agent.start (its own start time);
    # - whenever it stops holding the lease (fence, superseded, relocated, yield, the
    #   ctl.sock-disconnect penalty), it unlinks claimed first, before it removes the
    #   addresses (LLD §15.14 claimed bullet, UF-48, AD-85);
    # - on yield (written by the upf container's preStop, LLD §15.14 item 6, UF-47,
    #   AD-84; the kubelet also runs that preStop when it restarts only the upf
    #   container, so per LLD UF-54 / AD-91 the agent acts once per stamp and ends
    #   a yield on a UPF generation change (HELLO.upf_start_boot_ns), not on EOF or
    #   disconnect; a stamp older than the current UPF's HELLO is ignored and
    #   unlinked; it makes no switch when it is not ACTIVE; its own SIGTERM is a
    #   yield plus a hold; the
    #   stamp is CLOCK_BOOTTIME (/proc/uptime), never wall clock; the chart never
    #   deletes yield after a restart, only the clean-up init at pod start) it
    #   hands over (pair: planned switch; single/takeover: lease released) and removes
    #   the service addresses;
    # - it writes agent.alive before any step that can block, then at least once a
    #   second;
    # - every write is atomic (a temporary file in /run/upf-ha, then rename);
    # - agent.start, agent.ready, agent.alive and claimed each hold a CLOCK_BOOTTIME
    #   value in seconds (/proc/uptime format) taken when written;
    # - claimed is written only after the service addresses are added (DAD done, every
    #   address of UPF_HA_ADDRESSES on its device, LLD §15.7 step 3), never before.
    # The probes and the claim wait accept a value only from agent.start (the current
    # agent's start) to now + 2 s, so a file left by the previous agent container, a
    # future or an epoch value fails.
    - name: UPF_HA_START_FILE
      value: /run/upf-ha/agent.start
    - name: UPF_HA_READY_FILE
      value: /run/upf-ha/agent.ready
    {{- if dig "liveness" "enabled" true $a }}
    - name: UPF_HA_ALIVE_FILE
      value: /run/upf-ha/agent.alive
    {{- end }}
    {{- if has .h.mode (list "single" "takeover") }}
    # The UPF container starts its process only once claimed holds a value at or after
    # agent.start (claim done by the current agent).
    - name: UPF_HA_CLAIM_FILE
      value: /run/upf-ha/claimed
    {{- end }}
    - name: UPF_HA_STATE_DIR
      value: /var/lib/upf-ha
    - name: UPF_HA_AUTH_DIR
      value: /run/upf-ha-auth
    - name: UPF_HA_SIGNER
      value: {{ ternary (printf "m%d" (int .h.member)) "primary" (eq .h.mode "pair") | quote }}
    - name: UPF_HA_MEMBER_KEY_DIR
      value: /run/upf-ha-member-key
    - name: UPF_HA_PUBLIC_KEYS_DIR
      value: /run/upf-ha-public-keys
    - name: UPF_BPF_PIN_PREFIX
      value: {{ .h.pinRoot | quote }}
    {{- $pr := toString (dig "pairReturn" "off" $a) }}
    {{- $prKey := "upf.ha.agent.pairReturn" }}
    {{- /* PAIR-RETURN-MEMBER: upf.instances[].ha.agent.pairReturn overrides the
           chart-wide value for this member only, so turning it on for a fenced
           member does not roll its peer. Absent or null: the chart-wide value. */}}
    {{- with .inst }}
    {{- $ia := dig "ha" "agent" dict . }}
    {{- if and (kindIs "map" $ia) (hasKey $ia "pairReturn") (not (kindIs "invalid" (get $ia "pairReturn"))) }}
    {{- $pr = toString (get $ia "pairReturn") }}
    {{- $prKey = printf "upf.instances[] (oai-upf%s).ha.agent.pairReturn" (toString (.suffix | default "")) }}
    {{- end }}
    {{- end }}
    {{- /* An unquoted off in a values file is YAML boolean false. */}}
    {{- if eq $pr "false" }}{{ $pr = "off" }}{{ end }}
    {{- if not (has $pr (list "off" "resync")) }}
    {{- fail (printf "%s %q: off or resync" $prKey $pr) }}
    {{- end }}
    {{- if and (eq $pr "resync") (eq .h.mode "pair") }}
    # Pair return (cn5g-upf agent_pair_return.hpp): FENCED -> SYNCING once the peer
    # holds the role; a former active flushes its sessions first.
    - name: UPF_HA_PAIR_RETURN
      value: resync
    {{- end }}
  # UID 0 on purpose (lane12 #154/#1974 review): the key Secrets are mounted 0400 and,
  # without a pod fsGroup, owned by root; the agent refuses a key file that group or
  # other can read (cn5g-upf#154). As root, NET_ADMIN and NET_RAW are effective (for a
  # non-root UID capabilities.add only sets the bounding set, AD-203). Never set a pod
  # fsGroup on an HA UPF pod: it makes the Secret files group-readable (0440). AD-211-upd.
  securityContext:
    runAsUser: 0
    runAsGroup: 0
    runAsNonRoot: false
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    seccompProfile:
      type: RuntimeDefault
    capabilities:
      drop: [ALL]
      add: [NET_ADMIN, NET_RAW]
  resources:
    {{- toYaml $a.resources | nindent 4 }}
  {{- $pt := $a.probeTimeoutSeconds | default 3 | int }}
  # Ready: agent.ready holds a value from agent.start (this agent's start) on.
  startupProbe:
    exec:
      command:
        - /bin/sh
        - -c
        - {{ include "firecell-5gc.upfHaBoottimeTest" (dict "file" "/run/upf-ha/agent.ready" "maxAge" 0) | quote }}
    periodSeconds: 1
    failureThreshold: {{ $a.startupWaitSeconds | default 120 | int }}
    timeoutSeconds: {{ $pt }}
  {{- $lv := $a.liveness | default dict }}
  {{- if dig "enabled" true $lv }}
  # Hung agent: its alive value is older than maxAgeSeconds (or older than
  # agent.start).
  livenessProbe:
    exec:
      command:
        - /bin/sh
        - -c
        - {{ include "firecell-5gc.upfHaBoottimeTest" (dict "file" "/run/upf-ha/agent.alive" "maxAge" ($lv.maxAgeSeconds | default 10 | int)) | quote }}
    periodSeconds: {{ $lv.periodSeconds | default 2 | int }}
    failureThreshold: {{ $lv.failureThreshold | default 3 | int }}
    timeoutSeconds: {{ $pt }}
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
    {{- $pl := include "firecell-5gc.upfHaPodLinks" (dict "h" .h) | fromJson }}
    {{- range $l := list $pl.witness $pl.peer }}
    {{- if $l }}
    - name: upf-ha-link-{{ $l }}
      mountPath: /run/upf-ha-auth/{{ $l }}
      readOnly: true
    {{- end }}
    {{- end }}
    - name: upf-ha-member-key
      mountPath: /run/upf-ha-member-key
      readOnly: true
    - name: upf-ha-public-keys
      mountPath: /run/upf-ha-public-keys
      readOnly: true
{{- end -}}

{{- /* The HMAC links of one pod (UF-45 (a)): JSON {witness: <link>, peer: <link or "">}.
       pair member m: w-m<m> + m0-m1; single and takeover (both pods): w-m0, no peer.
       dict keys: h. */ -}}
{{- define "firecell-5gc.upfHaPodLinks" -}}
{{- if eq .h.mode "pair" -}}
{{- toJson (dict "witness" (printf "w-m%d" (int .h.member)) "peer" "m0-m1") -}}
{{- else -}}
{{- toJson (dict "witness" "w-m0" "peer" "") -}}
{{- end -}}
{{- end -}}

{{- /*
  Volumes of an HA UPF pod: the shared run directory (UPF control socket
  /run/upf-ha/ctl.sock, LLD §7.3; agent marker files), the agent state on the node
  (send counter /var/lib/upf-ha/counter and the relocated mark, kept across pod
  restarts, §7.3, §15.3, §15.6), this pod's HMAC link Secrets (UF-45 (a),
  firecell-5gc.upfHaPodLinks), this member's Ed25519 key Secret (h.memberKeys[keyRole],
  the same Secret for both takeover pods; §15.1 item 3, UF-29/UF-30, UF-25) and the
  group's public-key ConfigMap. All are references only: the chart
  never creates or holds key bytes (§7.3); the site creates them before the install.
  A missing one keeps the pod from starting (fail closed).
  FIXME(limitation): restart elsewhere (takeover): each node has its own state
  directory, so the takeover instance does not see the other node's send counter. Its
  agent starts a new sender incarnation of member 0 (UPF_HA_ROLE takeover; UF-25,
  work/lane4/uf45-secret-names.md) or recovers the counter from the witness (§15.3,
  UP-13/UP-7w); the chart cannot share the counter.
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
{{- $pl := include "firecell-5gc.upfHaPodLinks" (dict "h" .h) | fromJson }}
{{- range $l := list $pl.witness $pl.peer }}
{{- if $l }}
- name: upf-ha-link-{{ $l }}
  secret:
    secretName: {{ get $.h.links $l }}
    defaultMode: 0400
{{- end }}
{{- end }}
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
  dict keys: ctx, h, appName, part, role (agent part: primary or takeover, default primary).
*/ -}}
{{- define "firecell-5gc.upfHaUpfConfig" -}}
{{- $v := .ctx.Values -}}
{{- $u := dig "ha" "upf" dict $v.upf -}}
{{- $a := dig "ha" "agent" "config" dict $v.upf -}}
{{- $h := .h -}}
{{- /* Explanatory text in this define stays in template comments, never in the
       rendered config: the hostnet ConfigMap is hashed into every HA pod's template
       (checksum/oai-upf-hostnet, the rollout guard), so a rendered comment edit would
       restart both members of a pair (review R7-1). Only value-derived comments
       (Secret names, TEID range) are rendered. */ -}}
{{- if eq .part "upf" }}
  {{- /* UPF hot-standby pair (LLD-UPF-SEAMLESS-FAILOVER §7.3). In pair mode the
         N3/N6/N9 addresses are these VIPs, not the interface addresses (§4.6); n9 ""
         = the N3 VIP (N9 off; with N9 on a pair needs ha.vips.n9, checked in
         firecell-5gc.upfHa). */}}
  ha:
    enabled: true
    {{- /* takeover = restart elsewhere (UF-25, §15.7): the UPF runs in single mode on
           whichever node claimed; the agent (UPF_HA_MODE takeover, UP-13) decides when
           it starts. */}}
    mode: {{ ternary "single" $h.mode (eq $h.mode "takeover") }}
    {{- /* single mode: pair is the name of this UPF's witness lease. */}}
    pair: {{ $h.group | quote }}
    member_id: {{ int $h.member }}
    {{- /* AD-208: only the keys cn5g-upf parse_ha accepts (02095c17
           upf_config_yaml.cpp L1262-1345; it refuses any other key at start). The HMAC
           link keys are the agent's (ha_agent, LLD §7.3); tests/upf_ha_keys_test.yaml
           checks this block against that list. */}}
    {{- if $h.teidHalves }}
    {{- $takeoverPod := eq ($.role | default "primary") "takeover" }}
    # teid [{{ ternary "2147483648" "1" $takeoverPod }}, {{ ternary "4294967295" "2147483647" $takeoverPod }}], from teid_half
    teid_half: {{ ternary "high" "low" $takeoverPod }}
    {{- else }}
    # teid [{{ $h.teidLo }}, {{ $h.teidHi }}], from member_id
    {{- end }}
    address:
      n3: {{ $h.vips.n3.ip | quote }}
      n6: {{ $h.vips.n6.ip | quote }}
      n9: {{ (dig "n9" "ip" "" $h.vips) | quote }}
      {{- if ne $h.mode "pair" }}
      {{- /* N4 (agreed lane4/lane12/lane5, 2 Dec), single and takeover only (UP-1 rejects
             it in pair mode): the UPF takes its PFCP bind address and an IPv4 Node ID
             from this key, checks that it is on the N4 device (primary or secondary)
             with a plain bind() and fails closed otherwise; a takeover binds only after
             "claimed". It is the lease-moved N4 address (pfcpHost/hostPfcpIP; vips.n4
             must equal it). The chart cannot make it the first IPv4 of the device:
             galaxy host_macvlans gives the device its own address at boot (LLD §4.1),
             and the agent adds the lease address later. A pair member has no such key:
             its own pinned N4 address is its Node ID (IPv4) or what its FQDN resolves
             to. */}}
      n4: {{ $h.pfcpAddr | quote }}
      {{- end }}
    control_socket: /run/upf-ha/ctl.sock
    {{- /* Per-host resources (UP-10, accelleran/cn5g-upf#140): distinct for UPFs that can share a
           node; pin_root is the UPF_BPF_PIN_PREFIX of the pod. The chart always sets
           tun_device: since UP-10 the UPF's own pair default is tun-m<member_id> (not
           tun0, AD-18); the chart's default is tun-<instance> (ha.tunDevice). */}}
    pin_root: {{ $h.pinRoot | quote }}
    tun_device: {{ $h.tunDevice | quote }}
    {{- with $h.pfcpNodeIdIpv4 }}
    {{- /* PFCP Node ID (ha.pfcpNodeId, UF-37): this UPF's N4 address. */}}
    node_id_ipv4: {{ . | quote }}
    {{- end }}
    n4_hb:
      interval_ms: {{ dig "n4Hb" "intervalMs" 1000 $u | int }}
      timeout_ms: {{ dig "n4Hb" "timeoutMs" 500 $u | int }}
      misses: {{ dig "n4Hb" "misses" 3 $u | int }}
    smf_silence_hold_s: {{ $u.smfSilenceHoldS | default 300 | int }}
    mirror_lease_ms: {{ $u.mirrorLeaseMs | default 1000 | int }}
    {{- /* Standby gap resync (cn5g-upf#233, LIM-78/LIM-79): a STANDBY that heard no SMF
           seat's mirror heartbeat for longer than its leases plus this resyncs from empty
           when a seat is back; 0 = off, at most 3600. Rendered only when set, because a
           UPF without #233 refuses the key at start (AD-208): unset gives the UPF default
           (0, off) and no config change. upf.instances[].ha.upf.standbyGapResyncS wins
           over upf.ha.upf.standbyGapResyncS, so that each member's config (and its
           checksum/oai-upf-hostnet) can change in its own roll step with its own image. */}}
    {{- $sg := "" }}
    {{- if and (hasKey $u "standbyGapResyncS") (not (kindIs "invalid" (get $u "standbyGapResyncS"))) }}
    {{- $sg = get $u "standbyGapResyncS" }}
    {{- end }}
    {{- $sgKey := "upf.ha.upf.standbyGapResyncS" }}
    {{- $iu := dig "ha" "upf" dict (.inst | default dict) }}
    {{- if and (kindIs "map" $iu) (hasKey $iu "standbyGapResyncS") (not (kindIs "invalid" (get $iu "standbyGapResyncS"))) }}
    {{- $sg = get $iu "standbyGapResyncS" }}
    {{- $sgKey = printf "upf.instances[] (%s).ha.upf.standbyGapResyncS" (toString .appName) }}
    {{- end }}
    {{- if ne (toString $sg) "" }}
    {{- $sgn := int $sg }}
    {{- if or (ne (toString $sgn) (toString $sg)) (lt $sgn 0) (gt $sgn 3600) }}
    {{- fail (printf "%s must be a whole number of seconds from 0 (off) to 3600, not %v" $sgKey $sg) }}
    {{- end }}
    standby_gap_resync_s: {{ $sgn }}
    {{- end }}
    {{- /* G2 (accelleran/cn5g-upf#239): upf.ha.seat_expiry_s, pair members only, and only
           when set (unset or an empty string: no line, the UPF default 0 = off, and the
           hostnet ConfigMap and its checksum stay as before). A whole number 0-3600; the
           UPF refuses a higher value at start and warns below 21 (the SMF adoption bound,
           LIM-101). Rendered only when set because an older UPF refuses the unknown key at
           start (AD-208). upf.instances[].ha.upf.seatExpiryS wins over
           upf.ha.upf.seatExpiryS, so each member's config (and its checksum) can change in
           its own roll step with its own image (as standbyGapResyncS).
           FIXME(LIM-86): a member held by ha.pin or ha.takeoverPin takes its config text
           from the pin verbatim, so this key has no effect on it until the pin is
           removed. */}}
    {{- if eq $h.mode "pair" }}
    {{- $se := "" }}
    {{- if and (hasKey $u "seatExpiryS") (not (kindIs "invalid" (get $u "seatExpiryS"))) }}
    {{- $se = get $u "seatExpiryS" }}
    {{- end }}
    {{- $seKey := "upf.ha.upf.seatExpiryS" }}
    {{- $siu := dig "ha" "upf" dict (.inst | default dict) }}
    {{- if and (kindIs "map" $siu) (hasKey $siu "seatExpiryS") (not (kindIs "invalid" (get $siu "seatExpiryS"))) }}
    {{- $se = get $siu "seatExpiryS" }}
    {{- $seKey = printf "upf.instances[] (%s).ha.upf.seatExpiryS" (toString .appName) }}
    {{- end }}
    {{- if ne (toString $se) "" }}
    {{- $sen := int $se }}
    {{- if or (ne (toString $sen) (toString $se)) (lt $sen 0) (gt $sen 3600) }}
    {{- fail (printf "%s must be a whole number of seconds from 0 (off) to 3600, not %v" $seKey $se) }}
    {{- end }}
    seat_expiry_s: {{ $sen }}
    {{- end }}
    {{- end }}
    {{- /* LIM-101/102 Stage 2 (accelleran/cn5g-upf#246): upf.ha.seat_expiry_claim, pair
           members only, and only when set (unset or an empty string: no line, the UPF
           default "ignored", and the hostnet ConfigMap and its checksum stay as before).
           "ignored" or "required"; required leaves a dead SMF seat out of in sync only
           while another live seat claims it in its FC-HA-Mirror-HB claim list, and has no
           effect with seat_expiry_s 0 (the UPF warns at start). Rendered only when set
           because an older UPF refuses the unknown key at start (AD-208).
           upf.instances[].ha.upf.seatExpiryClaim wins over upf.ha.upf.seatExpiryClaim, so
           each member can switch in its own roll step with its own image.
           FIXME(LIM-122): set required only after the SMF seats send the claim list and
           keep their claims across a restart (COND-26).
           FIXME(LIM-86): a member held by ha.pin or ha.takeoverPin takes its config text
           from the pin verbatim, so this key has no effect on it until the pin is
           removed. */}}
    {{- if eq $h.mode "pair" }}
    {{- $sc := "" }}
    {{- if and (hasKey $u "seatExpiryClaim") (not (kindIs "invalid" (get $u "seatExpiryClaim"))) }}
    {{- $sc = get $u "seatExpiryClaim" }}
    {{- end }}
    {{- $scKey := "upf.ha.upf.seatExpiryClaim" }}
    {{- $siuc := dig "ha" "upf" dict (.inst | default dict) }}
    {{- if and (kindIs "map" $siuc) (hasKey $siuc "seatExpiryClaim") (not (kindIs "invalid" (get $siuc "seatExpiryClaim"))) }}
    {{- $sc = get $siuc "seatExpiryClaim" }}
    {{- $scKey = printf "upf.instances[] (%s).ha.upf.seatExpiryClaim" (toString .appName) }}
    {{- end }}
    {{- if ne (toString $sc) "" }}
    {{- if not (has (toString $sc) (list "ignored" "required")) }}
    {{- fail (printf "%s must be ignored or required, not %v" $scKey $sc) }}
    {{- end }}
    seat_expiry_claim: {{ toString $sc }}
    {{- end }}
    {{- end }}
{{- else if eq .part "agent" }}
{{- /* UPF HA agent (LLD §7.3), read by the upf-ha-agent sidecar from this file. */}}
ha_agent:
  probe_period_ms: {{ $a.probePeriodMs | default 50 | int }}
  t_lease_ms: {{ $a.tLeaseMs | default 150 | int }}
  t_req_ms: {{ $a.tReqMs | default 150 | int }}
  t_peer_only_max_ms: {{ $a.tPeerOnlyMaxMs | default 5000 | int }}
  {{- /* HMAC link keys (UF-45 (a), work/lane4/uf45-secret-names.md; LLD §7.3 places
         auth_secrets under ha_agent, AD-208): each link is a Secret mounted at
         auth_dir/<link> ({secret, key_id[, next_secret, next_key_id]}); UPF_HA_AUTH_DIR
         gives the same directory. */}}
  {{- $pl := include "firecell-5gc.upfHaPodLinks" (dict "h" $h) | fromJson }}
  auth_dir: /run/upf-ha-auth
  auth_secrets:
    witness: {{ $pl.witness }}{{ printf "   # Secret %s" (get $h.links $pl.witness) }}
    {{- if $pl.peer }}
    peer: {{ $pl.peer }}{{ printf "   # Secret %s" (get $h.links $pl.peer) }}
    {{- end }}
  {{- /* Ed25519 (§15.1 item 3, §15.3; UF-29/UF-30). FIXME(limitation):
         not LLD §7.3 keys; UP-7 defines the agent's names. member_key_dir holds this
         member's private key; the pod's env UPF_HA_SIGNER names the signer. No other
         member mounts it; in takeover the takeover pod is the same member 0 (UF-25). */}}
  # member key: Secret {{ get $h.memberKeys "primary" }}
  member_key_dir: /run/upf-ha-member-key
  # signers: {{ include "firecell-5gc.upfHaSigners" $h }}
  public_keys: {config_map: {{ $h.publicKeys | quote }}, dir: /run/upf-ha-public-keys}
  counter_state: /var/lib/upf-ha/counter
  n4_switch_hold_ms: {{ $a.n4SwitchHoldMs | default 10000 | int }}
  upf_dead_fence_ms: {{ $a.upfDeadFenceMs | default 2000 | int }}
  garp_ms: [{{ range $i, $g := ($a.garpMs | default (list 0 50 200)) }}{{ if $i }}, {{ end }}{{ int $g }}{{ end }}]
  {{- /* One witness: witness {address, port} (today's key). Three (AD-551): witnesses,
         a list of {address, port} in the order of ha.witness; the agent holds the lease
         only with a majority (two of three) of grants. An agent that does not know
         witnesses refuses the config at start (unknown key, AD-208), so it never runs
         on one witness while the chart means three. */}}
  {{- if eq (len $h.witness) 1 }}
  {{- $w := splitList ":" (index $h.witness 0) }}
  witness: {address: {{ index $w 0 | quote }}, port: {{ index $w 1 | int }}}
  {{- else }}
  witnesses:
  {{- range $h.witness }}
  {{- $w := splitList ":" . }}
    - {address: {{ index $w 0 | quote }}, port: {{ index $w 1 | int }}}
  {{- end }}
  {{- end }}
  {{- /* UF-68 path probe (ha.probe, see firecell-5gc.upfHa): only when set, so a release
         without it renders as before. The takeover pod probes from its own node. */}}
  {{- with $h.probe }}
  {{- with .port }}
  probe_port: {{ int64 . }}
  {{- end }}
  {{- $own := get .addrs (ternary $h.peerNode $h.node (eq ($.role | default "primary") "takeover")) }}
  own: {n4: {{ $own.n4 | quote }}{{ with $own.n3 }}, n3: {{ . | quote }}{{ end }}}
  {{- if eq $h.mode "pair" }}
  {{- $peer := get .addrs $h.peerNode }}
  peer: {n4: {{ $peer.n4 | quote }}, n3: {{ $peer.n3 | quote }}}
  {{- end }}
  {{- end }}
{{- end }}
{{- end -}}

{{- /*
  smf.upf_ha of the SMF config (LLD §7.2; contract UPF-PAIR-SMF-CONTRACT §4, §5.1),
  indent 2 inside the smf: map. Written only when upf.instances[] has a pair; empty
  otherwise, so the SMF config is unchanged. Members are the members' SMF hosts
  (upf_pool[]/upfs[] host of an HA item: its ha.pfcpNodeId, UF-37), member 0
  first. Pairs in the order of their first item.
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
{{- $witness = $h.witness -}}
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
    {{- $w := splitList ":" (index $witness 0) }}
    witness: {address: {{ index $w 0 | quote }}, port: {{ index $w 1 | int }}}
    {{- /* Three witnesses (AD-551): witness stays the first one (the key the SMF reads
           today, smf_upf_ha_config.hpp read_witness), witnesses lists all three.
           FIXME(limitation): the SMF reads one witness; a majority read of the witness
           state is not designed yet, so witnessApi is refused with three. */}}
    {{- if gt (len $witness) 1 }}
    witnesses:
    {{- range $witness }}
    {{- $wi := splitList ":" . }}
      - {address: {{ index $wi 0 | quote }}, port: {{ index $wi 1 | int }}}
    {{- end }}
    {{- end }}
    {{- $api := include "firecell-5gc.upfWitnessApi" $ | fromJson }}
    {{- if and $api.enabled (gt (len $witness) 1) }}
    {{- fail (printf "upf.ha.witnessApi.enabled with %d witnesses: the SMF's witness API client reads one witness (smf.upf_ha.witness_api.address); a majority read of the relocated and give-back state is not designed yet. Use one witness, or witnessApi.enabled false" (len $witness)) }}
    {{- end }}
    {{- if $api.enabled }}
    # W-3: witness SMF API (LLD-UPF-SEAMLESS-FAILOVER §15.16), upf.ha.witnessApi. The
    # directories are whole-directory mounts of smf/deployment.yaml.
    witness_api:
      address: {{ index $w 0 | quote }}
      port: {{ $api.port }}
      server_name: {{ $api.serverName | quote }}
      request_timeout_ms: {{ $api.requestTimeoutMs }}
      mtls: {ca: /run/smf-witness-tls/ca.crt, cert: /run/smf-witness-tls/tls.crt, key: /run/smf-witness-tls/tls.key}
      key_dir: /run/smf-witness-key
      public_keys_dir: /run/smf-witness-public-keys
    {{- end }}
{{- end }}
{{- end -}}

{{- /*
  UPF HA rollout guard (user decision 2 Dec 2026, option (b)). The pods of a pair or
  takeover group are separate Recreate Deployments, and Kubernetes has no order between
  Deployments: a release that changes the pod template of every pod of a group
  restarts them at the same time (pair: cold start, LLD §15.2; takeover: restart gap,
  §15.7 item 5). The chart cannot see the previous release's templates declaratively,
  so it compares fingerprints:
  - fingerprint: sha256 of the Deployment's spec.template as this release renders it
    (this file renders deployment-oai.yaml once more with upfHaFingerprintPass set and
    hashes the parsed spec.template of each HA Deployment); written as the Deployment
    annotation firecell.io/upf-ha-pod-template (Deployment metadata, not the pod
    template, so the annotation itself restarts nothing);
  - live fingerprint: that annotation on the live Deployment (lookup; helm install/
    upgrade and Flux), else upf.ha.liveFingerprints[<Deployment>] (for renders without
    cluster access, e.g. helm template in CI). A live Deployment without the annotation
    (made by an older chart) counts as changed. No live Deployment: nothing restarts.
  - the render fails when, in a group of two pods, both have a live fingerprint and
    both change, unless upf.ha.allowPairRestart is true. A pinned pod (ha.pin,
    ha.takeoverPin) normally keeps its fingerprint; if it still changes (a chart
    version that changes the UPF pod template itself, or a value the pin does not hold)
    the render fails all the same, so a pin cannot hide a group restart.
  - pin removal (lane12 low 4): a pod whose live Deployment carries
    firecell.io/upf-ha-pinned, is not pinned in this release and changes, restarts now;
    the render fails while another pod of its group is not fully available (live
    Deployment: availableReplicas and updatedReplicas >= replicas, observedGeneration
    >= generation), unless upf.ha.allowPairRestart is true. Availability is not "in
    sync": the chart cannot see the pair's mirror state (pair: check the standby is in
    sync before removing the pin).
  Limits: under helm template, helm install --dry-run=client or helm lint, lookup
  returns nothing and, without upf.ha.liveFingerprints, the guard checks nothing (the
  NOTES warning stays); a liveFingerprints entry given as a plain string carries no
  pin mark and no availability, so the pin-removal check is skipped for it (give
  {podTemplate, pinned, available}); a hand-edited live pod template is not seen (the
  annotation is what the chart wrote). helm rollback (and Flux rollback remediation)
  re-applies a stored release without rendering, so the guard does not run at all
  (firecell-5gc.upfHaRolloutNote).
  Returns JSON {<Deployment>: {fp, pinned, allow}} for the HA Deployments. Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaRolloutGuard" -}}
{{- $v := .Values -}}
{{- $c := dict -}}
{{- range $k, $val := . -}}{{- $_ := set $c $k $val -}}{{- end -}}
{{- $_ := set $c "upfHaFingerprintPass" true -}}
{{- $out := include (print $.Template.BasePath "/upf/deployment-oai.yaml") $c -}}
{{- $live := dig "ha" "liveFingerprints" dict $v.upf | default dict -}}
{{- $allow := eq (include "firecell-5gc.flag" (list (dig "ha" "allowPairRestart" false $v.upf) false)) "true" -}}
{{- /* Pinned pods: Deployment name -> the pin's value key. */ -}}
{{- $pinned := dict -}}
{{- range $idx, $inst := $v.upf.instances -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- range $r, $p := ($h.pins | default dict) -}}
{{- $_ := set $pinned (ternary (printf "%s-takeover" $h.appName) $h.appName (eq $r "takeover")) (printf "upf.instances[%d].ha.%s" (int $idx) $p.key) -}}
{{- end -}}
{{- end -}}
{{- $res := dict -}}
{{- $groups := dict -}}
{{- range $doc := splitList "\n---" $out -}}
{{- $d := fromYaml $doc -}}
{{- if eq (toString (get $d "kind")) "Deployment" -}}
{{- $tpl := dig "spec" "template" dict $d -}}
{{- $grp := toString (dig "metadata" "labels" "firecell.io/upf-ha-group" "" $tpl) -}}
{{- if $grp -}}
{{- $name := toString $d.metadata.name -}}
{{- $fp := sha256sum (toJson $tpl) -}}
{{- $pin := get $pinned $name | default "" -}}
{{- $_ := set $res $name (dict "fp" $fp "pinned" $pin) -}}
{{- $old := "" -}}
{{- $state := "new" -}}
{{- $wasPinned := "" -}}
{{- $avail := "" -}}
{{- $l := lookup "apps/v1" "Deployment" $v.global.namespace $name -}}
{{- if $l -}}
{{- $state = "live" -}}
{{- $old = toString (dig "metadata" "annotations" "firecell.io/upf-ha-pod-template" "" $l) -}}
{{- $wasPinned = toString (dig "metadata" "annotations" "firecell.io/upf-ha-pinned" "" $l) -}}
{{- /* A Deployment scaled to 0 (the NMS lifecycle Role can do that) is not available:
       want at least 1, or the guard would count a stopped peer as serving. */ -}}
{{- $want := max 1 (int (dig "spec" "replicas" 1 $l)) -}}
{{- $a := int (dig "status" "availableReplicas" 0 $l) -}}
{{- $u := int (dig "status" "updatedReplicas" 0 $l) -}}
{{- $ok := and (ge $a $want) (ge $u $want) (ge (int64 (dig "status" "observedGeneration" 0 $l)) (int64 (dig "metadata" "generation" 0 $l))) -}}
{{- $avail = ternary "yes" (printf "available %d/%d, updated %d/%d" $a $want $u $want) $ok -}}
{{- else if hasKey $live $name -}}
{{- $state = "upf.ha.liveFingerprints" -}}
{{- $e := get $live $name -}}
{{- if kindIs "map" $e -}}
{{- $old = toString ($e.podTemplate | default "") -}}
{{- $wasPinned = toString ($e.pinned | default "") -}}
{{- if hasKey $e "available" -}}
{{- $avail = ternary "yes" "available false (upf.ha.liveFingerprints)" (eq (include "firecell-5gc.flag" (list $e.available false)) "true") -}}
{{- end -}}
{{- else -}}
{{- $old = toString ($e | default "") -}}
{{- end -}}
{{- end -}}
{{- $changed := and (ne $state "new") (ne $old $fp) -}}
{{- $what := "" -}}
{{- if $changed -}}
{{- if not $old -}}
{{- $what = printf "%s (%s: no fingerprint, made by an older chart)" $name $state -}}
{{- else -}}
{{- $what = printf "%s (%s %s, now %s)" $name $state (trunc 12 $old) (trunc 12 $fp) -}}
{{- end -}}
{{- if $pin -}}
{{- $what = printf "%s, pinned by %s but its pod template still changes: the pin holds the images and the config, not the chart's own pod template (this chart version, or a value the pin does not hold, changes it)" $what $pin -}}
{{- end -}}
{{- end -}}
{{- $g := get $groups $grp | default (dict "pods" 0 "changed" (list) "list" (list)) -}}
{{- $_ := set $g "pods" (add1 $g.pods) -}}
{{- if $what -}}{{- $_ := set $g "changed" (append $g.changed $what) -}}{{- end -}}
{{- $_ := set $g "list" (append $g.list (dict "name" $name "changed" $changed "unpinned" (and $wasPinned (not $pin)) "wasPinned" $wasPinned "avail" $avail)) -}}
{{- $_ := set $groups $grp $g -}}
{{- $mode := toString (dig "metadata" "labels" "firecell.io/upf-ha-mode" "" $tpl) -}}
{{- $_ := set (get $res $name) "allow" (and $allow (has $mode (list "pair" "takeover"))) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if not $allow -}}
{{- range $grp, $g := $groups -}}
{{- if and (ge (int $g.pods) 2) (eq (len $g.changed) (int $g.pods)) -}}
{{- fail (printf "UPF HA rollout guard: this release changes the pod template of every pod of HA group %s: %s. Kubernetes would restart them at the same time (separate Recreate Deployments, no order between them), so the group stops forwarding (pair: cold start, LLD §15.2; takeover: restart gap, §15.7). Upgrade in two releases: (1) set ha.pin (ha.takeoverPin for an <instance>-takeover pod) on the pod that serves now (pair: the active member; takeover: the pod that claimed) to the values of its live Deployment and ConfigMap (upfImage, agentImage, config; values.yaml upf.instances[].ha.pin) and upgrade: only the other pod restarts; (2) when it is back (pair: standby, in sync; takeover: waiting, fenced), remove the pin and upgrade again: the held pod restarts and the other one serves. Or set upf.ha.allowPairRestart true to accept the group restart (maintenance window)" $grp (join "; " $g.changed)) -}}
{{- end -}}
{{- range $p := $g.list -}}
{{- if and $p.unpinned $p.changed -}}
{{- range $q := $g.list -}}
{{- if and (ne $q.name $p.name) $q.avail (ne $q.avail "yes") -}}
{{- fail (printf "UPF HA rollout guard: this release removes the pin of %s (live Deployment held by %s), so it restarts now, while %s of HA group %s is not back (%s). Removing the pin is step (2) of the two-release upgrade: wait until %s is fully available (pair: standby and in sync; takeover: waiting, fenced), then upgrade again. Or set upf.ha.allowPairRestart true to accept the group restart" $p.name $p.wasPinned $q.name $grp $q.avail $q.name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson $res -}}
{{- end -}}

{{- /*
  Rollout note for NOTES.txt (review of accelleran/helm-charts#1974, M4; user decision
  2 Dec 2026, option (b)). The pods of one HA group are separate Recreate Deployments,
  and Kubernetes has no rollout order between Deployments, so an upgrade that changes
  the UPF pod template of all of them (image, config checksum, values) restarts them at
  the same time. The chart cannot order them declaratively: maxUnavailable acts inside
  one Deployment; a StatefulSet's ordered update would share one pod template (no
  per-pod member key Secret or node pin) and order by ordinal; a Helm hook runs around
  the whole release and cannot hold one Deployment; and which pod holds the lease is
  known only at run time (after a takeover the -takeover Deployment holds). LLD §15.7
  gives no upgrade order. Instead the upgrade is split into two releases with a pin
  (ha.pin / ha.takeoverPin holds one pod at its live values), and
  firecell-5gc.upfHaRolloutGuard refuses a release that changes every pod of a group
  unless upf.ha.allowPairRestart is true. Empty when no item is in mode pair or
  takeover. Context: root.
*/ -}}
{{- define "firecell-5gc.upfHaRolloutNote" -}}
{{- $groups := list -}}
{{- $members := dict -}}
{{- $hasPair := false -}}
{{- if include "firecell-5gc.upfHaAny" . -}}
{{- range $idx, $inst := .Values.upf.instances -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ "inst" $inst "idx" $idx) | fromJson -}}
{{- if has ($h.mode | default "") (list "pair" "takeover") -}}
{{- $k := printf "%s %s" $h.mode $h.group -}}
{{- if eq $h.mode "pair" -}}{{- $hasPair = true -}}{{- end -}}
{{- if not (hasKey $members $k) -}}{{- $groups = append $groups $k -}}{{- end -}}
{{- $apps := get $members $k | default list -}}
{{- $apps = append $apps (printf "%s%s" $h.appName (ternary " (held by ha.pin)" "" (hasKey ($h.pins | default dict) "primary"))) -}}
{{- if eq $h.mode "takeover" -}}{{- $apps = append $apps (printf "%s-takeover%s" $h.appName (ternary " (held by ha.takeoverPin)" "" (hasKey ($h.pins | default dict) "takeover"))) -}}{{- end -}}
{{- $_ := set $members $k $apps -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $groups }}
WARNING: UPF HA rollout order (LLD-UPF-SEAMLESS-FAILOVER §15.7). The pods of each
group below are separate Recreate Deployments with no order between them, so an
upgrade that changes the UPF pod template of all of them (image, config, values)
restarts them at the same time:
{{- range $k := $groups }}
  - {{ $k }}: {{ join ", " (get $members $k) }}
{{- end }}
  takeover: both agents restart fenced and the first to reach the witness gets
  epoch n+1 (§15.7 item 2), so the UPF stops for the whole restart gap (§15.7 item 5,
  not measured yet) and may come back on the other node.
  pair: both members restart at once, so neither keeps forwarding, and the pair
  comes back through the cold-start rule (§15.2).
The chart cannot order these restarts. Upgrade such a group in two releases:
  1. Set ha.pin (ha.takeoverPin for an <instance>-takeover pod) on the pod that
     serves now (pair: the active member; takeover: the pod that claimed), with the
     values of its live Deployment and ConfigMap: upfImage, agentImage and config
     (values.yaml, upf.instances[].ha.pin). Upgrade: only the other pod restarts.
  2. When it is back (pair: standby and in sync; takeover: waiting, fenced), remove
     the pin and upgrade again: the held pod restarts and the other one serves.
The render refuses a release that changes the pod template of every pod of a group
(firecell.io/upf-ha-pod-template on each Deployment against the live one) unless
upf.ha.allowPairRestart is true; then treat it as a UPF restart (maintenance window).
The check needs the live Deployments: helm install/upgrade and Flux see them, helm
template does not (give upf.ha.liveFingerprints there). A pin holds the images and the
config, not the chart's own pod template: a chart version that changes the UPF pod
template itself restarts both pods (the render then refuses it all the same).
Do not use helm rollback (or Flux rollback remediation) for these groups: a rollback
re-applies a stored release without rendering, so the guard does not run and both pods
restart at once. Recover with a forward upgrade, pinning one pod as above.
{{- if eq (include "firecell-5gc.flag" (list (dig "ha" "allowPairRestart" false .Values.upf) false)) "true" }}
WARNING: upf.ha.allowPairRestart is true: this release may restart every pod of a
group at once (Deployment annotation firecell.io/upf-ha-allow-pair-restart). Set it
back to false after this upgrade.
{{- end }}
{{- if $hasPair }}
Node prerequisite of pair mode (UP-11): net.ipv4.ip_nonlocal_bind=1 on the members'
nodes (galaxy upf_ip_nonlocal_bind: true in their host_vars, accelleran/galaxy#57);
without it the UPF exits at start. Needed only until the UPF image has UP-11 with
IP_FREEBIND on the standby's N3/N9/paging sockets (lane4, in progress). A hostNetwork
pod cannot set it; the chart cannot check it.
{{- end }}
{{- end }}
{{- end -}}

{{/*
UPF HA claim-wait contract (AD-156-upd2 (f), UF-60 LLD §5.7 item 1): the startup and
liveness probe of the upf container in single/takeover mode. It passes while the
oai_upf binary runs (matched by its path, not by the waiting shell's text), or while
the claim wait's marker /run/upf-ha/claim-waiting (CLOCK_BOOTTIME seconds, rewritten
every 0.2 s) is less than 30 s old. A healthy waiting container is never restarted;
a hung wait is.
*/}}
{{- define "firecell-5gc.upfHaAliveCheck" -}}
pgrep -f '^/openair-upf/bin/oai_upf' >/dev/null && exit 0; m=; n=; read -r m _ < /run/upf-ha/claim-waiting && read -r n _ < /proc/uptime || exit 1; m=${m%.*}; n=${n%.*}; case "${m}:${n}" in *[!0-9:]*|:*|*:) exit 1 ;; esac; [ $((n - m)) -lt 30 ]
{{- end -}}
