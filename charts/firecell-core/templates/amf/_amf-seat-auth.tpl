{{- /*
  LIM-117 / LIM-104 L5 (cn5g-amf common/amf_aa_seat_auth.hpp): the name of the
  Secret that holds the seat-route key, when amf.activeActive.seatAuth.enabled is
  true on the seat workload; "" otherwise (nothing rendered). The key itself is
  never in values: a site-provided Secret is given by name only (secretName);
  without one the chart generates oai-amf-aa-seat-auth (seat-auth-secret.yaml).
*/}}
{{- define "firecell-5gc.amfSeatAuthSecret" -}}
{{- $aa := .Values.amf.activeActive | default dict }}
{{- if and (include "firecell-5gc.amfAaWorkload" .) (not (kindIs "invalid" $aa.seatAuth)) }}
{{- if not (kindIs "map" $aa.seatAuth) }}
{{- fail "amf.activeActive.seatAuth must be a map (enabled, secretName)" }}
{{- end }}
{{- $en := $aa.seatAuth.enabled }}
{{- if not (or (kindIs "invalid" $en) (kindIs "bool" $en)) }}
{{- fail (printf "amf.activeActive.seatAuth.enabled must be true or false (got %v)" $en) }}
{{- end }}
{{- if $en }}
{{- $aa.seatAuth.secretName | default "oai-amf-aa-seat-auth" }}
{{- end }}
{{- end }}
{{- end }}
