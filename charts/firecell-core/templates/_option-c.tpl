{{- /*
LIM-265 option C (LLD-LIM-265-SERVE-BOUND-EARLY-ADOPTION, D-88): the seat serve
bound P and the UDSF early adoption. Every key is absent by default and then
nothing is rendered (AD-547: the default render stays byte-identical).

Order (LLD §4): the UDSF image first (udsf.earlyAdoption.enabled false), then the
consumers, then P on the AMF and SMF seats (amf/smf.activeActive.seatServeMs), and
udsf.earlyAdoption.enabled last. Rollback in reverse: enabled false first.
*/ -}}

{{- /*
The seat serve bound P of one NF (dict "root" $ "nf" "amf" or "smf"): the
validated whole number of milliseconds, or "" when not set or 0 (off, today).

Bounds (LLD §1.1, §2.7, COND-33):
- 2 x I + tick + rpc + margin <= P, with I 500, tick 250, rpc 500 and margin
  850 for P > 0: 2600 (D-88 addendum 2: one lost renew, then a late one
  answered at the RPC timeout, pauses no seat);
- P <= TTL x 1000 - margin (the seat lease TTL, default 15 s), and the UDSF
  refuses serveMs >= TTL x 1000 at acquire;
- P <= udsf.earlyAdoption.serveMsMax (default 6000, the UDSF default): the UDSF
  answers 400 to an acquire above it;
- P < 5850 needs the Sentinel down-after-milliseconds <= 1000. 5850 is the no-gap
  value at down-after 2000 (the measured F_r,max 4.47 s + I 0.5 + margin 0.85);
  below it every seat's gates close for about 5850 - P ms on any Redis failover;
- SMF: not with an N4 seat address (LIM-256: the pause is off there, so the seat
  would give up at P and a Redis failover would end SMF seats);
- step 0 (LLD §3.1): udsf.earlyAdoption.nfParserAcknowledged true, i.e. every AMF
  and SMF image reads the seat lease owner header tail-tolerantly, since a lease
  that stores serveMs makes the UDSF append servingInMs and revoked to it;
- R6: with a node-local UDSF, the Cluster fallback Service (udsf.clusterFallback),
  so a seat whose own node's UDSF is down keeps its renew streak;
- this chart's Redis with appendfsync always (LLD §2.6 ii: a restart from the AOF
  must not lose a granted renew).
*/ -}}
{{- define "firecell-5gc.seatServeMs" -}}
{{- $root := .root -}}
{{- $nf := .nf -}}
{{- $aa := index $root.Values $nf "activeActive" | default dict -}}
{{- $raw := $aa.seatServeMs -}}
{{- if and (not (kindIs "invalid" $raw)) (ne (toString $raw) "0") -}}
{{- $p := include "firecell-5gc.wholeNumber" $raw -}}
{{- if not $p -}}
{{- fail (printf "%s.activeActive.seatServeMs %v: a whole number of milliseconds (LIM-265 option C serve bound P; 0 or unset = off)" $nf $raw) -}}
{{- end -}}
{{- $ttlRaw := $aa.leaseTtlSeconds -}}
{{- $ttl := 15 -}}
{{- if not (kindIs "invalid" $ttlRaw) -}}{{- $ttl = int64 (include "firecell-5gc.wholeNumber" $ttlRaw | default "15") -}}{{- end -}}
{{- $max := sub (mul $ttl 1000) 850 -}}
{{- if or (lt (int64 $p) 2600) (gt (int64 $p) $max) -}}
{{- fail (printf "%s.activeActive.seatServeMs %s: 2600 to the seat lease TTL x 1000 - 850 (%d ms at leaseTtlSeconds %d): 2 renew gaps + a late tick + the RPC timeout + the margin at least (D-88 addendum 2), and the margin below the TTL (LLD-LIM-265 §1.1)" $nf $p $max $ttl) -}}
{{- end -}}
{{- $ea := $root.Values.udsf.earlyAdoption | default dict -}}
{{- $smax := 6000 -}}
{{- if not (kindIs "invalid" $ea.serveMsMax) -}}{{- $smax = int64 (include "firecell-5gc.wholeNumber" $ea.serveMsMax | default "6000") -}}{{- end -}}
{{- if gt (int64 $p) $smax -}}
{{- fail (printf "%s.activeActive.seatServeMs %s: above udsf.earlyAdoption.serveMsMax %d (UDSF_SERVE_MS_MAX): the UDSF answers 400 to the seat's acquire" $nf $p $smax) -}}
{{- end -}}
{{- $s := include "firecell-5gc.udsfRedisSentinelSettings" $root | fromYaml -}}
{{- if and (lt (int64 $p) 5850) (gt (int64 $s.downAfterMs) 1000) -}}
{{- fail (printf "%s.activeActive.seatServeMs %s: below 5850 needs the Sentinel down-after-milliseconds at 1000 or less (today %v): at down-after 2000 every seat's gates would close for about %d ms on any Redis failover (COND-33, D-88)" $nf $p $s.downAfterMs (sub 5850 (int64 $p))) -}}
{{- end -}}
{{- if ne (toString $ea.nfParserAcknowledged) "true" -}}
{{- fail (printf "%s.activeActive.seatServeMs %s needs udsf.earlyAdoption.nfParserAcknowledged true: every AMF and SMF image must read the seat lease owner header tail-tolerantly (LLD-LIM-265 step 0) before any lease stores serveMs" $nf $p) -}}
{{- end -}}
{{- if and $root.Values.udsf.enabled (eq (include "firecell-5gc.sbiNodeLocal" (dict "root" $root "nf" "udsf")) "Local") (not (include "firecell-5gc.udsfFallbackService" $root)) -}}
{{- fail (printf "%s.activeActive.seatServeMs %s with a node-local UDSF needs its Cluster fallback (udsf.clusterFallback true, clients on this chart's UDSF): a seat whose own node's UDSF is down would lose its renew streak and its seat after P (LLD-LIM-265 §2.4 b, R6)" $nf $p) -}}
{{- end -}}
{{- if and $root.Values.udsf.enabled (ne (toString ($root.Values.udsf.redis.appendfsync | default "always")) "always") -}}
{{- fail (printf "%s.activeActive.seatServeMs %s needs udsf.redis.appendfsync always: a Redis restart from its AOF must not lose a granted renew (LLD-LIM-265 §2.6 ii)" $nf $p) -}}
{{- end -}}
{{- if eq $nf "amf" -}}
{{- /* LIM-286 (cn5g-amf#468 seat_serve_ms_used): the AMF takes P only with its SBI
serve gate on and OAuth2 off, else it warns and runs without P. The LIM-254 pause the
AMF also needs is always on from this chart (an AMF with seats never uses the holder
label, and the chart sets no AMF_AA_ADOPT_TRIGGER, so no survival arbiter). */ -}}
{{- $sg := $aa.sbiServeGate -}}
{{- if kindIs "bool" $sg -}}{{- $sg = ternary "on" "off" $sg -}}{{- end -}}
{{- if ne (toString $sg) "on" -}}
{{- fail (printf "amf.activeActive.seatServeMs %s needs amf.activeActive.sbiServeGate on: without the SBI serve gate the AMF's UE requests would not stop at the serve deadline, so the AMF drops P (LIM-286). With P the AMF sends UE requests once, with no in-request failover to another endpoint" $p) -}}
{{- end -}}
{{- end -}}
{{- /* FIXME(LIM-286): lift once the AMF and SMF attach the OAuth2 token before their gate check (cn5g-common-src#249). Both NFs drop P with OAuth2 on (cn5g-amf#468 seat_serve_ms_used, the SMF seat_serve_ms_allowed). */ -}}
{{- if (($root.Values.global).sbi).oauth2 | default dict | dig "enabled" false -}}
{{- fail (printf "%s.activeActive.seatServeMs %s with global.sbi.oauth2 on: not supported yet (LIM-286: the token fetch would sit between the serve gate check and the write), so the %s drops P" $nf $p (upper $nf)) -}}
{{- end -}}
{{- if and (eq $nf "smf") (include "firecell-5gc.smfN4Seat" $root) -}}
{{- fail (printf "smf.activeActive.seatServeMs %s with smf.activeActive.n4Seat: not supported (LIM-256: the LIM-254 pause is off with an N4 seat address, so the seat would give up at P and a Redis failover would end SMF seats)" $p) -}}
{{- end -}}
{{- $p -}}
{{- end -}}
{{- end -}}

