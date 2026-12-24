{{- /*
PAIR-PORT-F1: refuse two hostNetwork UPF pods that can run on one node and would listen on
the same port. Listeners of an item (hostNetwork):
  - healthz sidecar: busybox httpd on every address, port healthPort (the item's
    healthPort, else 9090 + its index, skipping 9091: 9090, 9092, 9093, ...);
  - MnS producer: always started by the UPF image (WITH_FCAPS), port 9091 fixed in the binary
    (FIXME(UPF-MNS-PORT-F1)), bound to: the node IP when fcaps is on and the item has no own
    mnsInterface (FCAPS_MNS_LISTEN_HOST from the pod IP, which is the node IP on the host
    network); else the item's mnsInterface (top-level fcaps.mns.interface_name); else its SBI
    interface. Two producers collide when they bind the same: two on the node IP, or two on
    one interface. FIXME(UPF-MNS-NODE-IP): an mnsInterface that carries the node IP (the
    node's own NIC) next to a node-IP producer is not seen here: the render does not know
    which interface holds the node IP.
  PFCP (8805) and GTP-U (2152) bind the item's own N4/N3 interface, and the UPF has no SBI
  server (NRF client only); the HA agent's probe port binds the member's own N4/N3 addresses.
Nodes of an item: an HA item's nodes from ha (pair: its member's node; takeover: both nodes;
single: its node); a non-HA item's kubernetes.io/hostname nodeSelector (which wins), else
its optional `nodes` hint (a list of node names, used by this check only). FIXME(PAIR-PORT-F1): an item
placed by a node label (for example site: edge) and without `nodes` is not checked: the
render cannot see node labels.
dict: ctx, instances. Renders nothing.
*/ -}}
{{- define "firecell-5gc.upfHostPortCheck" -}}
{{- $ctx := .ctx -}}
{{- $items := list -}}
{{- range $idx, $inst := .instances -}}
{{- $inst = $inst | default dict -}}
{{- $suffix := ($inst.suffix | default "" | toString) -}}
{{- $hp := add 9090 $idx -}}
{{- if ge (int $hp) 9091 }}{{ $hp = add $hp 1 }}{{ end -}}
{{- with $inst.healthPort }}{{ $hp = int . }}{{ end -}}
{{- $sbi := coalesce $inst.sbiInterface $ctx.Values.upf.sbiInterface "cni0" -}}
{{- $mnsIf := coalesce $inst.mnsInterface $ctx.Values.upf.mnsInterface "" -}}
{{- $mnsBind := printf "if:%s" $sbi -}}
{{- if $mnsIf -}}{{- $mnsBind = printf "if:%s" $mnsIf -}}
{{- else if include "firecell-5gc.upfFcapsOn" (dict "ctx" $ctx "inst" $inst) -}}{{- $mnsBind = "node-ip" -}}
{{- end -}}
{{- $nodes := list -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $ctx "inst" $inst "idx" $idx) | fromJson -}}
{{- if hasKey $h "mode" -}}
{{- $nodes = list $h.node -}}
{{- if and (eq (toString $h.mode) "takeover") $h.peerNode -}}{{- $nodes = append $nodes $h.peerNode -}}{{- end -}}
{{- else -}}
{{- $ns := include "firecell-5gc.upfPlacementValue" (dict "root" $ctx "inst" $inst "key" "nodeSelector") | fromYaml -}}
{{- with $inst.nodes -}}
{{- if not (kindIs "slice" .) -}}
{{- fail (printf "upf.instances[%d] (oai-upf%s): nodes must be a list of node names (the nodes this UPF can run on, for the port check), got %v" $idx $suffix .) -}}
{{- end -}}
{{- end -}}
{{- with get ($ns | default dict) "kubernetes.io/hostname" -}}
{{- /* A hostname pin is where the pod runs: it wins over the nodes hint. */ -}}
{{- $nodes = list (toString .) -}}
{{- else -}}
{{- range ($inst.nodes | default list) }}{{ $nodes = append $nodes (toString .) }}{{ end -}}
{{- end -}}
{{- end -}}
{{- $items = append $items (dict "name" (printf "oai-upf%s" $suffix) "hp" (int $hp) "mns" $mnsBind "nodes" $nodes) -}}
{{- end -}}
{{- range $i, $a := $items -}}
{{- range $j, $b := $items -}}
{{- if lt $i $j -}}
{{- $shared := "" -}}
{{- range $a.nodes }}{{ if has . $b.nodes }}{{ $shared = . }}{{ end }}{{ end -}}
{{- if $shared -}}
{{- $why := "" -}}
{{- if eq $a.hp $b.hp -}}{{- $why = printf "both healthz on port %d" $a.hp -}}
{{- else if eq $a.hp 9091 -}}{{- $why = printf "%s healthz on port 9091 (every address) and %s's MnS on 9091" $a.name $b.name -}}
{{- else if eq $b.hp 9091 -}}{{- $why = printf "%s healthz on port 9091 (every address) and %s's MnS on 9091" $b.name $a.name -}}
{{- else if eq $a.mns $b.mns -}}{{- $why = printf "both MnS producers on port 9091 of %s (the port is fixed in the UPF): give each its own upf.instances[].mnsInterface" (ternary "the node IP" (printf "interface %s" (trimPrefix "if:" $a.mns)) (eq $a.mns "node-ip")) -}}
{{- end -}}
{{- if $why -}}
{{- fail (printf "PAIR-PORT-F1: %s and %s are hostNetwork UPFs that can run on node %s and collide: %s. Set upf.instances[].healthPort (not 9091) and a distinct upf.instances[].mnsInterface" $a.name $b.name $shared $why) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
