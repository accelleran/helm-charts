{{/*
SBI NF high availability (AD-547 node survival, AD-550 D-N4-1/D-N4-4): one strategy key
per NF, <nf>.ha.mode, read with these helpers by every NF template that supports it.

  <nf>:
    ha:
      mode: none          # none (also off or unset) | activeActive | warmStandby
      replicas: 2         # activeActive: 2-8 (the NRF: 1-8, else nrf.activeActive.replicas)
      spread: required    # activeActive with 2+ replicas: required | preferred

- none: the NF renders as before (one replica, the NF's own placement). Default.
- activeActive: two or more Ready replicas behind the NF's Service, each its own NF instance
  (stateless NFs: UDM, AUSF, EIR, NSSF), or one instance on a shared store (the NRF:
  nrf.activeActive). PodDisruptionBudget maxUnavailable 1.
- warmStandby: two replicas, the UDSF writer-lease holder serves (today: the NSSF, through
  nssf.warmStandby).
- spread (activeActive): required = a required pod anti-affinity on kubernetes.io/hostname,
  so two copies never share a node (on a two-server core: one copy per server; more
  replicas than nodes stay Pending; the rollout replaces one pod at a time, maxSurge 0);
  preferred = the same term as preferred (copies may share a node when no other fits).
  Default required; the NRF keeps its NRF-7 default, preferred.
- Legacy keys stay as aliases: nssf.warmStandby.enabled = nssf.ha.mode warmStandby,
  nrf.activeActive.enabled = nrf.ha.mode activeActive. The render fails when an alias and
  <nf>.ha.mode are both set and disagree.
- A new strategy is a new value in the capability list below, not a new template fork.
- The keys are not set in values.yaml (commented examples only), so the default render and
  release.json valuesDigest stay as before.
*/}}

{{/*
The modes each NF template supports, as JSON (nf -> list). An NF missing here has no
<nf>.ha.mode; an unsupported mode fails the render. AMF and SMF keep their own keys
(amf.warmStandby, amf.activeActive seats, smf.*).
*/}}
{{- define "firecell-5gc.nfHaCapabilities" -}}
{{- toJson (dict "udm" (list "none" "activeActive") "ausf" (list "none" "activeActive") "eir" (list "none" "activeActive") "nssf" (list "none" "warmStandby" "activeActive") "nrf" (list "none" "activeActive") "udr" (list "none" "warmStandby" "activeActive") "pcf" (list "none" "warmStandby" "activeActive") "nef" (list "none" "warmStandby" "activeActive")) -}}
{{- end -}}

{{/*
The legacy key of an NF's mode: JSON {key, mode} or {} when the NF has none.
*/}}
{{- define "firecell-5gc.nfHaAlias" -}}
{{- $aliases := dict "nssf" (dict "key" "warmStandby" "mode" "warmStandby") "nrf" (dict "key" "activeActive" "mode" "activeActive") -}}
{{- toJson (get $aliases .nf | default dict) -}}
{{- end -}}

{{/*
The HA mode of one NF: none, activeActive or warmStandby. dict keys: root, nf (the values
key, e.g. "udm"). Fails on a bad value, an unsupported mode or an alias that disagrees.
*/}}
{{- define "firecell-5gc.nfHaMode" -}}
{{- $nf := .nf -}}
{{- $caps := include "firecell-5gc.nfHaCapabilities" . | fromJson -}}
{{- if not (hasKey $caps $nf) -}}
{{- fail (printf "firecell-5gc.nfHaMode: %q has no ha.mode in this chart" $nf) -}}
{{- end -}}
{{- $v := index .root.Values $nf | default dict -}}
{{- $ha := index $v "ha" -}}
{{- if not (or (kindIs "invalid" $ha) (kindIs "map" $ha)) -}}
{{- fail (printf "%s.ha must be a map (mode, replicas, spread), got %v" $nf $ha) -}}
{{- end -}}
{{- $set := false -}}
{{- $mode := "none" -}}
{{- if and (kindIs "map" $ha) (hasKey $ha "mode") (not (kindIs "invalid" (get $ha "mode"))) -}}
{{- $m := get $ha "mode" -}}
{{- $set = true -}}
{{- if kindIs "bool" $m -}}
{{- /* An unquoted off or no is YAML false: the same as none. */ -}}
{{- if $m -}}{{- fail (printf "%s.ha.mode true (an unquoted on, yes or true is YAML true): use none, activeActive or warmStandby" $nf) -}}{{- end -}}
{{- else -}}
{{- $mode = toString $m | default "none" -}}
{{- end -}}
{{- if eq $mode "off" -}}{{- $mode = "none" -}}{{- end -}}
{{- if not (has $mode (list "none" "activeActive" "warmStandby")) -}}
{{- fail (printf "%s.ha.mode %q: use none (or off), activeActive or warmStandby" $nf $mode) -}}
{{- end -}}
{{- end -}}
{{- $alias := include "firecell-5gc.nfHaAlias" . | fromJson -}}
{{- if $alias -}}
{{- $old := get $v $alias.key | default dict -}}
{{- if and (kindIs "map" $old) (get $old "enabled") -}}
{{- if and $set (ne $mode $alias.mode) -}}
{{- fail (printf "%s.%s.enabled and %s.ha.mode %s disagree: %s.%s.enabled is the same as %s.ha.mode %s; set one of them" $nf $alias.key $nf $mode $nf $alias.key $nf $alias.mode) -}}
{{- end -}}
{{- $mode = $alias.mode -}}
{{- end -}}
{{- end -}}
{{- if not (has $mode (index $caps $nf)) -}}
{{- fail (printf "%s.ha.mode %s is not supported for the %s by this chart (supported: %s)" $nf $mode (upper $nf) (join ", " (index $caps $nf))) -}}
{{- end -}}
{{- $mode -}}
{{- end -}}

