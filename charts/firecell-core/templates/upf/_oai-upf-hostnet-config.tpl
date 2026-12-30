{{- /*
  Per-instance OAI UPF hostNetwork config fragment (embedded in ConfigMap data).
  Params: root context $, instance dict $inst.
*/}}
{{- define "firecell-5gc.oaiUpfHostnetConfig" -}}
{{- $root := index . 0 -}}
{{- $inst := index . 1 -}}
{{- $v := $root.Values -}}
{{- /* UPF HA (HC-1): the item's list index (third element) only names it in errors. */ -}}
{{- $hidx := 0 -}}
{{- if gt (len .) 2 -}}{{- $hidx = index . 2 -}}{{- end -}}
{{- /* UPF HA: the pod role (fourth element; primary or takeover), for the takeover
       pod's own probe addresses (ha.probe). */ -}}
{{- $role := "primary" -}}
{{- if gt (len .) 3 -}}{{- $role = index . 3 -}}{{- end -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" $root "inst" $inst "idx" $hidx) | fromJson -}}
{{- $suffix := ($inst.suffix | default "" | toString) -}}
{{- $appName := printf "oai-upf%s" $suffix -}}
{{- $sbi := coalesce $inst.sbiInterface $v.upf.sbiInterface "cni0" -}}
{{- /* MnS/FCAPS bind interface — decoupled from SBI so multiple hostNetwork UPFs on one
       host don't collide on <sbi-ip>:9091. Falls back to SBI for back-compat with images
       that don't yet read nfs.upf.mns.interface_name. */ -}}
{{- $mns := coalesce $inst.mnsInterface $v.upf.mnsInterface $sbi -}}
{{- $n3 := coalesce $inst.n3Interface $v.upf.n3Interface "eth0" -}}
{{- $n6 := coalesce $inst.n6Interface $v.upf.n6Interface $n3 -}}
{{- $n4 := coalesce $inst.hostPfcpMacvlan $inst.n4Interface $v.upf.hostPfcpMacvlan $v.upf.n4Interface "eno1" -}}
{{- $n9 := coalesce $inst.n9Interface $v.upf.n9Interface $n3 -}}
{{- $n6gw := coalesce $inst.remoteN6Gw $v.upf.remoteN6Gw "" -}}
{{- /* Per-instance N9 (UL CL): instance key n9 {enabled, peers, failover}. Unset: the
       n9 block keeps only interface_name and port, so the UPF defaults apply
       (enabled false). */ -}}
{{- $n9cfg := $inst.n9 | default dict -}}
{{- if not (kindIs "map" $n9cfg) -}}
{{- fail (printf "%s: n9 must be a map {enabled, peers, failover} (got %v)" $appName $n9cfg) -}}
{{- end -}}
{{- range $k, $_ := $n9cfg -}}
{{- if not (has $k (list "enabled" "peers" "failover" "n6DownlinkNeedsN9Down")) -}}
{{- fail (printf "%s: unknown key n9.%s (allowed: enabled, peers, failover, n6DownlinkNeedsN9Down)" $appName $k) -}}
{{- end -}}
{{- end -}}
{{- range $k, $_ := ($n9cfg.failover | default dict) -}}
{{- if not (has $k (list "enableFastPath" "requireFallbackFar" "ulclForceLocalOnGap")) -}}
{{- fail (printf "%s: unknown key n9.failover.%s (allowed: enableFastPath, requireFallbackFar, ulclForceLocalOnGap)" $appName $k) -}}
{{- end -}}
{{- end -}}
{{- $n9On := eq (include "firecell-5gc.flag" (list (get $n9cfg "enabled") false)) "true" -}}
{{- /* ISL-S1-U4 (U4-2): n9.n6DownlinkNeedsN9Down -> n6_downlink_needs_n9_down (cn5g-upf,
       load-time). true lets an N6 packet match the downlink PDR of an N9 tunnel only while
       the N9 peer is down and the fast path is on; without both that PDR never matches an
       N6 packet, so true needs n9.enabled and n9.failover.enableFastPath. */ -}}
{{- $n6NeedsN9Down := "" -}}
{{- if hasKey $n9cfg "n6DownlinkNeedsN9Down" -}}
{{- $n6NeedsN9Down = include "firecell-5gc.flag" (list (get $n9cfg "n6DownlinkNeedsN9Down") false) -}}
{{- if and (eq $n6NeedsN9Down "true") (not (and $n9On (eq (include "firecell-5gc.flag" (list (get ($n9cfg.failover | default dict) "enableFastPath") false)) "true"))) -}}
{{- fail (printf "%s: n9.n6DownlinkNeedsN9Down true needs n9.enabled true and n9.failover.enableFastPath true: without them the N9 tunnel's downlink PDR never matches a packet from N6 (cn5g-upf n6_downlink_needs_n9_down)" $appName) -}}
{{- end -}}
{{- end -}}
{{- $n9Peers := list -}}
{{- range ($n9cfg.peers | default list) -}}
{{- $peer := . -}}
{{- if kindIs "map" . }}{{ $peer = .addr4 }}{{ end -}}
{{- $peer = $peer | default "" | toString | trim -}}
{{- if not (regexMatch "^[0-9]{1,3}([.][0-9]{1,3}){3}$" $peer) -}}
{{- fail (printf "%s: n9.peers entries must be IPv4 addresses (the peer UPFs' N3/N9 GTP-U addresses), got %q" $appName $peer) -}}
{{- end -}}
{{- $n9Peers = append $n9Peers $peer -}}
{{- end -}}
{{- if $n9On -}}
{{- /* Mirrors cn5g-upf validate_n9: N9 needs its own netdev (XDP attaches one program
       per netdev) with its own IPv4 address; the address is not visible here. */ -}}
{{- range $other := list (list "n3" $n3) (list "n6" $n6) (list "n4" $n4) (list "sbi" $sbi) -}}
{{- if eq $n9 (index $other 1) -}}
{{- fail (printf "%s: n9.enabled needs N9 on its own netdev, but the N9 interface %q is the %s interface; set n9Interface (or upf.n9Interface) to a dedicated netdev with its own IPv4 address" $appName $n9 (index $other 0)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $instSliceSd := "" -}}
{{- if $inst.nssai }}
{{- $instSliceSd = $inst.nssai.sd | default "" | toString -}}
{{- end }}
{{- $nwi := (index $v.coreConfig.dnns 0).dnn -}}
{{- if $inst.dnns }}
{{- $nwi = $inst.dnns | first -}}
{{- end }}
{{- /* upf.smfs / instance smfs: the SMFs this UPF opens its PFCP associations to (cn5g-upf
       upf.smfs, a list of {host}). The UPF opens them only with register_nf.general no
       (upf_n4.cpp: start_association per entry under !register_nrf), so the list with a
       registering UPF is refused here instead of being ignored there. IPv4 literals: the
       list must not need DNS. Unset or empty: no smfs key, as before. */ -}}
{{- $regNf := eq ($v.coreConfig.registerNf | toString | lower) "yes" -}}
{{- if hasKey ($inst | default dict) "registerNf" -}}
{{- $regNf = eq (include "firecell-5gc.flag" (list $inst.registerNf true)) "true" -}}
{{- end -}}
{{- $smfsRaw := ternary (get ($inst | default dict) "smfs") $v.upf.smfs (hasKey ($inst | default dict) "smfs") -}}
{{- $smfs := list -}}
{{- if not (kindIs "invalid" $smfsRaw) -}}
{{- if not (kindIs "slice" $smfsRaw) -}}
{{- fail (printf "%s: smfs must be a list of IPv4 addresses (got %v)" $appName $smfsRaw) -}}
{{- end -}}
{{- range $smfsRaw -}}
{{- $a := . | toString | trim -}}
{{- if or (not (kindIs "string" .)) (not (regexMatch "^[0-9]{1,3}([.][0-9]{1,3}){3}$" $a)) -}}
{{- fail (printf "%s: smfs entries must be quoted IPv4 addresses (the SMFs' N4 addresses), got %v" $appName .) -}}
{{- end -}}
{{- if has $a $smfs -}}
{{- fail (printf "%s: smfs lists %s twice" $appName $a) -}}
{{- end -}}
{{- $smfs = append $smfs $a -}}
{{- end -}}
{{- end -}}
{{- if and $smfs $regNf -}}
{{- fail (printf "%s: smfs needs registerNf \"no\": a UPF that registers at the NRF opens no PFCP association by itself, so the list would have no effect" $appName) -}}
{{- end -}}
{{- /* G3 (LIM-100, accelleran/cn5g-upf upf_n4.cpp:885-910, 1661-1677): with SMF seats
       (smf.activeActive, more than one seat) a pair member must not list smfs. Seats 1 and up
       use an FQDN Node ID from their pod IP; a non-empty smfs that does not list that address
       leaves the association with no peer address, so the member sends it no heartbeat,
       never declares that seat lost, never holds its sessions and never deletes a dead
       seat's copies. With smfs empty the peer address is the UDP source (needs
       smf.activeActive.n4NoMasquerade, which the seats already require, LIM-69).
       FIXME(LIM-100): a single or takeover HA item with a static smfs has the same missing
       heartbeat for seats 1 and up; refused for pair members only (the dead-seat copies). */ -}}
{{- $smfAa := $v.smf.activeActive | default dict -}}
{{- if and $smfs (eq (toString ($h.mode | default "")) "pair") $v.smf.enabled $smfAa.enabled (gt (int64 (include "firecell-5gc.wholeNumber" ($smfAa.replicas | default 1) | default "1")) 1) -}}
{{- fail (printf "%s: smfs must be empty on a UPF pair member with SMF seats (smf.activeActive.replicas %v): seats 1 and up are not in a static list, and the member then sends them no heartbeat, so a lost seat is never detected and its copies are never deleted (LIM-100). Leave smfs empty: the member takes each SMF's address from its PFCP source" $appName $smfAa.replicas) -}}
{{- end -}}
{{- /* upf.smfUnreachableHoldS / instance key: cn5g-upf
       support_features.smf_unreachable_hold_s, how long the UPF keeps the sessions of an
       SMF that stopped answering its heartbeats (0..86400 s; outside it the UPF does not
       load its configuration, so the render fails first). Written only when set. Above 0
       it needs smfs on an item without HA: such a UPF sends heartbeats only on the
       associations it opened. An HA item (upf.instances[].ha) also heartbeats the
       associations the SMF opened (cn5g-upf upf_ha_n4_health.hpp:41-43) and its hold does
       not read smfs, so it holds with smfs empty (G3, LIM-100). */ -}}
{{- $holdRaw := ternary (get ($inst | default dict) "smfUnreachableHoldS") $v.upf.smfUnreachableHoldS (hasKey ($inst | default dict) "smfUnreachableHoldS") -}}
{{- /* An HA item without its own key takes upf.ha.upf.smfUnreachableHoldS when that is
       set (empty: upf.smfUnreachableHoldS, as before), so a takeover or pair UPF keeps
       its sessions while the SMF holder moves to the other server. */ -}}
{{- if and (hasKey $h "mode") (not (hasKey ($inst | default dict) "smfUnreachableHoldS")) -}}
{{- $haHold := dig "ha" "upf" "smfUnreachableHoldS" "" $v.upf -}}
{{- if not (or (kindIs "invalid" $haHold) (eq (toString $haHold) "")) -}}{{- $holdRaw = $haHold -}}{{- end -}}
{{- end -}}
{{- $hold := "" -}}
{{- if not (or (kindIs "invalid" $holdRaw) (eq (toString $holdRaw) "")) -}}
{{- $hold = include "firecell-5gc.wholeNumber" $holdRaw -}}
{{- if or (not $hold) (lt (int64 $hold) 0) (gt (int64 $hold) 86400) -}}
{{- fail (printf "%s: smfUnreachableHoldS must be a whole number 0 to 86400 (got %#v, a %s)" $appName $holdRaw (kindOf $holdRaw)) -}}
{{- end -}}
{{- if and (gt (int64 $hold) 0) (not $smfs) (not (hasKey $h "mode")) -}}
{{- fail (printf "%s: smfUnreachableHoldS %s needs smfs (and registerNf \"no\") on a UPF without HA: it holds sessions only for an SMF it sends heartbeats to, and without HA it sends them only on the associations it opened (an HA item holds without smfs)" $appName $hold) -}}
{{- end -}}
{{- end -}}
{{- $bpfRaw := dig "enableBpfDatapath" true $v.upf -}}
{{- $schema := $v.upf.configSchema | default "mr97" | toString | lower -}}
log_level:
  general: {{ $v.coreConfig.logLevel }}
  {{- include "firecell-5gc.logLevelPerNf" (dict "ctx" $root "only" "upf" "indent" 2) }}
register_nf:
  {{- /* Per-instance registerNf (yes/no) wins over coreConfig.registerNf. */}}
  general: {{ if hasKey ($inst | default dict) "registerNf" }}{{ if eq (include "firecell-5gc.flag" (list $inst.registerNf true)) "true" }}yes{{ else }}no{{ end }}{{ else }}{{ $v.coreConfig.registerNf }}{{ end }}
http_version: {{ if $v.global.sbi.tls.enabled }}2{{ else }}{{ $v.coreConfig.httpVersion }}{{ end }}
{{- if $v.global.sbi.tls.enabled }}
# SBI TLS (global.sbi.tls): the UPF is a client of the NRF only
tls:
  enable_tls: true
  cert_certificate_path: /etc/firecell/sbi-tls/tls.crt
  cert_key_path: /etc/firecell/sbi-tls/tls.key
  ca_path: /etc/firecell/sbi-tls/ca.crt
  require_client_cert: {{ $v.global.sbi.tls.requireClientCert }}
  verify_peer: {{ $v.global.sbi.tls.verifyPeer }}
{{- end }}
{{- if $v.global.sbi.oauth2.enabled }}
oauth2:
  enable: true
  nrf_public_key_path: /etc/firecell/sbi-oauth2/public-key.pem
  token_refresh_margin_s: {{ $v.global.sbi.oauth2.tokenRefreshMarginS }}
{{- end }}

nfs:
  nrf:
    host: {{ include "firecell-5gc.oaiSbiHost" (dict "ctx" $root "name" "oai-nrf" "clusterDNS" true) }}
    sbi:
      port: 8080
      api_version: v1
      interface_name: {{ $sbi | quote }}
  smf:
    host: {{ include "firecell-5gc.oaiSbiHost" (dict "ctx" $root "name" "oai-smf" "clusterDNS" true) }}
    sbi:
      port: 8080
      api_version: v1
      interface_name: {{ $sbi | quote }}
    n4:
      interface_name: {{ $n4 | quote }}
      port: 8805
  upf:
    host: {{ $appName | quote }}
    sbi:
      port: 8080
      api_version: v1
      interface_name: {{ $sbi | quote }}
    # MnS/FCAPS management server bind (Firecell). Decoupled from SBI so N hostNetwork UPFs
    # on one host bind unique <mns-ip>:9091 instead of colliding on the shared SBI IP.
    # FCAPS code should read nfs.upf.mns.interface_name (fallback: sbi.interface_name).
    mns:
      port: 9091
      interface_name: {{ $mns | quote }}
    n3:
      interface_name: {{ $n3 | quote }}
      port: 2152
      nwi: {{ $nwi | quote }}
    n4:
      interface_name: {{ $n4 | quote }}
      port: 8805
    n6:
      interface_name: {{ $n6 | quote }}
      nwi: {{ $nwi | quote }}
    n9:
      {{- if $inst.n9 }}
      enabled: {{ $n9On }}
      {{- end }}
      interface_name: {{ $n9 | quote }}
      port: 2152
      {{- if $n9Peers }}
      # GTP-U addresses of the peer UPFs: a FAR whose outer header creation
      # address is one of them leaves on N9, any other on local N6.
      peers:
      {{- range $n9Peers }}
        - addr4: {{ . | quote }}
      {{- end }}
      {{- end }}
      {{- with $n6NeedsN9Down }}
      # N6 downlink takes the N9 tunnel's PDR only while the N9 peer is down
      # (load-time: a change needs a UPF restart).
      n6_downlink_needs_n9_down: {{ . }}
      {{- end }}
      {{- with ($n9cfg.failover | default dict) }}
      {{- $fo := . }}
      {{- $foKeys := list (list "enableFastPath" "enable_fast_path") (list "requireFallbackFar" "require_fallback_far") (list "ulclForceLocalOnGap" "ulcl_force_local_on_gap") }}
      failover:
      {{- range $foKeys }}
      {{- if hasKey $fo (index . 0) }}
        {{ index . 1 }}: {{ include "firecell-5gc.flag" (list (get $fo (index . 0)) false) }}
      {{- end }}
      {{- end }}
      {{- end }}
{{- with coalesce $inst.mnsInterface $v.upf.mnsInterface }}
# PAIR-PORT-F1: the MnS producer's bind interface as the UPF reads it (top-level
# fcaps.mns.interface_name; the image does not read nfs.upf.mns above). Its port is fixed
# (9091, FIXME(UPF-MNS-PORT-F1)), so two hostNetwork UPFs on one node need two interfaces.
fcaps:
  mns:
    interface_name: {{ . | quote }}
{{- end }}

snssais:
{{- range $v.coreConfig.nssai }}
  - &embb_slice_sst{{ .sst }}_sd{{ .sd | default "none" }}
    sst: {{ .sst }}
    {{- if .sd }}
    sd: {{ .sd }}
    {{- end }}
{{- end }}

ue_dns:
  primary_ipv4: {{ $v.coreConfig.dns.primaryIpv4 | quote }}
  secondary_ipv4: {{ $v.coreConfig.dns.secondaryIpv4 | quote }}
  {{- include "firecell-5gc.optionalKeys" (dict "indent" 2 "pairs" (list (list "primary_ipv6" $v.coreConfig.dns.primaryIpv6) (list "secondary_ipv6" $v.coreConfig.dns.secondaryIpv6))) }}

ims:
  pcscf_ipv4: {{ include "firecell-5gc.pcscfIpv4" $root | quote }}
  pcscf_ipv6: {{ $v.coreConfig.ims.pcscfIpv6 | quote }}

dnns:
{{- range $v.coreConfig.dnns }}
  - dnn: {{ .dnn | quote }}
    pdu_session_type: {{ .pduSessionType | quote }}
    {{- with .ipv4Subnet }}
    ipv4_subnet: {{ . | quote }}
    {{- end }}
    {{- include "firecell-5gc.dnnIpv6Keys" . }}
{{- end }}

upf:
  support_features:
    enable_bpf_datapath: {{ if kindIs "bool" $bpfRaw }}{{ if $bpfRaw }}yes{{ else }}no{{ end }}{{ else if or (eq ($bpfRaw | toString | lower) "false") (eq ($bpfRaw | toString | lower) "no") (eq ($bpfRaw | toString) "0") }}no{{ else }}yes{{ end }}
    enable_qos: yes
    enable_urr: {{ $v.coreConfig.smf.enableQer }}
    enable_bar: no
    enable_mar: no
    enable_snat: {{ if eq (include "firecell-5gc.flag" (list (ternary $inst.enableSnat $v.upf.enableSnat (hasKey ($inst | default dict) "enableSnat")) true)) "true" }}yes{{ else }}no{{ end }}
    enable_fr: {{ if hasKey ($inst | default dict) "enableFramedRouting" }}{{ if eq (include "firecell-5gc.flag" (list $inst.enableFramedRouting false)) "true" }}yes{{ else }}no{{ end }}{{ else if $v.upf.enableFramedRouting }}yes{{ else }}no{{ end }}
    enable_eth_pdu: {{ if $v.upf.oaiEnableEthPdu }}yes{{ else }}no{{ end }}
    {{- if $v.upf.oaiEnableEthPdu }}
    eth_dl_broadcast_enabled: {{ if $v.upf.ethDlBroadcastEnabled }}yes{{ else }}no{{ end }}
    eth_dl_flood_max_copies: {{ $v.upf.ethDlFloodMaxCopies | default 50 }}
    {{- end }}
{{- if include "firecell-5gc.ipv6UserPlane" $root }}
    # IPv6 RS/NS and RA/NA relayed between the UE and the SMF over N4-u (UDP 2152 on
    # the N4 address, which must differ from N3 and N9).
    enable_cp_relay: {{ if include "firecell-5gc.upfCpRelay" (dict "ctx" $root "inst" $inst) }}yes{{ else }}no{{ end }}
{{- end }}
    {{- include "firecell-5gc.upfDeleteSessionsOnSmfRestart" $v.upf }}
    {{- if $hold }}
    smf_unreachable_hold_s: {{ $hold }}
    {{- end }}
    # cn5g-upf v5.1.0.x sizes m_arp_table from support_features (not datapath_configuration).
    max_arp_entries: 256
{{- if and $n9On (ne $schema "legacy") }}
    # m_upf_interfaces holds N3, N6, N4 and, with n9.enabled, N9. cn5g-upf reads
    # max_upf_interfaces from support_features only (default 3); it does not parse
    # datapath_configuration, so the value there is ignored. Without this the UPF
    # aborts at start: "The key cannot be updated in map: m_upf_interfaces (errno: 7)".
    max_upf_interfaces: 4
{{- end }}
{{- if eq $schema "legacy" }}
    # Legacy cn5g-upf v5.1.0.x reads BPF map sizes from support_features.
    max_upf_interfaces: 4
    max_upf_redirect_interfaces: 2
    max_pdu_session: 100
    max_pdrs_per_pdu_session: 8
    max_qos_flows_per_pdu_session: 8
    max_sdf_filters_per_pdu_session: 8
{{- end }}
  remote_n6_gw: {{ $n6gw | quote }}
  {{- if $smfs }}
  # The UPF opens a PFCP association to each of these SMFs and sends them heartbeats.
  smfs:
  {{- range $smfs }}
    - host: {{ . | quote }}
  {{- end }}
  {{- end }}
  {{- include "firecell-5gc.upfGtpuEiRestartHoldoff" $v.upf }}
  {{- with include "firecell-5gc.upfPfcpNodeIdFqdn" $v }}
  pfcp_node_id_fqdn: {{ . | quote }}
  {{- else }}
  {{- if and (hasKey $h "mode") $h.pfcpNodeIdFqdn }}
  {{- /* UPF HA: the PFCP Node ID (ha.pfcpNodeId, UF-37), also the SMF's host for this
         UPF. Template comment: the hostnet config is hashed into the HA pods (R7-1). */}}
  pfcp_node_id_fqdn: {{ $h.pfcpNodeIdFqdn | quote }}
  {{- end }}
  {{- end }}
  {{- if hasKey $h "mode" }}
  {{- include "firecell-5gc.upfHaUpfConfig" (dict "ctx" $root "h" $h "appName" $appName "part" "upf" "role" $role "inst" $inst) }}
  {{- end }}
  upf_info:
    sNssaiUpfInfoList:
    {{- range $v.coreConfig.nssai }}
    {{- if or (not $instSliceSd) (eq ($instSliceSd) (.sd | default "" | toString)) }}
      - sNssai: *embb_slice_sst{{ .sst }}_sd{{ .sd | default "none" }}
        dnnUpfInfoList:
        {{- if $inst.dnns }}
        {{- range $inst.dnns }}
          - dnn: {{ . | quote }}
        {{- end }}
        {{- else }}
        {{- range $v.coreConfig.dnns }}
          - dnn: {{ .dnn | quote }}
        {{- end }}
        {{- end }}
    {{- end }}
    {{- end }}
  upf_slice_list:
  {{- range $v.coreConfig.nssai }}
  {{- if or (not $instSliceSd) (eq ($instSliceSd) (.sd | default "" | toString)) }}
    - nssai:
        sst: {{ .sst }}
        {{- if .sd }}
        sd: {{ .sd | quote }}
        {{- end }}
      dnn_list:
      {{- if $inst.dnns }}
      {{- range $inst.dnns }}
        - dnn: {{ . | quote }}
          full_path: false
      {{- end }}
      {{- else }}
      {{- range $v.coreConfig.dnns }}
        - dnn: {{ .dnn | quote }}
          full_path: false
      {{- end }}
      {{- end }}
  {{- end }}
  {{- end }}
  datapath_configuration:
{{- if eq $schema "legacy" }}
    max_fars_per_pdu_session: 8
    max_qers_per_pdu_session: 8
    max_urrs_per_pdu_session: 4
    max_bars_per_pdu_session: 2
    max_sdf_filter_string_length: 512
    max_application_ids_per_session: 8
    max_traffic_endpoints_per_session: 2
    max_ethernet_packet_filters_per_session: 4
    max_redundant_transmission_params_per_session: 0
{{- else }}
    max_pdu_sessions: 100
    max_pdrs_per_pdu_session: 8
    max_fars_per_pdu_session: 8
    max_qers_per_pdu_session: 8
    max_urrs_per_pdu_session: 4
    max_bars_per_pdu_session: 2
    max_sdf_filters_per_pdu_session: 8
    max_sdf_filter_string_length: 512
    max_upf_interfaces: 4
    max_upf_redirect_interfaces: 2
    max_arp_entries: 256
    max_application_ids_per_session: 8
    max_traffic_endpoints_per_session: 2
    max_ethernet_packet_filters_per_session: 4
    max_redundant_transmission_params_per_session: 0
{{- end }}
{{- if hasKey $h "mode" }}
{{- include "firecell-5gc.upfHaUpfConfig" (dict "ctx" $root "h" $h "appName" $appName "part" "agent" "role" $role) }}
{{- end }}
{{- end }}

{{- /*
  The data of the hostnet ConfigMap of one UPF pod (key
  basic_nrf_config_ebpf_oai_upf_hostnet.yaml): the pin's config text when the pod is
  pinned (UPF HA two-release upgrade: ha.pin, ha.takeoverPin for the takeover pod), else
  the rendered config. dict keys: ctx, inst, idx, role (primary or takeover).
*/}}
{{- define "firecell-5gc.upfHostnetData" -}}
{{- $h := include "firecell-5gc.upfHa" (dict "ctx" .ctx "inst" .inst "idx" .idx) | fromJson -}}
{{- with get ($h.pins | default dict) .role -}}
{{ trim .config }}
{{- else -}}
{{ include "firecell-5gc.oaiUpfHostnetConfig" (list .ctx .inst .idx .role) }}
{{- end -}}
{{- end }}

{{/*
LIM-183: the routing table of the N4 source route (datapath-init and the post-delete
cleanup). The init container's busybox ip takes a table ID only up to 255 ("invalid
argument '3166' to 'table'", fc-ha 30 Dec), 253-255 are the kernel's default, main and
local tables, and the N6 tables of datapath-init take 1-249. So the default is
250 + the instance index (250, 251, 252); upf.instances[].datapathInit.n4SourceRouteTable
(1-252) sets it for any other layout. Two UPFs on one host need two tables: datapath-init
flushes its N4 table at start.
dict: inst, idx, n6Table (0 = no check against the N6 table)
*/}}
{{- define "firecell-5gc.upfN4Table" -}}
{{- $instDi := .inst.datapathInit | default dict -}}
{{- $t := 0 -}}
{{- if hasKey $instDi "n4SourceRouteTable" -}}
{{- $raw := toString (get $instDi "n4SourceRouteTable") -}}
{{- if not (regexMatch "^[0-9]+$" $raw) -}}
{{- fail (printf "upf.instances[%d].datapathInit.n4SourceRouteTable %q: a whole number 1-252 (busybox ip takes table IDs up to 255; 253-255 are default, main and local)" (int .idx) $raw) -}}
{{- end -}}
{{- $t = atoi $raw -}}
{{- if or (lt $t 1) (gt $t 252) -}}
{{- fail (printf "upf.instances[%d].datapathInit.n4SourceRouteTable %d: 1-252 (busybox ip takes table IDs up to 255; 253-255 are default, main and local)" (int .idx) $t) -}}
{{- end -}}
{{- else -}}
{{- if gt (int .idx) 2 -}}
{{- fail (printf "upf instance %d with the N4 source route: the default N4 tables are 250-252 (instances 0-2); set upf.instances[%d].datapathInit.n4SourceRouteTable (1-252, unused on its host)" (int .idx) (int .idx)) -}}
{{- end -}}
{{- $t = add 250 (int .idx) -}}
{{- end -}}
{{- if and (gt (int .n6Table) 0) (eq (int $t) (int .n6Table)) -}}
{{- fail (printf "upf instance %d: N4 source route table %d is its own N6 table; set upf.instances[%d].datapathInit.n4SourceRouteTable to another value" (int .idx) (int $t) (int .idx)) -}}
{{- end -}}
{{- $t -}}
{{- end -}}
