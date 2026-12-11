{{/*
IMS server-loss strategy (ims.ha.mode). One key, one value per strategy:
  none      the chart renders exactly as before; the CSCF / Cx host addresses are put on the
            node outside the chart.
  coldMove  every IMS pod with a host address carries the ims-addr sidecar (the address
            follows the pod), every IMS pod tolerates a lost node for a short time only, and
            DaemonSet ims-host-net owns the host pieces of the IMS path (macvlan child, the
            route to the UE IMS subnet, sysctls, the edge N6 router netns).
A new strategy is a new value here, not a fork of the deployment templates.
*/}}

{{/*
"true" when ims.ha.mode is coldMove (and the Kamailio IMS is on), else "". Checks the
ims.ha values and fails the render on a bad one, so every template gets the same checks.
Usage: {{- if include "firecell-5gc.imsColdMove" . }}
*/}}
{{- define "firecell-5gc.imsColdMove" -}}
{{- $ims := .Values.ims -}}
{{- $ha := $ims.ha | default dict -}}
{{- $mode := $ha.mode | default "none" | toString -}}
{{- if not (has $mode (list "none" "coldMove")) -}}
{{- fail (printf "ims.ha.mode must be none or coldMove, got %q" $mode) -}}
{{- end -}}
{{- if and $ims.enabled (eq ($ims.engine | default "kamailio") "kamailio") (eq $mode "coldMove") -}}
{{- $cm := $ha.coldMove | default dict -}}
{{- $ifRe := "^[A-Za-z0-9_.@-]{1,15}$" -}}
{{- $ipRe := "^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}$" -}}
{{- if not (regexMatch $ifRe ($cm.interface | default "" | toString)) -}}
{{- fail (printf "ims.ha.mode coldMove needs ims.ha.coldMove.interface, the parent NIC of the IMS host addresses (1-15 characters: letters, digits, . _ @ -), got %q" ($cm.interface | default "" | toString)) -}}
{{- end -}}
{{- if not (regexMatch $ifRe ($cm.macvlanName | default "ims0" | toString)) -}}
{{- fail (printf "ims.ha.coldMove.macvlanName %q is not a Linux interface name" ($cm.macvlanName | toString)) -}}
{{- end -}}
{{- if not (has ($cm.device | default "parent" | toString) (list "parent" "macvlan")) -}}
{{- fail (printf "ims.ha.coldMove.device must be parent or macvlan, got %q" ($cm.device | toString)) -}}
{{- end -}}
{{- $gw := $cm.upfN6Gateway | default $ims.upfN6Gateway | default "" | toString -}}
{{- if and $gw (not (regexMatch $ipRe $gw)) -}}
{{- fail (printf "ims.ha.coldMove.upfN6Gateway (or ims.upfN6Gateway) must be an IPv4 address, got %q" $gw) -}}
{{- end -}}
{{- range $node, $o := ($cm.nodes | default dict) -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$" $node) -}}
{{- fail (printf "ims.ha.coldMove.nodes key %q is not a Kubernetes node name" $node) -}}
{{- end -}}
{{- if not (kindIs "map" $o) -}}
{{- fail (printf "ims.ha.coldMove.nodes.%s must be a map (device, upfN6Gateway)" $node) -}}
{{- end -}}
{{- range $k, $_ := $o -}}
{{- if not (has $k (list "device" "upfN6Gateway")) -}}
{{- fail (printf "ims.ha.coldMove.nodes.%s.%s: only device and upfN6Gateway" $node $k) -}}
{{- end -}}
{{- end -}}
{{- with $o.device -}}
{{- if not (has (toString .) (list "parent" "macvlan")) -}}
{{- fail (printf "ims.ha.coldMove.nodes.%s.device must be parent or macvlan, got %q" $node (toString .)) -}}
{{- end -}}
{{- end -}}
{{- with $o.upfN6Gateway -}}
{{- if not (regexMatch $ipRe (toString .)) -}}
{{- fail (printf "ims.ha.coldMove.nodes.%s.upfN6Gateway must be an IPv4 address, got %q" $node (toString .)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $pl := include "firecell-5gc.wholeNumber" ($cm.prefixLength | default 32) -}}
{{- if or (not $pl) (lt (atoi $pl) 1) (gt (atoi $pl) 32) -}}
{{- fail "ims.ha.coldMove.prefixLength must be a whole number from 1 to 32" -}}
{{- end -}}
{{- range $k := list "probeCount" "garpCount" "duplicateLimit" -}}
{{- $v := include "firecell-5gc.wholeNumber" (index $cm $k) -}}
{{- if or (not $v) (lt (atoi $v) 1) -}}
{{- fail (printf "ims.ha.coldMove.%s must be a whole number, 1 or more" $k) -}}
{{- end -}}
{{- end -}}
{{- $ci := include "firecell-5gc.wholeNumber" $cm.checkIntervalS -}}
{{- if or (not $ci) (lt (atoi $ci) 1) (gt (atoi $ci) 60) -}}
{{- fail "ims.ha.coldMove.checkIntervalS must be a whole number from 1 to 60" -}}
{{- end -}}
{{- $ts := include "firecell-5gc.wholeNumber" $cm.tolerationSeconds -}}
{{- if or (not $ts) (lt (atoi $ts) 0) (gt (atoi $ts) 3600) -}}
{{- fail "ims.ha.coldMove.tolerationSeconds must be a whole number from 0 to 3600" -}}
{{- end -}}
{{- /* Every host-network component needs its address: in coldMove the chart puts it on the node. */ -}}
{{- range $c := (fromYamlArray (include "firecell-5gc.imsAddrComponents" $)) -}}
{{- if not $c.ip -}}
{{- fail (printf "ims.ha.mode coldMove: %s runs in the host network and needs its address (%s): ims-addr puts it on the node the pod runs on" $c.name $c.key) -}}
{{- end -}}
{{- if not (regexMatch $ipRe $c.ip) -}}
{{- fail (printf "ims.ha.mode coldMove: %s %q must be an IPv4 address (ims-addr probes and announces it with ARP)" $c.key $c.ip) -}}
{{- end -}}
{{- end -}}
{{- $hn := $cm.hostNet | default dict -}}
{{- $kvRe := "^[a-z0-9_.-]+(/[a-z0-9_.-]+)*=[A-Za-z0-9_.:-]+$" -}}
{{- range $kv := (concat ($hn.sysctls | default list) (dig "netns" "sysctls" list $hn)) -}}
{{- if not (regexMatch $kvRe (toString $kv)) -}}
{{- fail (printf "ims.ha.coldMove.hostNet sysctl %q must be key=value (e.g. net.ipv4.conf.all.accept_redirects=0)" (toString $kv)) -}}
{{- end -}}
{{- end -}}
{{- with (dig "netns" "name" "" $hn | toString) -}}
{{- if not (regexMatch "^[A-Za-z0-9][A-Za-z0-9_.-]{0,62}$" .) -}}
{{- fail (printf "ims.ha.coldMove.hostNet.netns.name %q is not a network namespace name" .) -}}
{{- end -}}
{{- end -}}
{{- range $r := (dig "netns" "routes" list $hn) -}}
{{- if not (regexMatch "^[A-Za-z0-9][A-Za-z0-9 ./:_-]*$" (toString $r)) -}}
{{- fail (printf "ims.ha.coldMove.hostNet.netns.routes entry %q: ip route replace arguments on one line (letters, digits, space . / : _ -)" (toString $r)) -}}
{{- end -}}
{{- end -}}
{{- if and (dig "netns" "routes" list $hn) (not (dig "netns" "name" "" $hn)) -}}
{{- fail "ims.ha.coldMove.hostNet.netns.routes needs hostNet.netns.name" -}}
{{- end -}}
{{- if and (dig "netns" "nftRules" "" $hn) (not (dig "netns" "name" "" $hn)) -}}
{{- fail "ims.ha.coldMove.hostNet.netns.nftRules needs hostNet.netns.name" -}}
{{- end -}}
{{- if and $ims.rxN5Iwf.enabled (eq (dig "state" "volume" "emptyDir" $ims.rxN5Iwf | toString) "pvc") -}}
{{- fail "ims.ha.mode coldMove with ims.rxN5Iwf.state.volume pvc: a node-local claim keeps the IWF on the lost server; use emptyDir or none (the Rx session map is lost with the server in coldMove anyway)" -}}
{{- end -}}
{{- if not $gw -}}
{{- fail "ims.ha.mode coldMove needs ims.ha.coldMove.upfN6Gateway or ims.upfN6Gateway: DaemonSet ims-host-net routes ims.ueImsSubnet through it" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
The IMS components with a host address, as a YAML list of {name, key, ip}: the P-CSCF (and
the alternative P-CSCF when on), I-CSCF, S-CSCF and Cx gateway, each only when it runs in the
host network. Used by the coldMove checks.
*/}}
{{- define "firecell-5gc.imsAddrComponents" -}}
{{- $ims := .Values.ims -}}
{{- $out := list -}}
{{- if include "firecell-5gc.flag" (list $ims.pcscf.hostNetwork true) | eq "true" -}}
{{- $out = append $out (dict "name" "ims-pcscf" "key" "ims.pcscf.ip or coreConfig.ims.pcscfIpv4" "ip" ($ims.pcscf.ip | default .Values.coreConfig.ims.pcscfIpv4 | default "" | toString)) -}}
{{- if dig "alternative" "enabled" false $ims.pcscf -}}
{{- $out = append $out (dict "name" "ims-pcscf-alt" "key" "ims.pcscf.alternative.ip" "ip" ($ims.pcscf.alternative.ip | default "" | toString)) -}}
{{- end -}}
{{- end -}}
{{- if include "firecell-5gc.flag" (list $ims.icscf.hostNetwork true) | eq "true" -}}
{{- $out = append $out (dict "name" "ims-icscf" "key" "ims.icscf.ip" "ip" ($ims.icscf.ip | default "" | toString)) -}}
{{- end -}}
{{- if include "firecell-5gc.flag" (list $ims.scscf.hostNetwork true) | eq "true" -}}
{{- $out = append $out (dict "name" "ims-scscf" "key" "ims.scscf.ip" "ip" ($ims.scscf.ip | default "" | toString)) -}}
{{- end -}}
{{- if and $ims.cxGateway.enabled (include "firecell-5gc.flag" (list $ims.cxGateway.hostNetwork true) | eq "true") -}}
{{- $out = append $out (dict "name" "ims-cx-gateway" "key" "ims.cxGateway.ip" "ip" ($ims.cxGateway.ip | default "" | toString)) -}}
{{- end -}}
{{- toYaml $out -}}
{{- end -}}

{{/*
coldMove: the NF values with the node-loss tolerations (node.kubernetes.io/unreachable and
not-ready, NoExecute, ims.ha.coldMove.tolerationSeconds) added to the pod's tolerations: the
component's own, else ims.tolerations, else global.tolerations (the order of
firecell-5gc.placement). A key the pod already tolerates is left as it is. With follow, one
more PREFERRED podAffinity term (weight 100, kubernetes.io/hostname, app ims-pcscf) on the
pod's affinity (its own, else ims.affinity, else global.affinity). No topologySpreadConstraints
set anywhere: an empty list, so ha.placement.mode spread adds none. Output: YAML of the NF
values, to pass to firecell-5gc.placement as nf. dict keys: root, nf, follow.
*/}}
{{- define "firecell-5gc.imsColdMovePlacementNf" -}}
{{- $nf := deepCopy (.nf | default dict) -}}
{{- $v := .root.Values -}}
{{- $tol := list -}}
{{- if and (hasKey $nf "tolerations") (not (kindIs "invalid" $nf.tolerations)) -}}
{{- $tol = $nf.tolerations | default list -}}
{{- else if and (hasKey $v.ims "tolerations") (not (kindIs "invalid" $v.ims.tolerations)) -}}
{{- $tol = $v.ims.tolerations | default list -}}
{{- else if and (hasKey ($v.global | default dict) "tolerations") (not (kindIs "invalid" $v.global.tolerations)) -}}
{{- $tol = $v.global.tolerations | default list -}}
{{- end -}}
{{- $have := list -}}
{{- range $t := $tol -}}{{- if kindIs "map" $t -}}{{- $have = append $have ($t.key | default "") -}}{{- end -}}{{- end -}}
{{- $secs := int64 (include "firecell-5gc.wholeNumber" $v.ims.ha.coldMove.tolerationSeconds) -}}
{{- $out := deepCopy $tol -}}
{{- range $k := list "node.kubernetes.io/unreachable" "node.kubernetes.io/not-ready" -}}
{{- if not (has $k $have) -}}
{{- $out = append $out (dict "key" $k "operator" "Exists" "effect" "NoExecute" "tolerationSeconds" $secs) -}}
{{- end -}}
{{- end -}}
{{- $_ := set $nf "tolerations" $out -}}
{{- /* ha.placement.mode spread adds a soft spread over the core-nf pods to a stateless workload
       that sets no topologySpreadConstraints (firecell-5gc.haPlacementApply). It works against
       the affinity below and could split the IMS over both servers, so a coldMove IMS pod that
       sets none (own, ims or global) gets an empty list: no spread. */ -}}
{{- $tsc := false -}}
{{- range $src := list $nf $v.ims ($v.global | default dict) -}}
{{- if and (hasKey $src "topologySpreadConstraints") (not (kindIs "invalid" (index $src "topologySpreadConstraints"))) -}}{{- $tsc = true -}}{{- end -}}
{{- end -}}
{{- if not $tsc -}}{{- $_ := set $nf "topologySpreadConstraints" list -}}{{- end -}}
{{- if .follow -}}
{{- /* Keep the IMS on one server: every other IMS pod prefers the node of the P-CSCF, so a fresh
       install does not spread the IMS over both servers (where losing either would stop voice). */ -}}
{{- $aff := dict -}}
{{- if and (hasKey $nf "affinity") $nf.affinity -}}
{{- $aff = deepCopy $nf.affinity -}}
{{- else if $v.ims.affinity -}}
{{- $aff = deepCopy $v.ims.affinity -}}
{{- else if ($v.global | default dict).affinity -}}
{{- $aff = deepCopy $v.global.affinity -}}
{{- end -}}
{{- $pa := get $aff "podAffinity" | default dict -}}
{{- $pref := get $pa "preferredDuringSchedulingIgnoredDuringExecution" | default list -}}
{{- $term := dict "weight" 100 "podAffinityTerm" (dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app" "ims-pcscf"))) -}}
{{- $_ := set $pa "preferredDuringSchedulingIgnoredDuringExecution" (append $pref $term) -}}
{{- $_ := set $aff "podAffinity" $pa -}}
{{- $_ := set $nf "affinity" $aff -}}
{{- end -}}
{{- toYaml $nf -}}
{{- end -}}

{{/*
coldMove: the placement block of one IMS pod (indent 6), the component's values with the
node-loss tolerations and, with follow, the preferred affinity to the P-CSCF's node. dict keys:
root, nf (the component's values), follow (every IMS pod but the P-CSCF).
*/}}
{{- define "firecell-5gc.imsColdMovePlacement" -}}
{{- $nf := include "firecell-5gc.imsColdMovePlacementNf" (dict "root" .root "nf" .nf "follow" (.follow | default false)) | fromYaml -}}
{{- include "firecell-5gc.placement" (dict "root" .root "nf" $nf "parent" .root.Values.ims "indent" 6) -}}
{{- end -}}

{{/*
coldMove: the per-node table of ims.ha.coldMove.nodes as one environment value, entries
"<node>=<device>,<upfN6Gateway>" separated by spaces (an empty field keeps the default).
*/}}
{{- define "firecell-5gc.imsHaNodeTable" -}}
{{- $out := list -}}
{{- range $node, $o := (.Values.ims.ha.coldMove.nodes | default dict) -}}
{{- $out = append $out (printf "%s=%s,%s" $node ($o.device | default "" | toString) ($o.upfN6Gateway | default "" | toString)) -}}
{{- end -}}
{{- join " " $out -}}
{{- end -}}

{{/*
coldMove sidecar ims-addr (a Kubernetes native sidecar: an init container with restartPolicy
Always, so the IMS container starts only once its startup probe sees the address held).
It puts the component's address on this node and keeps it while the pod runs:
  1. device: ims.ha.coldMove.interface, or the macvlan child macvlanName on a node whose device
     is macvlan (nodes.<name>.device; DaemonSet ims-host-net creates it, ims-addr waits for it);
  2. acquire: ARP probes (DAD, probeCount); any reply means another host still holds the
     address (for example a pod on a node that lost the cluster but not the LAN), so it waits
     and probes again. No reply: ip addr add, then garpCount gratuitous ARPs;
  3. hold, every checkIntervalS: re-add the address if it is gone; one ARP probe, and a reply
     from a MAC that is not on this host counts as another holder. duplicateLimit such checks in
     a row: drop the address and exit 1 (the container restarts and goes back to 2);
  4. SIGTERM (pod stop): remove the address, exit 0.
A lost node holds nothing; its pods' addresses come back on the node the replacement pods run on.
NET_ADMIN (address add and delete) and NET_RAW (arping) only.
FIXME(limitation): the busybox applets used here (ip addr add/del, arping -D/-U with its exit
code: 0 = no reply in DAD mode) must be checked in global.busyboxImage on a build host, as for the
N2 address guard.
FIXME(limitation): IPv4 only (ARP).
dict keys: root, ip.
*/}}
{{- define "firecell-5gc.imsAddrSidecar" -}}
{{- $v := .root.Values -}}
{{- $cm := $v.ims.ha.coldMove -}}
- name: ims-addr
  image: {{ $cm.image | default $v.global.busyboxImage | default (printf "%s/busybox:stable" $v.global.imageRegistry) }}
  imagePullPolicy: {{ $v.global.imagePullPolicy }}
  restartPolicy: Always
  env:
    - name: NODE_NAME
      valueFrom:
        fieldRef:
          fieldPath: spec.nodeName
    - name: IMS_ADDR
      value: {{ .ip | quote }}
    - name: IMS_ADDR_PREFIX
      value: {{ include "firecell-5gc.wholeNumber" ($cm.prefixLength | default 32) | quote }}
    - name: IMS_HA_PARENT
      value: {{ $cm.interface | quote }}
    - name: IMS_HA_DEVICE
      value: {{ $cm.device | default "parent" | quote }}
    - name: IMS_HA_MACVLAN
      value: {{ $cm.macvlanName | default "ims0" | quote }}
    - name: IMS_HA_NODES
      value: {{ include "firecell-5gc.imsHaNodeTable" .root | quote }}
    - name: IMS_HA_PROBES
      value: {{ include "firecell-5gc.wholeNumber" $cm.probeCount | quote }}
    - name: IMS_HA_GARPS
      value: {{ include "firecell-5gc.wholeNumber" $cm.garpCount | quote }}
    - name: IMS_HA_CHECK_S
      value: {{ include "firecell-5gc.wholeNumber" $cm.checkIntervalS | quote }}
    - name: IMS_HA_DUP_LIMIT
      value: {{ include "firecell-5gc.wholeNumber" $cm.duplicateLimit | quote }}
  securityContext:
    capabilities:
      drop: [ALL]
      add: [NET_ADMIN, NET_RAW]
  command:
    - /bin/sh
    - -c
    - |
      # ims-addr: the IMS host address follows this pod (ims.ha.mode coldMove).
      # No set -e: a failed probe or ip must not end the loop.
      set -u
      log() { echo "ims-addr ${IMS_ADDR}: $*"; }
      MARK=/tmp/ims-addr-held
      rm -f "${MARK}"
      DEV_MODE="${IMS_HA_DEVICE}"
      for _e in ${IMS_HA_NODES}; do
        [ "${_e%%=*}" = "${NODE_NAME}" ] || continue
        _v="${_e#*=}"; _d="${_v%%,*}"
        [ -n "${_d}" ] && DEV_MODE="${_d}"
      done
      DEV="${IMS_HA_PARENT}"
      [ "${DEV_MODE}" = macvlan ] && DEV="${IMS_HA_MACVLAN}"
      has_addr() { ip -4 addr show dev "${DEV}" 2>/dev/null | grep -qF "inet ${IMS_ADDR}/"; }
      # other_holder: one ARP probe for the address. 0: a MAC that is not on this host answers
      # (on a macvlan child the host's own sibling interfaces answer too, as the address is
      # local); 1: no other holder; 2: no answer to go by (arping failed, or a reply without
      # a MAC we can read), which never counts as another holder. busybox arping -D exits 0
      # when nothing answers, 1 on a reply, 2 on an error.
      LOCAL_MACS=""
      other_holder() {
        _out=$(arping -D -c 1 -w 1 -I "${DEV}" "${IMS_ADDR}" 2>&1)
        _rc=$?
        [ "${_rc}" -eq 0 ] && return 1
        if [ "${_rc}" -ne 1 ]; then
          log "ARP probe failed (arping exit ${_rc}): $(echo "${_out}" | tail -n 1)"
          return 2
        fi
        _mac=$(echo "${_out}" | sed -n 's/.*\[\([0-9A-Fa-f:]*\)\].*/\1/p' | head -n 1 | tr 'A-F' 'a-f')
        if [ -z "${_mac}" ]; then
          log "ARP probe: a reply without a readable MAC, not counted: $(echo "${_out}" | tail -n 1)"
          return 2
        fi
        case " ${LOCAL_MACS} " in *" ${_mac} "*) return 1 ;; esac
        log "ARP reply from ${_mac}: held by another host"
        return 0
      }
      _term=0
      cleanup() {
        if has_addr; then
          ip addr del "${IMS_ADDR}/${IMS_ADDR_PREFIX}" dev "${DEV}" && log "removed from ${DEV} (pod stop)"
        fi
        rm -f "${MARK}"
        exit 0
      }
      trap '_term=1' TERM INT
      _n=0
      until ip link show dev "${DEV}" >/dev/null 2>&1; do
        [ "${_term}" = 1 ] && cleanup
        [ $(( _n % 30 )) -eq 0 ] && log "waiting for ${DEV} on ${NODE_NAME} (device ${DEV_MODE}; ims-host-net creates a macvlan child)"
        _n=$(( _n + 1 )); sleep 1
      done
      LOCAL_MACS=$(ip -o link show 2>/dev/null | sed -n 's/.*link\/ether \([0-9a-f:]*\).*/\1/p' | tr '\n' ' ')
      acquire() {
        while ! has_addr; do
          [ "${_term}" = 1 ] && cleanup
          arping -D -q -c "${IMS_HA_PROBES}" -w "${IMS_HA_PROBES}" -I "${DEV}" "${IMS_ADDR}"
          _rc=$?
          if [ "${_rc}" -eq 0 ]; then
            if ip addr add "${IMS_ADDR}/${IMS_ADDR_PREFIX}" dev "${DEV}"; then
              log "added on ${DEV} of ${NODE_NAME}"
              # -s: the sender is the IMS address, whatever arping takes by default
              arping -U -q -c "${IMS_HA_GARPS}" -s "${IMS_ADDR}" -I "${DEV}" "${IMS_ADDR}"
            else
              log "ip addr add on ${DEV} failed; again in 1 s"; sleep 1
            fi
          elif [ "${_rc}" -eq 1 ]; then
            log "another host answers ARP for it; probing again in 1 s"; sleep 1
          else
            log "ARP probe failed (arping exit ${_rc}); again in 1 s"; sleep 1
          fi
        done
        touch "${MARK}"
      }
      acquire
      _dup=0
      while :; do
        [ "${_term}" = 1 ] && cleanup
        if ! has_addr; then
          rm -f "${MARK}"; log "not on ${DEV} any more: acquiring again"; acquire
        fi
        other_holder
        case $? in
          0)
            _dup=$(( _dup + 1 ))
            if [ "${_dup}" -ge "${IMS_HA_DUP_LIMIT}" ]; then
              log "${_dup} checks saw another holder: dropping the address, exit 1"
              ip addr del "${IMS_ADDR}/${IMS_ADDR_PREFIX}" dev "${DEV}"
              rm -f "${MARK}"; exit 1
            fi
            ;;
          1) _dup=0 ;;
          *) : ;;  # no answer to go by: the count stays as it is
        esac
        sleep "${IMS_HA_CHECK_S}" &
        wait $!
      done
  startupProbe:
    exec:
      command: ["/bin/sh", "-c", "test -f /tmp/ims-addr-held"]
    periodSeconds: 1
    failureThreshold: 600
  readinessProbe:
    exec:
      command: ["/bin/sh", "-c", "test -f /tmp/ims-addr-held"]
    periodSeconds: 5
  resources:
    {{- toYaml ($cm.resources | default dict) | nindent 4 }}
{{- end -}}