{{/*
The replica count of one NF from its HA mode (dict root, nf): none 1, warmStandby 2,
activeActive <nf>.ha.replicas (default 2, a whole number 2-8). The NRF: nrf.ha.replicas
when set, else nrf.activeActive.replicas, 1-8 (NRF-7).
*/}}
{{- define "firecell-5gc.nfHaReplicas" -}}
{{- $mode := include "firecell-5gc.nfHaMode" . -}}
{{- if eq $mode "none" -}}1
{{- else if eq $mode "warmStandby" -}}2
{{- else -}}
{{- $v := index .root.Values .nf | default dict -}}
{{- $ha := get $v "ha" | default dict -}}
{{- $raw := index $ha "replicas" -}}
{{- $key := printf "%s.ha.replicas" .nf -}}
{{- $min := 2 -}}
{{- if eq .nf "nrf" -}}
{{- $min = 1 -}}
{{- if kindIs "invalid" $raw -}}
{{- $raw = (get $v "activeActive" | default dict).replicas -}}
{{- $key = "nrf.activeActive.replicas" -}}
{{- end -}}
{{- else if kindIs "invalid" $raw -}}
{{- $raw = 2 -}}
{{- end -}}
{{- $n := include "firecell-5gc.wholeNumber" $raw -}}
{{- if or (not $n) (lt (int64 $n) (int64 $min)) (gt (int64 $n) 8) -}}
{{- fail (printf "%s %v: a whole number %d-8" $key $raw $min) -}}
{{- end -}}
{{- $n -}}
{{- end -}}
{{- end -}}

{{/*
The spread rule of an activeActive NF (dict root, nf): required or preferred
(<nf>.ha.spread; default required, the NRF preferred as NRF-7).
*/}}
{{- define "firecell-5gc.nfHaSpread" -}}
{{- $v := index .root.Values .nf | default dict -}}
{{- $ha := get $v "ha" | default dict -}}
{{- $s := get $ha "spread" | default (ternary "preferred" "required" (eq .nf "nrf")) | toString -}}
{{- if not (has $s (list "required" "preferred")) -}}
{{- fail (printf "%s.ha.spread %q: use required (never two copies on one node) or preferred (spread when possible)" .nf $s) -}}
{{- end -}}
{{- $s -}}
{{- end -}}

{{/*
"true" when the NF runs two or more copies that must not share a node: warmStandby, or
activeActive with 2+ replicas and spread required. dict root, nf.
*/}}
{{- define "firecell-5gc.nfHaRequiredSpread" -}}
{{- $mode := include "firecell-5gc.nfHaMode" . -}}
{{- if eq $mode "warmStandby" -}}true
{{- else if and (eq $mode "activeActive") (gt (int64 (include "firecell-5gc.nfHaReplicas" .)) 1) (eq (include "firecell-5gc.nfHaSpread" .) "required") -}}true
{{- end -}}
{{- end -}}

