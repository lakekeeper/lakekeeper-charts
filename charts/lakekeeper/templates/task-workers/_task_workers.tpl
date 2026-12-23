{{/*
The mode of a group: catalog, keda or standing. Context: the group.
*/}}
{{- define "lakekeeper.taskWorkers.mode" -}}
{{- .mode | default "catalog" -}}
{{- end }}

{{/*
The groups whose queues run in worker Pods (mode keda or standing), as a JSON list of dicts with "name" and "group",
sorted by name. Context: the root.
*/}}
{{- define "lakekeeper.taskWorkers.workerGroups" -}}
{{- $groups := list }}
{{- /* `helm upgrade --reuse-values` from chart 0.15 keeps the old values, which have no taskWorkers. */}}
{{- $c := .Values.taskWorkers | default dict }}
{{- range $name, $group := ($c.groups | default dict) }}
{{- if and $group (ne (include "lakekeeper.taskWorkers.mode" $group) "catalog") }}
{{- $groups = append $groups (dict "name" $name "group" $group) }}
{{- end }}
{{- end }}
{{- toJson $groups -}}
{{- end }}

{{/*
Name of the ScaledJob or Deployment of a group. KEDA names each Job `<ScaledJob name>-<5 random characters>`, so the
ScaledJob name keeps 6 characters free of the 63 a Job name may have. Context: dict with "root" and "name".
*/}}
{{- define "lakekeeper.taskWorkers.name" -}}
{{- printf "%s-tasks-%s" (include "iceberg-catalog.fullname" .root) .name -}}
{{- end }}

{{/*
The tasks of each queue that one worker Pod of a group runs at the same time: concurrencyPerQueue, 1 when the group
does not set it. Context: the group.
*/}}
{{- define "lakekeeper.taskWorkers.concurrency" -}}
{{- if hasKey . "concurrencyPerQueue" }}{{ .concurrencyPerQueue }}{{ else }}1{{ end -}}
{{- end }}

{{/*
The companion queues of the queues of a group, as a JSON list, see "lakekeeper.workers.queues". Context: the group.
*/}}
{{- define "lakekeeper.taskWorkers.companionQueues" -}}
{{- $companions := list }}
{{- range include "lakekeeper.workers.queues" . | fromYamlArray }}
{{- if and .companionQueue (has .name $.queues) }}
{{- $companions = append $companions .companionQueue }}
{{- end }}
{{- end }}
{{- toJson $companions -}}
{{- end }}

{{/*
The tasks one worker Pod of a group runs at the same time: concurrencyPerQueue of each queue, and one of each
companion queue. Context: the group.
*/}}
{{- define "lakekeeper.taskWorkers.tasksPerPod" -}}
{{- $companions := include "lakekeeper.taskWorkers.companionQueues" . | fromJsonArray }}
{{- add (mul (int64 (include "lakekeeper.taskWorkers.concurrency" .)) (len .queues)) (len $companions) -}}
{{- end }}

{{/*
The size of the read pool of a worker Pod of a group: 3 connections for each task the Pod runs at the same time,
for the lookups a task runs together when it loads its table, and 2 for the health checks of the process.
Context: the group.
*/}}
{{- define "lakekeeper.taskWorkers.readPoolConnections" -}}
{{- add (mul 3 (include "lakekeeper.taskWorkers.tasksPerPod" .)) 2 -}}
{{- end }}

{{/*
The size of the write pool of a worker Pod of a group: 2 connections for each task the Pod runs at the same time,
for its heartbeat and its commit, and 2 for the cache invalidation and the health checks of the process.
Context: the group.
*/}}
{{- define "lakekeeper.taskWorkers.writePoolConnections" -}}
{{- add (mul 2 (include "lakekeeper.taskWorkers.tasksPerPod" .)) 2 -}}
{{- end }}

