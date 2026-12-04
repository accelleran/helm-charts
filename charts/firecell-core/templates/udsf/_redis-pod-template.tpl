{{- /*
Pod template of the udsf-redis StatefulSet (layout statefulset). Its own
named template so the StatefulSet can carry its sha256. Param: root.
*/ -}}
{{- define "firecell-5gc.udsfRedisPodTemplate" -}}
{{- $r := .Values.udsf.redis }}
{{- $st := $r.statefulset | default dict }}
{{- $res := $st.resources | default dict }}
metadata:
  labels:
    app: udsf-redis
    firecell.io/redis-layout: statefulset
spec:
  terminationGracePeriodSeconds: 40
  {{- with $r.priorityClassName }}
  priorityClassName: {{ . }}
  {{- end }}
  {{- with $r.nodeSelector }}
  nodeSelector:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  affinity:
    {{- with ($r.affinity | default dict).nodeAffinity }}
    nodeAffinity:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    # One copy per node (RH-8).
    podAntiAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        - topologyKey: kubernetes.io/hostname
          labelSelector:
            matchLabels:
              app: udsf-redis
              firecell.io/redis-layout: statefulset
  # Never evicted from a lost node (RH-9, RH-26): the pod is node-bound
  # by its PVC, Sentinel promotes a running copy instead.
  tolerations:
    - key: node.kubernetes.io/not-ready
      operator: Exists
      effect: NoExecute
    - key: node.kubernetes.io/unreachable
      operator: Exists
      effect: NoExecute
    - key: node.kubernetes.io/out-of-service
      operator: Exists
      effect: NoExecute
    {{- with $r.tolerations }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
  {{- /* Own key, not global.imagePullSecrets: no chart-wide value in this template (§9.7 item 3). */}}
  {{- with $st.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  # Native sidecars (Kubernetes >= 1.33 stable): sentinel first, ha-agent
  # second; redis starts after both, and they stop after it (§9 Kind row).
  initContainers:
    - name: sentinel
      image: {{ $st.image }}
      imagePullPolicy: IfNotPresent
      restartPolicy: Always
      command: ["/bin/sh", "/ha/sentinel-start.sh"]
      env:
        {{- include "firecell-5gc.udsfRedisStsEnv" $st | nindent 8 }}
      ports:
        - name: sentinel
          containerPort: 26379
          protocol: TCP
      readinessProbe:
        exec:
          command: ["/bin/sh", "-c", "[ \"$(valkey-cli -p 26379 ping)\" = PONG ]"]
        periodSeconds: 5
        timeoutSeconds: 2
      livenessProbe:
        exec:
          command: ["/bin/sh", "/ha/ha-gate.sh", "sentinel", "--", "valkey-cli", "-p", "26379", "ping"]
        periodSeconds: 10
        timeoutSeconds: 2
        failureThreshold: 3
      resources:
        {{- include "firecell-5gc.udsfRedisW4Res" $res.sentinel | nindent 8 }}
      volumeMounts:
        {{- include "firecell-5gc.udsfRedisStsMounts" . | nindent 8 }}
    - name: ha-agent
      image: {{ $st.image }}
      imagePullPolicy: IfNotPresent
      restartPolicy: Always
      command: ["/bin/sh", "/ha/ha-agent.sh"]
      env:
        {{- include "firecell-5gc.udsfRedisStsEnv" $st | nindent 8 }}
      resources:
        {{- include "firecell-5gc.udsfRedisW4Res" $res.haAgent | nindent 8 }}
      volumeMounts:
        {{- include "firecell-5gc.udsfRedisStsMounts" . | nindent 8 }}
  containers:
    - name: redis
      image: {{ $st.image }}
      imagePullPolicy: IfNotPresent
      command: ["/bin/sh", "/ha/redis-start.sh"]
      env:
        {{- include "firecell-5gc.udsfRedisStsEnv" $st | nindent 8 }}
      ports:
        - name: redis
          containerPort: 6379
          protocol: TCP
      # No startup probe (§9 Probes, N29). Readiness = in sync; liveness
      # passes while the agent has not answered (N23) and accepts -LOADING.
      readinessProbe:
        exec:
          command: ["/bin/sh", "/ha/redis-ready.sh"]
        periodSeconds: 2
        timeoutSeconds: 2
      livenessProbe:
        exec:
          command: ["/bin/sh", "/ha/ha-gate.sh", "redis", "--", "valkey-cli", "-p", "6379", "ping"]
        periodSeconds: 10
        timeoutSeconds: 2
        failureThreshold: 3
      resources:
        {{- include "firecell-5gc.udsfRedisW4Res" $res.redis | nindent 8 }}
      volumeMounts:
        {{- include "firecell-5gc.udsfRedisStsMounts" . | nindent 8 }}
  volumes:
    - name: ha-run
      emptyDir: {}
    - name: agent
      configMap:
        name: udsf-redis-agent-r{{ $r.templateRevision | int }}
        defaultMode: 0555
    - name: seed
      configMap:
        name: udsf-redis-seed
    - name: knobs
      configMap:
        name: udsf-redis-knobs
{{- end }}