{{/*
The NF values to pass to firecell-5gc.placement as nf (dict root, nf, app), as YAML:
the NF's own values, plus a required pod anti-affinity term on kubernetes.io/hostname
(firecell-5gc.warmStandbyPlacementNf) for warmStandby and required activeActive, or a
preferred one (firecell-5gc.seatSpreadPlacementNf) for preferred activeActive with 2+
replicas. With ha.placement.mode spread the placement helper adds the core nodeAffinity
on top, so the copies land on two different core servers.
*/}}
{{- define "firecell-5gc.nfHaPlacementNf" -}}
{{- $v := index .root.Values .nf | default dict -}}
{{- $args := dict "root" .root "nf" $v "app" .app -}}
{{- if include "firecell-5gc.nfHaRequiredSpread" . -}}
{{- include "firecell-5gc.warmStandbyPlacementNf" $args -}}
{{- else if and (eq (include "firecell-5gc.nfHaMode" .) "activeActive") (gt (int64 (include "firecell-5gc.nfHaReplicas" .)) 1) -}}
{{- include "firecell-5gc.seatSpreadPlacementNf" $args -}}
{{- else -}}
{{- toYaml $v -}}
{{- end -}}
{{- end -}}

{{/*
The node-loss class (ha.nodeLoss, AD-547 N1) of an NF from its HA mode (dict root, nf):
warmStandby fenced (a writer lease), else stateless. <nf>.ha.nodeLossClass still wins
(firecell-5gc.haNodeLossClass).
*/}}
{{- define "firecell-5gc.nfHaNodeLossClass" -}}
{{- ternary "fenced" "stateless" (eq (include "firecell-5gc.nfHaMode" .) "warmStandby") -}}
{{- end -}}

{{/*
The Deployment rollingUpdate block of an activeActive NF with a required spread (dict root,
nf), or "": the new pod can only start on the node the old one leaves, so replace one pod at
a time and never surge (a surge pod has no node on a two-server core). The other replica
serves meanwhile.
*/}}
{{- define "firecell-5gc.nfHaRollingUpdate" -}}
{{- if and (eq (include "firecell-5gc.nfHaMode" .) "activeActive") (include "firecell-5gc.nfHaRequiredSpread" .) -}}
rollingUpdate:
  maxSurge: 0
  maxUnavailable: 1
{{- end -}}
{{- end -}}

{{/*
The checks of <nf>.ha for every NF of the capability list, plus the NFs that keep their own
keys (amf, smf), once per render (templates/ha/nf-ha-check.yaml). Renders nothing.
- the mode, replicas and spread of each enabled NF (firecell-5gc.nfHaMode and the helpers);
- activeActive with more than one replica and <nf>.fcaps.intentMode pvc (the NRF: in
  firecell-5gc.nrfAa): the claim
  oai-<nf>-cm-state is ReadWriteOnce and holds one pod's CM (as nrf.activeActive);
- AUSF activeActive with global.sbi.tls.enabled: with TLS the 5g-aka confirmation link
  carries the Service host, so a confirmation can reach the other replica, which has no
  context (404); without TLS it carries the creating pod's address;
- amf.ha.mode / smf.ha.mode: not read (seats and warm standby have their own keys).
*/}}
{{- define "firecell-5gc.nfHaCheck" -}}
{{- $root := . -}}
{{- range $nf, $modes := (include "firecell-5gc.nfHaCapabilities" $root | fromJson) -}}
{{- $v := index $root.Values $nf | default dict -}}
{{- if get $v "enabled" -}}
{{- $a := dict "root" $root "nf" $nf -}}
{{- $mode := include "firecell-5gc.nfHaMode" $a -}}
{{- $n := int64 (include "firecell-5gc.nfHaReplicas" $a) -}}
{{- if eq $mode "activeActive" -}}
{{- $_ := include "firecell-5gc.nfHaSpread" $a -}}
{{- $fc := get $v "fcaps" | default dict -}}
{{- if and (ne $nf "nrf") (gt $n 1) (get $fc "enabled") (eq (toString (get $fc "intentMode")) "pvc") -}}
{{- fail (printf "%s.ha.mode activeActive with %d replicas and %s.fcaps.intentMode pvc: the claim oai-%s-cm-state is ReadWriteOnce and holds one replica's CM; use intentMode configmap" $nf $n $nf $nf) -}}
{{- end -}}
{{- if and (eq $nf "ausf") ($root.Values.global.sbi.tls.enabled | default false) -}}
{{- fail "ausf.ha.mode activeActive with global.sbi.tls.enabled: with TLS the AUSF puts the Service host in the 5g-aka confirmation link, so the AMF's confirmation can reach the replica that has no authentication context (404, the UE retries after T3510); use ausf.ha.mode none with TLS" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $nf := list "amf" "smf" -}}
{{- $ha := get (index $root.Values $nf | default dict) "ha" | default dict -}}
{{- if and (kindIs "map" $ha) (hasKey $ha "mode") -}}
{{- fail (printf "%s.ha.mode is not read: the %s keeps %s.warmStandby and %s.activeActive (seats)" $nf (upper $nf) $nf $nf) -}}
{{- end -}}
{{- end -}}
{{- end -}}