{{/*
`resources.cpu` in the form Kubernetes writes it back: whole CPUs such as `1`, or millicores such as `500m`.
*/}}
{{- define "lakekeeper.taskWorkers.cpu" -}}
{{- $cpu := toString . }}
{{- $millis := hasSuffix "m" $cpu | ternary (int64 (trimSuffix "m" $cpu)) (mul (int64 $cpu) 1000) }}
{{- eq (mod $millis 1000) 0 | ternary (toString (div $millis 1000)) (printf "%dm" $millis) -}}
{{- end }}

{{/*
Fails the render when a dict has a key that is not in "keys". The chart has no values schema: without this check, a
misspelled key would be ignored. Context: dict with "values", "keys" and "path" (such as taskWorkers.groups.x).
*/}}
{{- define "lakekeeper.taskWorkers.knownKeys" -}}
{{- range $key, $value := (.values | default dict) }}
{{- if not (has $key $.keys) }}
{{- fail (printf "%s.%s is not a setting. The settings are %s." $.path $key (join ", " $.keys)) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Checks the taskWorkers values; fails the render with a message that names the setting.
*/}}
{{- define "lakekeeper.taskWorkers.validate" -}}
{{- $root := . }}
{{- /* `helm upgrade --reuse-values` from chart 0.15 keeps the old values, which have no taskWorkers. */}}
{{- $c := .Values.taskWorkers | default dict }}
{{- $queues := dict }}
{{- $catalogOnly := dict }}
{{- range include "lakekeeper.workers.queues" . | fromYamlArray }}
{{- if eq (toString .inGroups) "false" }}
{{- $_ := set $catalogOnly .name . }}
{{- else if ne .name "optimize" }}
{{- $_ := set $queues .name . }}
{{- end }}
{{- end }}
{{- $queueNames := keys $queues | sortAlpha }}
{{- $movedBy := dict }}
{{- $keda := false }}
{{- range $name, $group := ($c.groups | default dict) }}
{{- if $group }}
{{- $path := printf "taskWorkers.groups.%s" $name }}
{{- if not (regexMatch "^[a-z]([a-z0-9-]*[a-z0-9])?$" $name) }}
{{- fail (printf "taskWorkers.groups: the group name %q must start with a lower case letter, contain only lower case letters, digits and hyphens, and not end with a hyphen." $name) }}
{{- end }}
{{- include "lakekeeper.taskWorkers.knownKeys" (dict "values" $group "path" $path "keys" (list "mode" "queues" "concurrencyPerQueue" "resources" "keda" "standing" "nodeSelector" "tolerations" "affinity" "extraEnv")) }}
{{- $mode := include "lakekeeper.taskWorkers.mode" $group }}
{{- if not (has $mode (list "catalog" "keda" "standing")) }}
{{- fail (printf "%s.mode is %q; it must be catalog, keda or standing." $path $mode) }}
{{- end }}
{{- /* `helm upgrade --reuse-values` from chart 0.15 keeps the old values, which have no taskWorkers settings. */}}
{{- if and (ne $mode "catalog") (not (and (hasKey $c "drainTimeout") (hasKey $c "keda"))) }}
{{- fail (printf "%s.mode is %s, but taskWorkers has no drainTimeout or keda settings: the values come from an older chart version, for example after helm upgrade --reuse-values. Upgrade with --reset-then-reuse-values, which adds the defaults of this chart version." $path $mode) }}
{{- end }}
{{- if and (ne $mode "catalog") (or (not (kindIs "slice" $group.queues)) (empty $group.queues)) }}
{{- fail (printf "%s.queues must list at least one task queue, such as [expire_snapshots, remove_orphan_files]." $path) }}
{{- end }}
{{- range $queue := (kindIs "slice" $group.queues | ternary $group.queues list) }}
{{- if eq (toString $queue) "optimize" }}
{{- fail (printf "%s.queues: optimize cannot be in a group. Optimize workers need size classes and a spill disk: use optimizeWorkers." $path) }}
{{- end }}
{{- if hasKey $catalogOnly (toString $queue) }}
{{- fail (printf "%s.queues: %s cannot be in a group in this chart version. The catalog Pods run it: set %s in catalog.config." $path $queue (get $catalogOnly $queue).variable) }}
{{- end }}
{{- if not (hasKey $queues (toString $queue)) }}
{{- fail (printf "%s.queues: this chart version does not know the task queue %q. It knows %s. For a queue of a newer Lakekeeper version, upgrade the chart." $path (toString $queue) (join ", " $queueNames)) }}
{{- end }}
{{- end }}
{{- if ne $mode "catalog" }}
{{- $keda = or $keda (eq $mode "keda") }}
{{- range $queue := $group.queues }}
{{- $info := get $queues $queue }}
{{- if and (eq $info.edition "plus") (ne $root.Values.lakekeeper.edition "plus") }}
{{- fail (printf "%s.queues: %s is a task queue of Lakekeeper Plus. Set lakekeeper.edition to plus, or set %s.mode to catalog." $path $queue $path) }}
{{- end }}
{{- if hasKey $movedBy $queue }}
{{- fail (printf "taskWorkers.groups: %s is in the groups %s and %s, which both run worker Pods. Remove it from the queues of one of them." $queue (get $movedBy $queue) $name) }}
{{- end }}
{{- $_ := set $movedBy $queue $name }}
{{- include "lakekeeper.workers.validateCatalogCount" (dict "root" $root "setting" (printf "%s (mode %s)" $path $mode) "tasks" (printf "%s tasks" $queue) "variable" $info.variable) }}
{{- end }}
{{- $jobName := include "lakekeeper.taskWorkers.name" (dict "root" $root "name" $name) }}
{{- if gt (len $jobName) 57 }}
{{- fail (printf "%s: the name %q of its ScaledJob or Deployment has %d characters; at most 57 are allowed in both modes, because KEDA adds 6 characters to name each Job. Use a shorter group name, fullnameOverride or release name." $path $jobName (len $jobName)) }}
{{- end }}
{{- /* No leading zero: `int` reads "010" as octal. */}}
{{- if not (regexMatch "^[1-9][0-9]*$" (include "lakekeeper.taskWorkers.concurrency" $group)) }}
{{- fail (printf "%s.concurrencyPerQueue must be a whole number of at least 1." $path) }}
{{- end }}
{{- include "lakekeeper.taskWorkers.knownKeys" (dict "values" $group.resources "path" (printf "%s.resources" $path) "keys" (list "cpu" "memory")) }}
{{- if not (and $group.resources $group.resources.cpu $group.resources.memory) }}
{{- fail (printf "%s needs resources.cpu and resources.memory, such as {cpu: \"1\", memory: 4Gi}. The memory must hold concurrencyPerQueue tasks of each of its queues at the same time." $path) }}
{{- end }}
{{- if not (regexMatch "^[1-9][0-9]*m?$" (toString $group.resources.cpu)) }}
{{- fail (printf "%s.resources.cpu is %q; it must be a whole number of CPUs, such as 1, or millicores, such as 500m." $path (toString $group.resources.cpu)) }}
{{- end }}
{{- if has (include "lakekeeper.workers.quantityBytes" $group.resources.memory) (list "" "0") }}
{{- fail (printf "%s.resources.memory is %q; it must be a whole number above 0 with an optional suffix, such as 4Gi." $path (include "lakekeeper.workers.quantityText" $group.resources.memory)) }}
{{- end }}
{{- include "lakekeeper.taskWorkers.knownKeys" (dict "values" $group.keda "path" (printf "%s.keda" $path) "keys" (list "maxJobs")) }}
{{- include "lakekeeper.taskWorkers.knownKeys" (dict "values" $group.standing "path" (printf "%s.standing" $path) "keys" (list "replicas")) }}
{{- if eq $mode "keda" }}
{{- if not (regexMatch "^[1-9][0-9]*$" (toString ($group.keda | default dict).maxJobs)) }}
{{- fail (printf "%s.keda.maxJobs must be a whole number of at least 1." $path) }}
{{- end }}
{{- else }}
{{- if not (regexMatch "^[1-9][0-9]*$" (toString ($group.standing | default dict).replicas)) }}
{{- fail (printf "%s.standing.replicas must be a whole number of at least 1." $path) }}
{{- end }}
{{- end }}
{{- $reserved := include "lakekeeper.workers.reservedEnv" $root | splitList " " }}
{{- range $group.extraEnv }}
{{- if has .name $reserved }}
{{- fail (printf "%s.extraEnv: the chart sets %s for task workers; remove it." $path .name) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- if $movedBy }}
{{- include "lakekeeper.workers.validateSettings" (dict "root" $root "key" "taskWorkers" "noun" "task workers" "keda" $keda "reservedEnv" "lakekeeper.workers.reservedEnv") }}
{{- end }}
{{- end }}

