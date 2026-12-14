{{/*
n2front.probes (AD-547 strategy keys; LLD-N2-FRONT §10.2). The N2 front owner's rule: no probe
may depend on the lease-gated listener (SCTP 38412) or on the N2 address, and readiness never
feeds liveness. Both strategy keys default to "" = no probe at all (the render before these
keys). Signals (cn5g-n2-front, no lease involved):
- /run/n2f/holder.sock: bound by sctp-holder in Holder::start(), before any lease.
- /run/n2f/holder-stats.json: rewritten by the holder's main loop every N2F_HOLDER_STATS_MS
  (default 5000) and at once on a change of "logic_up" (an n2f connection that has said HELLO).
  It carries "written_boottime_ms" (CLOCK_BOOTTIME, the clock of /proc/uptime), so its age does
  not depend on the wall clock. Mode 0640, group n2front.runAsUser: n2f reads it too.
startup holderReady: sctp-holder = the socket exists; n2f = a fresh stats file with logic_up.
liveness holderStats: sctp-holder = a fresh stats file (the holder loop runs). A holder restart
drops every SCTP association of the endpoint (§10.5), so this is opt-in.
FIXME(N2F-LIVE-1214): no n2f liveness. The holder never drops a silent logic, so logic_up stays
true for a hung n2f; it needs the logic heartbeat of accelleran/cn5g-n2-front#8.
Input: dict root, c (container name). Output: the probe blocks of that container, or "".
*/}}
{{- define "firecell-5gc.n2frontProbes" -}}
{{- $p := (.root.Values.n2front).probes | default dict -}}
{{- $startup := toString ($p.startup | default "") -}}
{{- $live := toString ($p.liveness | default "") -}}
{{- if not (has $startup (list "" "none" "holderReady")) -}}
{{- fail (printf "n2front.probes.startup %q: \"\" or none (no startup probe) or holderReady (AD-547)" $startup) -}}
{{- end -}}
{{- if not (has $live (list "" "none" "holderStats")) -}}
{{- fail (printf "n2front.probes.liveness %q: \"\" or none (no liveness probe) or holderStats; n2f has no liveness signal yet (accelleran/cn5g-n2-front#8) (AD-547)" $live) -}}
{{- end -}}
{{- $nums := dict -}}
{{- range $k := list (list "periodSeconds" 5 1 300) (list "timeoutSeconds" 2 1 60) (list "startupFailureThreshold" 24 1 1000) (list "livenessFailureThreshold" 3 1 100) -}}
{{- $v := index $p (index $k 0) -}}
{{- if kindIs "invalid" $v -}}
{{- $_ := set $nums (index $k 0) (index $k 1) -}}
{{- else -}}
{{- $n := include "firecell-5gc.wholeNumber" $v -}}
{{- if or (not $n) (lt (int64 $n) (int64 (index $k 2))) (gt (int64 $n) (int64 (index $k 3))) -}}
{{- fail (printf "n2front.probes.%s %v: a whole number %v-%v (AD-547)" (index $k 0) $v (index $k 2) (index $k 3)) -}}
{{- end -}}
{{- $_ := set $nums (index $k 0) (int64 $n) -}}
{{- end -}}
{{- end -}}
{{- if ge (int64 $nums.timeoutSeconds) (int64 $nums.periodSeconds) -}}
{{- fail (printf "n2front.probes.timeoutSeconds %v must be below periodSeconds %v (AD-547)" $nums.timeoutSeconds $nums.periodSeconds) -}}
{{- end -}}
{{- /* The holder writes the file every N2F_HOLDER_STATS_MS: allow 6 periods, at least 30 s. */ -}}
{{- $statsMs := 5000 -}}
{{- with (.root.Values.n2front).holderStatsMs }}{{ $statsMs = int64 (include "firecell-5gc.wholeNumber" .) }}{{ end -}}
{{- $maxAge := max 30000 (mul 6 $statsMs) -}}
{{- if not (kindIs "invalid" $p.statsMaxAgeMs) -}}
{{- $n := include "firecell-5gc.wholeNumber" $p.statsMaxAgeMs -}}
{{- if or (not $n) (le (int64 $n) (mul 2 $statsMs)) (gt (int64 $n) 600000) -}}
{{- fail (printf "n2front.probes.statsMaxAgeMs %v: a whole number above 2 x the holder stats period (%v ms, n2front.holderStatsMs) and at most 600000 (AD-547)" $p.statsMaxAgeMs $statsMs) -}}
{{- end -}}
{{- $maxAge = int64 $n -}}
{{- end -}}
{{- $fresh := printf "f=/run/n2f/holder-stats.json; w=$(sed -n 's/.*\"written_boottime_ms\":\\([0-9]*\\).*/\\1/p' \"$f\"); [ -n \"$w\" ] || exit 1; u=$(cut -d' ' -f1 /proc/uptime); [ $(( ${u%%.*} * 1000 - w )) -le %d ]" (int64 $maxAge) -}}
{{- $timing := printf "periodSeconds: %d\ntimeoutSeconds: %d" (int64 $nums.periodSeconds) (int64 $nums.timeoutSeconds) -}}
{{- if eq $startup "holderReady" }}
startupProbe:
  exec:
    command:
      - /bin/sh
      - -c
      {{- if eq .c "sctp-holder" }}
      - test -S /run/n2f/holder.sock
      {{- else }}
      - {{ printf "%s && grep -q '\"logic_up\":true' \"$f\"" $fresh | quote }}
      {{- end }}
  {{- $timing | nindent 2 }}
  failureThreshold: {{ $nums.startupFailureThreshold }}
{{- end }}
{{- if and (eq $live "holderStats") (eq .c "sctp-holder") }}
livenessProbe:
  exec:
    command:
      - /bin/sh
      - -c
      - {{ $fresh | quote }}
  {{- $timing | nindent 2 }}
  failureThreshold: {{ $nums.livenessFailureThreshold }}
{{- end }}
{{- end -}}
