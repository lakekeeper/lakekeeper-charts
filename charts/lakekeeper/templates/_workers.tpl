{{/*
Helpers of the headless workers: optimize workers and task workers.
*/}}

{{/*
Name of the ClusterIP Service KEDA asks for the demand of the worker queues.
*/}}
{{- define "lakekeeper.workers.metricsServiceName" -}}
{{- printf "%s-metrics" (include "iceberg-catalog.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{/*
A quantity in bytes: a whole number with an optional Kubernetes suffix, such as `8Gi` or `500M`.
Empty when the quantity does not parse.
*/}}
{{- define "lakekeeper.workers.quantityBytes" -}}
{{- if or (kindIs "float64" .) (kindIs "int64" .) (kindIs "int" .) -}}
{{- int64 . -}}
{{- else if regexMatch `^[0-9]+(Ki|Mi|Gi|Ti|Pi|Ei|k|M|G|T|P|E)?$` (toString .) -}}
{{- $number := regexFind `^[0-9]+` (toString .) -}}
{{- $factors := dict "" 1 "Ki" 1024 "Mi" 1048576 "Gi" 1073741824 "Ti" 1099511627776 "Pi" 1125899906842624 "Ei" 1152921504606846976 "k" 1000 "M" 1000000 "G" 1000000000 "T" 1000000000000 "P" 1000000000000000 "E" 1000000000000000000 -}}
{{- /* `atoi` reads decimal; `int64` would read "010" as octal. */ -}}
{{- mul (atoi $number) (index $factors (trimPrefix $number (toString .))) -}}
{{- end -}}
{{- end }}

{{/*
A Kubernetes quantity as text: a number stays a number, without an exponent.
*/}}
{{- define "lakekeeper.workers.quantityText" -}}
{{- if or (kindIs "float64" .) (kindIs "int64" .) (kindIs "int" .) -}}
{{- int64 . -}}
{{- else -}}
{{- toString . -}}
{{- end -}}
{{- end }}

{{/*
A number of bytes in the form Kubernetes writes a quantity back: the largest suffix that divides it, binary (`Gi`)
when "binary" is true, else decimal (`G`). KEDA writes the ScaledJob back in this form, and a different text makes
the next `helm upgrade` (server-side apply) fail with a conflict. Context: dict with "bytes" and "binary".
*/}}
{{- define "lakekeeper.workers.canonicalQuantity" -}}
{{- $base := .binary | ternary 1024 1000 -}}
{{- $suffixes := .binary | ternary (list "" "Ki" "Mi" "Gi" "Ti" "Pi" "Ei") (list "" "k" "M" "G" "T" "P" "E") -}}
{{- $number := int64 .bytes -}}
{{- $exponent := 0 -}}
{{- range until 6 -}}
{{- if and (eq $exponent .) (eq (mod $number $base) 0) -}}
{{- $number = div $number $base -}}
{{- $exponent = add1 $exponent -}}
{{- end -}}
{{- end -}}
{{- printf "%d%s" $number (index $suffixes $exponent) -}}
{{- end }}

{{/*
A memory quantity such as `4Gi` in the form Kubernetes writes it back, see "lakekeeper.workers.canonicalQuantity".
*/}}
{{- define "lakekeeper.workers.canonicalMemory" -}}
{{- include "lakekeeper.workers.canonicalQuantity" (dict "bytes" (include "lakekeeper.workers.quantityBytes" .) "binary" (regexMatch "i$" (toString .))) -}}
{{- end }}

{{/*
A duration of LAKEKEEPER__TASK_* in whole seconds, milliseconds rounded up. Context: dict with "key", the path of
the value such as optimizeWorkers.drainTimeout, "value", and "positive" when Lakekeeper refuses 0. Fails the render
when the duration does not parse: Lakekeeper reads a value without a unit as a number and refuses it.
*/}}
{{- define "lakekeeper.workers.seconds" -}}
{{- if not (regexMatch "^[0-9]+(s|ms)$" .value) }}
{{- fail (printf "%s is %q; it must be a whole number of seconds or milliseconds with its unit, such as 300s or 500ms." .key .value) }}
{{- end }}
{{- if and .positive (regexMatch "^0+(s|ms)$" .value) }}
{{- fail (printf "%s is %q; it must be greater than 0." .key .value) }}
{{- end }}
{{- /* `atoi` reads decimal; `int64` would read "0300" as octal. */ -}}
{{- hasSuffix "ms" .value | ternary (div (add (atoi (trimSuffix "ms" .value)) 999) 1000) (atoi (trimSuffix "s" .value)) -}}
{{- end }}

{{/*
The task queues of Lakekeeper, as a YAML list: the queue name, the variable of its worker count, and the edition
that has it (`core`: both editions). `companionQueue` names a queue that the same variable gives one more worker per
process; it scales with its queue. `inGroups: false` keeps a queue out of `taskWorkers.groups`. A worker sets the count of its own queues and 0 for all others, so that it runs
only the tasks it is sized for. Lakekeeper ignores the variable of a queue it does not know. Add a queue in the chart
version that supports the Lakekeeper version that adds it.
*/}}
{{- define "lakekeeper.workers.queues" -}}
- name: optimize
  variable: LAKEKEEPER__TASK_OPTIMIZE_WORKERS
  edition: plus
- name: expire_snapshots
  variable: LAKEKEEPER__TASK_EXPIRE_SNAPSHOTS_WORKERS
  edition: plus
- name: remove_orphan_files
  variable: LAKEKEEPER__TASK_REMOVE_ORPHAN_FILES_WORKERS
  edition: plus
- name: soft_deletion
  variable: LAKEKEEPER__TASK_SOFT_DELETION_WORKERS
  edition: core
- name: tabular_purge
  variable: LAKEKEEPER__TASK_TABULAR_PURGE_WORKERS
  edition: core
- name: task_log_cleanup
  variable: LAKEKEEPER__TASK_LOG_CLEANUP_WORKERS
  edition: core
- name: table_health
  variable: LAKEKEEPER__TASK_TABLE_HEALTH_WORKERS
  edition: core
  companionQueue: table_health_enumeration
- name: backup_capture
  variable: LAKEKEEPER__TASK_BACKUP_CAPTURE_WORKERS
  edition: plus
  inGroups: false
- name: backup_data
  variable: LAKEKEEPER__TASK_BACKUP_DATA_WORKERS
  edition: plus
  inGroups: false
- name: backup_restore
  variable: LAKEKEEPER__TASK_BACKUP_RESTORE_WORKERS
  edition: plus
  inGroups: false
{{- end }}

{{/*
The variables of the worker counts of every task queue, separated by spaces.
*/}}
{{- define "lakekeeper.workers.queueWorkerVariables" -}}
{{- $variables := list }}
{{- range include "lakekeeper.workers.queues" . | fromYamlArray }}
{{- $variables = append $variables .variable }}
{{- end }}
{{- join " " $variables -}}
{{- end }}

{{/*
The `env` names the chart sets for every worker, separated by spaces.
*/}}
{{- define "lakekeeper.workers.reservedEnv" -}}
LAKEKEEPER__SERVE_HTTP_API {{ include "lakekeeper.workers.queueWorkerVariables" . }} LAKEKEEPER__TASK_IDLE_EXIT_AFTER LAKEKEEPER__TASK_MAX_LIFETIME LAKEKEEPER__TASK_DRAIN_TIMEOUT LAKEKEEPER__PG_READ_POOL_CONNECTIONS LAKEKEEPER__PG_WRITE_POOL_CONNECTIONS
{{- end }}

{{/*
Checks the settings every workers block has; fails the render with a message that names the setting. Context: dict
with "root", "key" (the workers block, such as optimizeWorkers), "noun" (such as "optimize workers"), "keda" (true
when some of its workers run as KEDA Jobs) and "reservedEnv" (the helper that names the variables the chart sets for
these workers).
*/}}
{{- define "lakekeeper.workers.validateSettings" -}}
{{- $root := .root }}
{{- $c := index $root.Values .key }}
{{- $drain := toString $c.drainTimeout }}
{{- $drainSeconds := int64 (include "lakekeeper.workers.seconds" (dict "key" (printf "%s.drainTimeout" .key) "value" $drain)) }}
{{- if lt (int64 $c.terminationGracePeriodSeconds) (add $drainSeconds 30) }}
{{- fail (printf "%s.terminationGracePeriodSeconds is %v; with drainTimeout %s it must be at least %d, or Kubernetes kills the worker before it stops cleanly. Raise it or lower drainTimeout." .key $c.terminationGracePeriodSeconds $drain (add $drainSeconds 30)) }}
{{- end }}
{{- if .keda }}
{{- $_ := include "lakekeeper.workers.seconds" (dict "key" (printf "%s.keda.idleExitAfter" .key) "value" (toString $c.keda.idleExitAfter) "positive" true) }}
{{- $_ := include "lakekeeper.workers.seconds" (dict "key" (printf "%s.keda.maxLifetime" .key) "value" (toString $c.keda.maxLifetime) "positive" true) }}
{{- end }}
{{- $reserved := include .reservedEnv $root | splitList " " }}
{{- range $c.extraEnv }}
{{- if has .name $reserved }}
{{- fail (printf "%s.extraEnv: the chart sets %s for %s; remove it." $.key .name $.noun) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
The worker count the catalog Pods get for a queue from catalog.config and catalog.extraEnv, "" when neither sets it,
"valueFrom" when catalog.extraEnv reads it from a Secret or ConfigMap, "empty" when catalog.extraEnv sets it to an
empty value. Context: dict with "root" and "variable".
*/}}
{{- define "lakekeeper.workers.catalogCount" -}}
{{- $count := index .root.Values.catalog.config .variable | default "" }}
{{- range .root.Values.catalog.extraEnv }}
{{- if eq .name $.variable }}
{{- $count = hasKey . "valueFrom" | ternary "valueFrom" (.value | default "empty") }}
{{- end }}
{{- end }}
{{- toString $count -}}
{{- end }}

{{/*
Fails the render when catalog.config or catalog.extraEnv runs workers of a queue that worker Pods run: the catalog
would run its tasks next to the API. Context: dict with "root", "setting" (the value that moves the queue, such as
optimizeWorkers.enabled), "tasks" (such as "optimize tasks") and "variable" (the worker count of the queue).
*/}}
{{- define "lakekeeper.workers.validateCatalogCount" -}}
{{- if not (has (include "lakekeeper.workers.catalogCount" .) (list "" "0")) }}
{{- fail (printf "%s runs %s in the worker Pods: set %s of the catalog (catalog.config or catalog.extraEnv) to 0 or remove it." .setting .tasks .variable) }}
{{- end }}
{{- end }}

{{/*
`env` of a worker, each name once: the ScaledJob refuses a name listed twice. A name set more than once keeps the
place of its first entry and the value of its last. Context: see "lakekeeper.workers.envEntries" (also used by the
check-db init container through its "envTemplate").
*/}}
{{- define "lakekeeper.workers.env" }}
{{- $order := list }}
{{- $byName := dict }}
{{- /* `toYaml` drops the last line break, which ends the value of the last entry when it ends with a newline. */}}
{{- range include "lakekeeper.workers.envEntries" . | printf "%s\n" | fromYamlArray }}
{{- if not (hasKey $byName .name) }}
{{- $order = append $order .name }}
{{- end }}
{{- $_ := set $byName .name . }}
{{- end }}
{{- $env := list }}
{{- range $order }}
{{- $env = append $env (get $byName .) }}
{{- end }}
{{ toYaml $env }}
{{- end }}

{{/*
The `env` entries of a worker in order of precedence, the last entry of a name wins: the chart's entries,
`catalog.extraEnv` without the names the chart sets only for workers, the workers' `extraEnv`, "classExtraEnv".
Context: dict with "Values", "Release", "Chart", "job" (true for the Pods of a KEDA Job), "values" (the workers
block, such as optimizeWorkers), "counts" (a dict of the worker count of each queue the worker runs, by queue name),
"readPoolConnections" and "writePoolConnections" (the sizes of the database pools), "ownEnv" (optional, the helper of the entries only these workers
get), "reservedEnv" (the helper that names the variables the chart sets for these workers) and "classExtraEnv"
(optional).
*/}}
{{- define "lakekeeper.workers.envEntries" }}
{{- include "iceberg-catalog.env.base" . }}
- name: LAKEKEEPER__SERVE_HTTP_API
  value: "false"
{{- range include "lakekeeper.workers.queues" . | fromYamlArray }}
- name: {{ .variable }}
  value: {{ get $.counts .name | default 0 | toString | quote }}
{{- end }}
{{- /* Unset, a worker of a Deployment never stops on its own. */}}
{{- if .job }}
- name: LAKEKEEPER__TASK_IDLE_EXIT_AFTER
  value: {{ .values.keda.idleExitAfter | quote }}
- name: LAKEKEEPER__TASK_MAX_LIFETIME
  value: {{ .values.keda.maxLifetime | quote }}
{{- end }}
- name: LAKEKEEPER__TASK_DRAIN_TIMEOUT
  value: {{ .values.drainTimeout | quote }}
- name: LAKEKEEPER__PG_READ_POOL_CONNECTIONS
  value: {{ .readPoolConnections | toString | quote }}
- name: LAKEKEEPER__PG_WRITE_POOL_CONNECTIONS
  value: {{ .writePoolConnections | toString | quote }}
{{- with .ownEnv }}
{{- include . $ }}
{{- end }}
{{- $reserved := include .reservedEnv . | splitList " " }}
{{- $inherited := list }}
{{- range .Values.catalog.extraEnv }}
{{- if not (has .name $reserved) }}
{{- $inherited = append $inherited . }}
{{- end }}
{{- end }}
{{- if $inherited }}
{{ tpl (toYaml $inherited) . }}
{{- end }}
{{- if .values.extraEnv }}
{{ tpl (toYaml .values.extraEnv) . }}
{{- end }}
{{- if .classExtraEnv }}
{{ tpl (toYaml .classExtraEnv) . }}
{{- end }}
{{- end }}

{{/*
The Pod template of headless workers, shared by their ScaledJobs and Deployments. Context: dict with
- "root";
- "values": the workers block, such as optimizeWorkers;
- "job": true for the Pods of a KEDA Job, false for the Pods of a Deployment;
- "component": the component label and the name of the worker container;
- "labels" (optional): more labels of the Pods, as YAML;
- "modeLabel": the label that marks the Pods of a Deployment;
- "env": the context of "lakekeeper.workers.env";
- "cpu" and "memory": the request and the limit, in the form Kubernetes writes them back;
- "ephemeralStorage" (optional): the request of the worker container;
- "nodeSelector", "tolerations", "affinity" and "securityContext" of the Pods;
- "volumes" and "volumeMounts" (optional): the first volumes of the Pods and mounts of the worker container, as YAML;
- "skipMountPath" (optional): a mount path of catalog.extraVolumeMounts the worker container does not get.
*/}}
{{- define "lakekeeper.workers.podTemplate" }}
{{- $root := .root }}
{{- $c := .values }}
{{- $resources := dict "requests" (dict "cpu" .cpu "memory" .memory) "limits" (dict "cpu" .cpu "memory" .memory) }}
{{- $mounts := list }}
{{- range $root.Values.catalog.extraVolumeMounts }}
{{- if ne .mountPath ($.skipMountPath | default "") }}
{{- $mounts = append $mounts . }}
{{- end }}
{{- end }}
{{- $mounts = concat $mounts ($c.extraVolumeMounts | default list) }}
{{- $volumes := concat ($root.Values.catalog.extraVolumes | default list) ($c.extraVolumes | default list) }}
metadata:
  annotations:
    checksum/secret-config-envs: {{ include (print $root.Template.BasePath "/config/secret-config-envs.yaml") $root | sha256sum }}
    {{- if .job }}
    {{- /* The chart's two keys win over the same keys in podAnnotations: the docs rely on both. */}}
    {{- toYaml (merge (dict "karpenter.sh/do-not-disrupt" "true" "cluster-autoscaler.kubernetes.io/safe-to-evict" "false") ($c.podAnnotations | default dict)) | nindent 4 }}
    {{- else }}
    {{- /* The cluster-autoscaler keeps a node with an emptyDir Pod (such as a `local` spill) unless the Pod may be evicted. */}}
    {{- toYaml (merge (deepCopy ($c.podAnnotations | default dict)) (dict "cluster-autoscaler.kubernetes.io/safe-to-evict" "true")) | nindent 4 }}
    {{- end }}
  labels:
    {{- include "iceberg-catalog.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
    {{- with .labels }}
    {{- . | nindent 4 }}
    {{- end }}
    {{- if not .job }}
    {{ .modeLabel }}: standing
    {{- end }}
    {{- with $c.podLabels }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
spec:
  restartPolicy: {{ .job | ternary "Never" "Always" }}
  terminationGracePeriodSeconds: {{ int $c.terminationGracePeriodSeconds }}
  {{- with $root.Values.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .nodeSelector }}
  nodeSelector:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .tolerations }}
  tolerations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .affinity }}
  affinity:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $c.priorityClassName }}
  priorityClassName: {{ . | quote }}
  {{- end }}
  serviceAccountName: {{ include "iceberg-catalog.serviceAccountName" $root }}
  {{- with .securityContext }}
  securityContext:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  initContainers:
    {{- with $c.extraInitContainers }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
    {{- include "iceberg-catalog.init_container.check_db" (merge (dict "awaitMigration" true "envTemplate" "lakekeeper.workers.env" "extraEnvFrom" $c.extraEnvFrom "extraVolumeMounts" $c.extraVolumeMounts "resources" $resources) .env) | trim | nindent 4 }}
  containers:
    - name: {{ .component }}
      {{- include "iceberg-catalog.image" $root | trim | nindent 6 }}
      env:
        {{- include "lakekeeper.workers.env" .env | trim | nindent 8 }}
      envFrom:
        {{- include "iceberg-catalog.envFrom" $root | trim | nindent 8 }}
        {{- with $root.Values.catalog.extraEnvFrom }}
        {{- tpl (toYaml .) $root | nindent 8 }}
        {{- end }}
        {{- with $c.extraEnvFrom }}
        {{- tpl (toYaml .) $root | nindent 8 }}
        {{- end }}
      {{- with $root.Values.catalog.command }}
      command:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      args:
        - serve
      ports:
        - name: metrics
          containerPort: 9000
          protocol: TCP
      {{- if not .job }}
      {{- /* /health checks Postgres, secrets and auth, not the task workers: a liveness probe would not help. */}}
      readinessProbe:
        httpGet:
          path: /health
          port: 8181
        periodSeconds: 10
        timeoutSeconds: 5
      {{- end }}
      resources:
        {{- /* In the form KEDA writes them back, see "lakekeeper.workers.canonicalQuantity". */}}
        requests:
          cpu: {{ .cpu | quote }}
          memory: {{ .memory | quote }}
          {{- with .ephemeralStorage }}
          ephemeral-storage: {{ . | quote }}
          {{- end }}
        limits:
          cpu: {{ .cpu | quote }}
          memory: {{ .memory | quote }}
      {{- if or .volumeMounts $mounts }}
      volumeMounts:
        {{- with .volumeMounts }}
        {{- . | nindent 8 }}
        {{- end }}
        {{- with $mounts }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- end }}
  {{- if or .volumes $volumes }}
  volumes:
    {{- with .volumes }}
    {{- . | nindent 4 }}
    {{- end }}
    {{- with $volumes }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
  {{- end }}
{{- end }}