{{/*
`env` entries of the catalog Pods: a worker count of 0 for each queue that worker Pods run. A name that
catalog.extraEnv sets is left out, so that it appears once; the validation allows only 0 there.
*/}}
{{- define "lakekeeper.taskWorkers.catalogEnv" }}
{{- $extraEnv := list }}
{{- range .Values.catalog.extraEnv }}
{{- $extraEnv = append $extraEnv .name }}
{{- end }}
{{- $variables := dict }}
{{- range include "lakekeeper.workers.queues" . | fromYamlArray }}
{{- $_ := set $variables .name .variable }}
{{- end }}
{{- range include "lakekeeper.taskWorkers.workerGroups" . | fromJsonArray }}
{{- range .group.queues }}
{{- $variable := get $variables . }}
{{- if not (has $variable $extraEnv) }}
- name: {{ $variable }}
  value: "0"
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
The Pod template of the workers of a group, shared by its ScaledJob and its Deployment. Context: dict with "root",
"name", "group" and "job" (true for the Pods of a KEDA Job, false for the Pods of a Deployment).
*/}}
{{- define "lakekeeper.taskWorkers.podTemplate" }}
{{- $root := .root }}
{{- $c := $root.Values.taskWorkers | default dict }}
{{- $group := .group }}
{{- $counts := dict }}
{{- range $group.queues }}
{{- $_ := set $counts . (int64 (include "lakekeeper.taskWorkers.concurrency" $group)) }}
{{- end }}
{{- $env := dict "Values" $root.Values "Release" $root.Release "Chart" $root.Chart "job" .job "values" $c "counts" $counts "readPoolConnections" (include "lakekeeper.taskWorkers.readPoolConnections" $group) "writePoolConnections" (include "lakekeeper.taskWorkers.writePoolConnections" $group) "reservedEnv" "lakekeeper.workers.reservedEnv" "classExtraEnv" $group.extraEnv }}
{{- include "lakekeeper.workers.podTemplate" (dict
  "root" $root
  "values" $c
  "job" .job
  "component" "task-worker"
  "labels" (printf "lakekeeper.io/task-group: %s" (.name | quote))
  "modeLabel" "lakekeeper.io/task-worker-mode"
  "env" $env
  "cpu" (include "lakekeeper.taskWorkers.cpu" $group.resources.cpu)
  "memory" (include "lakekeeper.workers.canonicalMemory" $group.resources.memory)
  "nodeSelector" (hasKey $group "nodeSelector" | ternary $group.nodeSelector $c.nodeSelector)
  "tolerations" (hasKey $group "tolerations" | ternary $group.tolerations $c.tolerations)
  "affinity" (hasKey $group "affinity" | ternary $group.affinity $c.affinity)
  "securityContext" $root.Values.catalog.podSecurityContext) }}
{{- end }}
