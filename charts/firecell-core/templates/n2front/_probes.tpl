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
startup holderReady: /run/n2f is an emptyDir that outlives a container restart, so a socket or
stats file of the previous container must not count (a startup probe that passed is not run
again). "This container" = written after its PID 1 started: field 22 of /proc/1/stat (clock
ticks since boot, CLOCK_BOOTTIME, getconf CLK_TCK) as ms; PID 1 is the binary itself (exec, no
shared process namespace in this pod).
  sctp-holder: holder-stats.json says holder_start_boottime_ms >= that start (this holder process
  wrote it: it removes the old file at start) and holder.stats_writes >= 1. Holder::start()
  writes the file once with stats_writes 0 before it binds holder.sock; every later write comes
  from the main loop, after the bind and listen (a failed start() exits, code 4). So the socket
  is this holder's, not a leftover of a crashed one; /run/n2f/holder.sock must exist too. That
  first loop write comes at once when n2f connects (a logic_up edge), else after holderStatsMs;
  the render refuses a startup window shorter than holderStatsMs plus two probe periods.
  n2f: holder-stats.json was written at or after that start (the previous n2f had exited, so the
  holder had seen its hang-up), is fresh, and says "logic_up":true.
liveness holderStats: sctp-holder = a fresh stats file (the holder loop runs). A holder restart
drops every SCTP association of the endpoint (§10.5), so this is opt-in.
logicLiveness heartbeat: n2f = a fresh /run/n2f/logic-heartbeat.json, which n2f writes from its
main loop with N2F_LOGIC_HEARTBEAT_MS (accelleran/cn5g-n2-front#50, #8; rendered by
n2frontProbeEnv). logic_up cannot serve: the holder never drops a silent logic, so it stays true
for a hung n2f. An n2-front image without that env writes no file, so its n2f is restarted in a
loop: set it only with an image that has it.
Input: dict root, c (container name). Output: the probe blocks of that container, or "".
*/}}
{{- define "firecell-5gc.n2frontProbes" -}}
{{- $p := (.root.Values.n2front).probes | default dict -}}
{{- $lg := include "firecell-5gc.n2frontLogicHeartbeat" .root | fromJson -}}
{{- $startup := toString ($p.startup | default "") -}}
{{- $live := toString ($p.liveness | default "") -}}
{{- if not (has $startup (list "" "none" "holderReady")) -}}
{{- fail (printf "n2front.probes.startup %q: \"\" or none (no startup probe) or holderReady (AD-547)" $startup) -}}
{{- end -}}
{{- if not (has $live (list "" "none" "holderStats")) -}}
{{- fail (printf "n2front.probes.liveness %q: \"\" or none (no liveness probe) or holderStats (sctp-holder); the n2f liveness is n2front.probes.logicLiveness (AD-547)" $live) -}}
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
{{- $fresh := include "firecell-5gc.n2frontFreshFile" (dict "file" "/run/n2f/holder-stats.json" "maxAgeMs" $maxAge) -}}
{{- /* p = this container's PID 1 start, ms on CLOCK_BOOTTIME (see the header). */ -}}
{{- $pid1 := "p=$(( $(cut -d' ' -f22 /proc/1/stat) * 1000 / $(getconf CLK_TCK) ))" -}}
{{- /* holderReady on sctp-holder passes only after the first main-loop write of the stats file:
       at once on a logic_up edge (n2f connects), else one holderStatsMs period after start.
       The startup window (periodSeconds x startupFailureThreshold) must cover that period
       plus two probes, or a healthy holder could be restarted before it. */ -}}
{{- if eq $startup "holderReady" -}}
{{- $window := mul (int64 $nums.periodSeconds) (int64 $nums.startupFailureThreshold) 1000 -}}
{{- $need := add $statsMs (mul 2 (int64 $nums.periodSeconds) 1000) -}}
{{- if lt (int64 $window) (int64 $need) -}}
{{- fail (printf "n2front.probes.startup holderReady: the startup window periodSeconds x startupFailureThreshold (%d ms) must be at least the holder stats period (%d ms, n2front.holderStatsMs) plus two periods (%d ms): the holder passes only after its first main-loop stats write (AD-547)" (int64 $window) (int64 $statsMs) (int64 $need)) -}}
{{- end -}}
{{- end -}}
{{- $timing := printf "periodSeconds: %d\ntimeoutSeconds: %d" (int64 $nums.periodSeconds) (int64 $nums.timeoutSeconds) -}}
{{- if eq $startup "holderReady" }}
startupProbe:
  exec:
    command:
      - /bin/sh
      - -c
      {{- if eq .c "sctp-holder" }}
      - {{ printf "%s; h=$(sed -n 's/.*\"holder_start_boottime_ms\":\\([0-9]*\\).*/\\1/p' /run/n2f/holder-stats.json); n=$(sed -n 's/.*\"stats_writes\":\\([0-9]*\\).*/\\1/p' /run/n2f/holder-stats.json); [ -n \"$h\" ] && [ \"$h\" -ge \"$p\" ] && [ \"${n:-0}\" -ge 1 ] && test -S /run/n2f/holder.sock" $pid1 | quote }}
      {{- else }}
      - {{ printf "%s; %s && [ \"$w\" -ge \"$p\" ] && grep -q '\"logic_up\":true' \"$f\"" $pid1 $fresh | quote }}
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
{{- if and $lg.on (eq .c "n2f") }}
livenessProbe:
  exec:
    command:
      - /bin/sh
      - -c
      - {{ include "firecell-5gc.n2frontFreshFile" (dict "file" "/run/n2f/logic-heartbeat.json" "maxAgeMs" $lg.maxAgeMs) | quote }}
  {{- $timing | nindent 2 }}
  failureThreshold: {{ $nums.livenessFailureThreshold }}
{{- end }}
{{- end -}}

