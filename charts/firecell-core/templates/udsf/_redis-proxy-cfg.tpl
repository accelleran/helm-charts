{{- /*
haproxy.cfg of the UDSF Redis sidecar (udsf.redis.mode sentinel-sidecar,
LLD-REDIS-HA §7.1 option b3 / RH-4). Used twice: as the data of
redis-proxy-configmap.yaml and for the checksum/udsf-redis-proxy annotation of
the UDSF pod, so the pod restarts only when this text changes (not on a chart
version bump, which changes the ConfigMap labels).

The sidecar listens on 127.0.0.1:<udsf.redis.port> and forwards to the
instance of udsf.redis.sentinel.instances whose TCP check sees role:master.
When the primary moves, the old one fails the check (fall 2) and its sessions
are cut (on-marked-down shutdown-sessions), so the UDSF re-dials into the new
one. A second frontend on :<sidecar.monitorPort> answers /ready with 200 while
at least one server is usable and 503 otherwise (the sidecar readiness probe).
The password is never in the config: HAProxy expands "${REDIS_PASSWORD}" from
the container environment (Secret udsf.redis.auth.existingSecret).
Param: the root context.
*/ -}}
{{- define "firecell-5gc.udsfRedisProxyCfg" -}}
{{- $redis := include "firecell-5gc.udsfRedisAddr" . | fromYaml -}}
{{- $s := .Values.udsf.redis.sentinel -}}
{{- $sc := $s.sidecar -}}
{{- $t := $sc.timeouts | default dict -}}
{{- $auth := .Values.udsf.redis.auth | default dict -}}
global
  log stdout format raw local0 info
  # A fixed maxconn keeps the fd table small (the default follows the
  # container's open-file limit).
  maxconn {{ $sc.maxconn | default 1024 }}

# Run-time name resolution of the server lines with the pod's name servers
# (parse-resolv-conf). HAProxy does not use the resolv.conf search list here,
# so instances are fully qualified names or IPv4 addresses (validated).
# Defaults kept: timeout resolve 1s, hold nx/refused/timeout/other 30s.
resolvers udsf_dns
  parse-resolv-conf
  {{- $df := "drop" }}
  {{- if not (kindIs "invalid" $sc.dnsFailure) }}
  {{- $df = $sc.dnsFailure }}
  {{- end }}
  {{- if not (has $df (list "drop" "keep")) }}
  {{- fail (printf "udsf.redis.sentinel.sidecar.dnsFailure must be drop or keep (got %v)" $df) }}
  {{- end }}
  {{- if eq $df "keep" }}
  # udsf.redis.sentinel.sidecar.dnsFailure keep: a resolution that times out, is
  # refused or fails otherwise keeps the last address (a partition that cuts the
  # CoreDNS copy this resolver's socket goes to must not drop every Redis server
  # after 30 s); a name that no longer exists (NXDOMAIN) still drops it after 30 s.
  hold timeout 24h
  hold refused 24h
  hold other 24h
  {{- end }}

defaults
  mode tcp
  log global
  timeout connect {{ $t.connect | default "1s" }}
  # Above the go-redis v8 pool IdleTimeout (5 min), so HAProxy does not
  # cut idle pooled connections first.
  timeout client {{ $t.idle | default "10m" }}
  timeout server {{ $t.idle | default "10m" }}
  timeout check {{ $t.check | default "1s" }}

frontend udsf_redis
  bind 127.0.0.1:{{ $redis.port }}
  default_backend udsf_redis_primary

# Readiness of the sidecar (kubelet httpGet on the pod IP): 503 when no
# instance passes the role:master check, 200 otherwise.
frontend udsf_redis_monitor
  mode http
  bind :{{ $sc.monitorPort }}
  timeout client 5s
  monitor-uri /ready
  monitor fail if { nbsrv(udsf_redis_primary) lt 1 }

backend udsf_redis_primary
  option tcp-check
  tcp-check connect
  {{- if $auth.existingSecret }}
  # FIXME(limitation): inline AUTH; the password must not contain white space.
  tcp-check send "AUTH ${REDIS_PASSWORD}\r\n"
  tcp-check expect string +OK
  {{- end }}
  tcp-check send PING\r\n
  tcp-check expect string +PONG
  tcp-check send info\ replication\r\n
  # A string that is not found makes HAProxy wait for more data until
  # "timeout check" (a replica showed up as an L7 timeout of 1 s in the
  # container test). So first wait for a field that follows the role line
  # in both roles, then test the role with min-recv 0 ("the evaluation
  # result is always conclusive"): a replica fails at once.
  tcp-check expect string master_repl_offset:
  tcp-check expect min-recv 0 string role:master
  # Fenced in (LLD-REDIS-HA §7.2, RH-23): at least one good replica in the
  # min-replicas-to-write sense. An old primary isolated by a partition
  # still says role:master until Sentinel demotes it, but its good count
  # is 0; so is a master still loading its AOF. Both are DOWN here. The
  # field precedes master_repl_offset, so it is in the buffer already.
  {{- if $redis.goodSlaves }}
  tcp-check expect min-recv 0 rstring min_slaves_good_slaves:[1-9]
  {{- else }}
  # layout statefulset with durability a or b-redis (W-4 §3): role:master only;
  # min_slaves_good_slaves is checked from durability b on.
  {{- end }}
  tcp-check send QUIT\r\n
  tcp-check expect string +OK
  # balance first (RH-23): with the check above at most one instance
  # passes; if two ever pass for one interval, all connections still go to
  # the first one in the list, not to both.
  balance first
  # init-addr last,libc,none: a name that does not resolve at start leaves
  # that server down (MAINT) instead of stopping HAProxy; resolvers re-resolve
  # it at run time.
  # init-state down: a server (at start, or when its name resolves again)
  # gets traffic only after its first passed check, so a replica is never
  # used before its role is known.
  default-server check inter {{ $sc.checkInterval }} fall 2 rise 1 on-marked-down shutdown-sessions init-state down resolvers udsf_dns init-addr last,libc,none resolve-prefer ipv4
  {{- range $i, $hp := $redis.instances }}
  server redis-{{ $i }} {{ $hp }}
  {{- end }}
{{- end }}
