{{- /*
lane6's shutdown-budget contract (accelleran/cn5g-smf#198, 05167aea, smf_udsf_lease.hpp
smf_shutdown_drain_budget): the SMF's shutdown budget against the pod's grace period.

The SMF reads SMF_SHUTDOWN_DRAIN_BUDGET_MS (digits, 1-3600000, default 20000; counted
from the start of its SIGTERM shutdown, which it covers whole) and
SMF_TERMINATION_GRACE_SECONDS (digits, 1-1000000000; unset = the Kubernetes default
30 s), and refuses to start unless budget + 5000 <= grace x 1000. The chart sets
SMF_TERMINATION_GRACE_SECONDS from the pod's own terminationGracePeriodSeconds, so the
two cannot drift, and refuses at render time what the SMF would refuse at start.

Seats (smf.activeActive): the kubelet sends SIGTERM only after preStop, which waits
at most drainTimeoutS + 5 s, and the grace period covers both. So a seat needs
grace >= drainTimeoutS + 5 + ceil(budget / 1000) + 5 (5 s margin), which also meets
the SMF's own check; that is the seats' default. The SMF assumes SIGTERM comes at the
start of the grace period and cannot see the preStop wait before it, so its check passes
here easily: this render check is the only guard for the preStop part (lane6, 5 Dec).
Keep it when the seat drain or the SMF check changes.

firecell-5gc.smfShutdown returns JSON {grace, budget, budgetSet}. The seat checks
also run inside the seat validation (firecell-5gc.smfShutdownCalc with aaOn true), so a
seat refusal is reported by the first seat template, as the other seat refusals.
*/ -}}
{{- define "firecell-5gc.smfShutdown" -}}
{{- include "firecell-5gc.smfShutdownCalc" (dict "root" . "aaOn" (include "firecell-5gc.smfAaWorkload" .)) -}}
{{- end }}

{{- /* Param: dict root, aaOn (the seats are on). */ -}}
{{- define "firecell-5gc.smfShutdownCalc" -}}
{{- $s := .root.Values.smf -}}
{{- $aaOn := .aaOn -}}
{{- $aa := $s.activeActive | default dict -}}
{{- $budgetSet := not (or (kindIs "invalid" $s.shutdownDrainBudgetMs) (eq (toString $s.shutdownDrainBudgetMs) "")) -}}
{{- $budget := 20000 -}}
{{- if $budgetSet -}}
{{- $b := include "firecell-5gc.wholeNumber" $s.shutdownDrainBudgetMs -}}
{{- if or (not $b) (lt (int64 $b) 1) (gt (int64 $b) 3600000) -}}
{{- fail (printf "smf.shutdownDrainBudgetMs %v: a whole number of milliseconds, 1-3600000 (SMF_SHUTDOWN_DRAIN_BUDGET_MS; empty = the SMF default 20000; accelleran/cn5g-smf#198)" (include "firecell-5gc.smfShowNumber" $s.shutdownDrainBudgetMs)) -}}
{{- end -}}
{{- $budget = int64 $b -}}
{{- end -}}
{{- $budgetS := div (add $budget 999) 1000 -}}
{{- $grace := 30 -}}
{{- if $aaOn -}}
{{- $d := int64 ($aa.drainTimeoutS | default 120) -}}
{{- $min := add $d 5 $budgetS 5 -}}
{{- $grace = $min -}}
{{- if not (or (kindIs "invalid" $aa.terminationGracePeriodSeconds) (eq (toString $aa.terminationGracePeriodSeconds) "")) -}}
{{- $g := include "firecell-5gc.wholeNumber" $aa.terminationGracePeriodSeconds -}}
{{- if or (not $g) (lt (int64 $g) $min) (gt (int64 $g) 1000000000) -}}
{{- fail (printf "smf.activeActive.terminationGracePeriodSeconds %v: at least drainTimeoutS + 5 (the preStop wait) + the SMF shutdown budget (%d ms, smf.shutdownDrainBudgetMs) + 5 = %d s, so the kubelet kills neither a draining seat nor its shutdown (LLD-SMF-SEATS-DELTA §3.3; AD-214; accelleran/cn5g-smf#198)" (include "firecell-5gc.smfShowNumber" $aa.terminationGracePeriodSeconds) $budget $min) -}}
{{- end -}}
{{- $grace = int64 $g -}}
{{- end -}}
{{- else -}}
{{- if not (or (kindIs "invalid" $s.terminationGracePeriodSeconds) (eq (toString $s.terminationGracePeriodSeconds) "")) -}}
{{- $g := include "firecell-5gc.wholeNumber" $s.terminationGracePeriodSeconds -}}
{{- if or (not $g) (lt (int64 $g) 1) (gt (int64 $g) 1000000000) -}}
{{- fail (printf "smf.terminationGracePeriodSeconds %v: a whole number of seconds, 1-1000000000 (SMF_TERMINATION_GRACE_SECONDS; accelleran/cn5g-smf#198)" (include "firecell-5gc.smfShowNumber" $s.terminationGracePeriodSeconds)) -}}
{{- end -}}
{{- $grace = int64 $g -}}
{{- end -}}
{{- if gt (add $budget 5000) (mul $grace 1000) -}}
{{- fail (printf "smf.shutdownDrainBudgetMs %d + 5000 is more than smf.terminationGracePeriodSeconds %d x 1000: the SMF refuses to start (smf_shutdown_drain_budget, accelleran/cn5g-smf#198). Raise the grace period or lower the budget (the default budget 20000 needs at least 25 s)" $budget $grace) -}}
{{- end -}}
{{- end -}}
{{- dict "grace" $grace "budget" $budget "budgetSet" $budgetSet | toJson -}}
{{- end }}

{{- /* A value for an error message: whole numbers without the float form that YAML
       values get (3600001, not 3.600001e+06); anything else as given. */ -}}
{{- define "firecell-5gc.smfShowNumber" -}}
{{- $w := include "firecell-5gc.wholeNumber" . -}}
{{- if $w }}{{ $w }}{{ else }}{{ . }}{{ end -}}
{{- end }}