{{/* A shell test that file holds "written_boottime_ms" (CLOCK_BOOTTIME ms) no older than
maxAgeMs against /proc/uptime (the same clock). Input: dict file, maxAgeMs. */}}
{{- define "firecell-5gc.n2frontFreshFile" -}}
{{- printf "f=%s; w=$(sed -n 's/.*\"written_boottime_ms\":\\([0-9]*\\).*/\\1/p' \"$f\"); [ -n \"$w\" ] || exit 1; u=$(cut -d' ' -f1 /proc/uptime); [ $(( ${u%%.*} * 1000 - w )) -le %d ]" .file (int64 .maxAgeMs) -}}
{{- end -}}

{{/* n2front.probes.logicLiveness: "" / none (default) or heartbeat. Returns JSON {on, ms,
maxAgeMs}. ms = n2front.probes.logicHeartbeatMs (100-60000, default 2000), maxAgeMs =
n2front.probes.logicMaxAgeMs (above 2 x ms, at most 600000; default 5 x ms, at least 10000). */}}
{{- define "firecell-5gc.n2frontLogicHeartbeat" -}}
{{- $p := (.Values.n2front).probes | default dict -}}
{{- $mode := toString ($p.logicLiveness | default "") -}}
{{- if not (has $mode (list "" "none" "heartbeat")) -}}
{{- fail (printf "n2front.probes.logicLiveness %q: \"\" or none (no n2f liveness probe) or heartbeat (N2F_LOGIC_HEARTBEAT_MS, needs an n2-front image with accelleran/cn5g-n2-front#50) (AD-547)" $mode) -}}
{{- end -}}
{{- $ms := 2000 -}}
{{- if not (kindIs "invalid" $p.logicHeartbeatMs) -}}
{{- $n := include "firecell-5gc.wholeNumber" $p.logicHeartbeatMs -}}
{{- if or (not $n) (lt (int64 $n) 100) (gt (int64 $n) 60000) -}}
{{- fail (printf "n2front.probes.logicHeartbeatMs %v: a whole number 100-60000 (N2F_LOGIC_HEARTBEAT_MS) (AD-547)" $p.logicHeartbeatMs) -}}
{{- end -}}
{{- $ms = int64 $n -}}
{{- end -}}
{{- $maxAge := max 10000 (mul 5 $ms) -}}
{{- if not (kindIs "invalid" $p.logicMaxAgeMs) -}}
{{- $n := include "firecell-5gc.wholeNumber" $p.logicMaxAgeMs -}}
{{- if or (not $n) (le (int64 $n) (mul 2 $ms)) (gt (int64 $n) 600000) -}}
{{- fail (printf "n2front.probes.logicMaxAgeMs %v: a whole number above 2 x logicHeartbeatMs (%v ms) and at most 600000 (AD-547)" $p.logicMaxAgeMs $ms) -}}
{{- end -}}
{{- $maxAge = int64 $n -}}
{{- end -}}
{{- dict "on" (eq $mode "heartbeat") "ms" $ms "maxAgeMs" $maxAge | toJson -}}
{{- end -}}

{{/* The env of the probe strategies: N2F_LOGIC_HEARTBEAT_MS on n2f with logicLiveness
heartbeat, else nothing. Input: dict root, c. */}}
{{- define "firecell-5gc.n2frontProbeEnv" -}}
{{- $lg := include "firecell-5gc.n2frontLogicHeartbeat" .root | fromJson -}}
{{- if and $lg.on (eq .c "n2f") }}
# n2front.probes.logicLiveness heartbeat: n2f writes /run/n2f/logic-heartbeat.json.
- name: N2F_LOGIC_HEARTBEAT_MS
  value: {{ int64 $lg.ms | quote }}
{{- end }}
{{- end -}}