{{- /*
The UDSF early adoption env (udsf.earlyAdoption), one item per key that is set.
enabled true is step 4 of the LLD and needs: the Sentinel sidecar with the master
guard on, every grant acknowledged by a replica (WAIT and NF-wide durability, from
udsf.redis.durability b on layout statefulset or udsf.redis.sentinel on a
standalone sidecar), and every enabled active-active seat NF of this chart with a
serve bound P > 0.
*/ -}}
{{- define "firecell-5gc.udsfEarlyAdoptionEnv" -}}
{{- $root := .root -}}
{{- $ea := $root.Values.udsf.earlyAdoption | default dict -}}
{{- $on := false -}}
{{- if not (kindIs "invalid" $ea.enabled) -}}
{{- if not (kindIs "bool" $ea.enabled) -}}
{{- fail (printf "udsf.earlyAdoption.enabled %v: true or false (UDSF_EARLY_ADOPTION)" $ea.enabled) -}}
{{- end -}}
{{- $on = $ea.enabled -}}
{{- end -}}
{{- $clock := "" -}}
{{- if not (kindIs "invalid" $ea.clockMs) -}}
{{- $clock = include "firecell-5gc.wholeNumber" $ea.clockMs -}}
{{- if or (not $clock) (lt (int64 $clock) 650) (gt (int64 $clock) 5000) -}}
{{- fail (printf "udsf.earlyAdoption.clockMs %v: a whole number of milliseconds 650-5000 (UDSF_EARLY_CLOCK_MS, the clock allowance C: C + the 850 ms margin must cover the 1500 ms Redis clock step cap)" $ea.clockMs) -}}
{{- end -}}
{{- end -}}
{{- $streak := "" -}}
{{- if not (kindIs "invalid" $ea.streakMs) -}}
{{- $streak = include "firecell-5gc.wholeNumber" $ea.streakMs -}}
{{- if or (not $streak) (lt (int64 $streak) 1850) (gt (int64 $streak) 60000) -}}
{{- fail (printf "udsf.earlyAdoption.streakMs %v: a whole number of milliseconds 1850-60000 (UDSF_EARLY_STREAK_MS, the streak window W: at least a holder's streak gap 1350 + 500)" $ea.streakMs) -}}
{{- end -}}
{{- end -}}
{{- $smax := "" -}}
{{- if not (kindIs "invalid" $ea.serveMsMax) -}}
{{- $smax = include "firecell-5gc.wholeNumber" $ea.serveMsMax -}}
{{- if or (not $smax) (lt (int64 $smax) 1850) (gt (int64 $smax) 14150) -}}
{{- fail (printf "udsf.earlyAdoption.serveMsMax %v: a whole number of milliseconds 1850-14150 (UDSF_SERVE_MS_MAX: the largest serve bound an acquire may store)" $ea.serveMsMax) -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "invalid" $ea.nfParserAcknowledged) -}}
{{- if not (kindIs "bool" $ea.nfParserAcknowledged) -}}
{{- fail (printf "udsf.earlyAdoption.nfParserAcknowledged %v: true or false" $ea.nfParserAcknowledged) -}}
{{- end -}}
{{- end -}}
{{- if $on -}}
{{- if ne (toString $ea.nfParserAcknowledged) "true" -}}
{{- fail "udsf.earlyAdoption.enabled needs udsf.earlyAdoption.nfParserAcknowledged true: every AMF and SMF image must read the seat lease owner header tail-tolerantly (LLD-LIM-265 step 0)" -}}
{{- end -}}
{{- $redis := include "firecell-5gc.udsfRedisAddr" $root | fromYaml -}}
{{- if ne $redis.mode "sentinel-sidecar" -}}
{{- fail "udsf.earlyAdoption.enabled needs udsf.redis.mode sentinel-sidecar: the early adoption relies on the master guard after a Redis master change (LLD-LIM-265 §2.6)" -}}
{{- end -}}
{{- if not (gt (int64 ($root.Values.udsf.redis.sentinel.masterChangeGuardMs | default 0)) 0) -}}
{{- fail "udsf.earlyAdoption.enabled needs udsf.redis.sentinel.masterChangeGuardMs above 0: a promoted copy may lack granted renews, so every adoption after a master change waits the guard window (LLD-LIM-265 §2.6)" -}}
{{- end -}}
{{- /* The resolved client settings: layout statefulset takes them from
       udsf.redis.durability, a standalone sentinel-sidecar from
       udsf.redis.sentinel.waitMs and nfWideDurable. */ -}}
{{- if or (le (int64 ($redis.waitMs | default 0)) 0) (ne (toString $redis.nfWideDurable) "true") -}}
{{- fail (printf "udsf.earlyAdoption.enabled needs every lease grant acknowledged by a replica: UDSF_WAIT_MS above 0 and UDSF_NFWIDE_DURABLE true (layout statefulset: udsf.redis.durability b; a standalone sentinel-sidecar: udsf.redis.sentinel.waitMs and nfWideDurable), else an old master cut off from its replicas could still grant (LLD-LIM-265 §2.6; now waitMs %v, nfWideDurable %v)" $redis.waitMs $redis.nfWideDurable) -}}
{{- end -}}
{{- if and $root.Values.amf.enabled (include "firecell-5gc.amfAaWorkload" $root) (not (include "firecell-5gc.seatServeMs" (dict "root" $root "nf" "amf"))) -}}
{{- fail "udsf.earlyAdoption.enabled needs amf.activeActive.seatServeMs on the AMF seats (step 3 before step 4, LLD-LIM-265 §4)" -}}
{{- end -}}
{{- if and (include "firecell-5gc.smfAaWorkload" $root) (not (include "firecell-5gc.seatServeMs" (dict "root" $root "nf" "smf"))) -}}
{{- fail "udsf.earlyAdoption.enabled needs smf.activeActive.seatServeMs on the SMF seats (step 3 before step 4, LLD-LIM-265 §4)" -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "invalid" $ea.enabled) }}
- name: UDSF_EARLY_ADOPTION
  value: {{ ternary "true" "false" $on | quote }}
{{- end }}
{{- with $clock }}
- name: UDSF_EARLY_CLOCK_MS
  value: {{ . | quote }}
{{- end }}
{{- with $streak }}
- name: UDSF_EARLY_STREAK_MS
  value: {{ . | quote }}
{{- end }}
{{- with $smax }}
- name: UDSF_SERVE_MS_MAX
  value: {{ . | quote }}
{{- end }}
{{- end -}}
