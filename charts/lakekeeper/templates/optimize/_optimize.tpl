{{/*
Name of the ScaledJob or Deployment of a size class. Context: dict with "root" and "className".
KEDA names each Job `<ScaledJob name>-<5 random characters>`, so the ScaledJob name keeps 6 characters free
of the 63 a Job name may have.
*/}}
{{- define "lakekeeper.optimize.name" -}}
{{- printf "%s-optimize-%s" (include "iceberg-catalog.fullname" .root) .className -}}
{{- end }}

{{/*
optimizeWorkers.mode. `helm upgrade --reuse-values` from chart 0.14 keeps the old values, which have no
optimizeWorkers.mode: they ran KEDA workers.
*/}}
{{- define "lakekeeper.optimize.mode" -}}
{{- .Values.optimizeWorkers.mode | default "keda" -}}
{{- end }}

{{/*
The whole CPUs of a size class, from `resources.cpu` such as `2`, "2" or `2000m`.
*/}}
{{- define "lakekeeper.optimize.cpus" -}}
{{- int64 (float64 (trimSuffix "000m" (toString .resources.cpu))) -}}
{{- end }}

{{/*
The spill disk of a size class: `optimizeWorkers.spill` with the class `spill` merged over it, the class wins.
Context: dict with "root" and "class". JSON with "type", "storageClassName", "size" (a quantity) and "bytes".
*/}}
{{- define "lakekeeper.optimize.spill" -}}
{{- $spill := deepCopy (.root.Values.optimizeWorkers.spill | default dict) }}
{{- range $key, $value := (.class.spill | default dict) }}
{{- if and (kindIs "map" $value) (kindIs "map" (get $spill $key)) }}
{{- range $innerKey, $innerValue := $value }}
{{- $_ := set (get $spill $key) $innerKey $innerValue }}
{{- end }}
{{- else }}
{{- $_ := set $spill $key $value }}
{{- end }}
{{- end }}
{{- $quantity := $spill.sizePerCpu }}
{{- $bytes := mul (include "lakekeeper.workers.quantityBytes" $spill.sizePerCpu) (include "lakekeeper.optimize.cpus" .class) }}
{{- if $spill.size }}
{{- $quantity = $spill.size }}
{{- $bytes = include "lakekeeper.workers.quantityBytes" $spill.size }}
{{- end }}
{{- $size := include "lakekeeper.workers.canonicalQuantity" (dict "bytes" $bytes "binary" (regexMatch "i$" (toString $quantity))) }}
{{- toJson (dict "type" $spill.type "storageClassName" (($spill.pvc | default dict).storageClassName | default "") "size" $size "bytes" (int64 $bytes)) -}}
{{- end }}

{{/*
The smallest `activeDeadlineSeconds` of a worker Job. After maxLifetime a worker waits for its run, which stops at the
run limit of 3600 seconds; 600 seconds more cover the start of the Pod.
*/}}
{{- define "lakekeeper.optimize.minActiveDeadlineSeconds" -}}
{{- add (int64 (include "lakekeeper.workers.seconds" (dict "key" "optimizeWorkers.keda.maxLifetime" "value" (toString .Values.optimizeWorkers.keda.maxLifetime) "positive" true))) 3600 600 -}}
{{- end }}

{{/*
`activeDeadlineSeconds` of a worker Job: the value of optimizeWorkers.keda, or the smallest one when it is empty.
*/}}
{{- define "lakekeeper.optimize.activeDeadlineSeconds" -}}
{{- int64 (.Values.optimizeWorkers.keda.activeDeadlineSeconds | default (include "lakekeeper.optimize.minActiveDeadlineSeconds" .)) -}}
{{- end }}

{{/*
The `env` names the chart sets for optimize workers, separated by spaces.
*/}}
{{- define "lakekeeper.optimize.reservedEnv" -}}
{{ include "lakekeeper.workers.reservedEnv" . }} LAKEKEEPER__OPTIMIZE__AVAILABLE LAKEKEEPER__OPTIMIZE__SIZE_CLASSES LAKEKEEPER__OPTIMIZE__SIZE_CLASS LAKEKEEPER__OPTIMIZE__SPILL_DISK_LIMIT_BYTES TMPDIR
{{- end }}

{{/*
Checks the optimizeWorkers values; fails the render with a message that names the setting.
*/}}
{{- define "lakekeeper.optimize.validate" -}}
{{- if .Values.optimizeWorkers.enabled }}
{{- if ne .Values.lakekeeper.edition "plus" }}
{{- fail "optimizeWorkers.enabled requires lakekeeper.edition \"plus\": optimize workers are part of Lakekeeper Plus." }}
{{- end }}
{{- $mode := include "lakekeeper.optimize.mode" . }}
{{- if not (has $mode (list "keda" "standing")) }}
{{- fail (printf "optimizeWorkers.mode is %q; it must be keda or standing." $mode) }}
{{- end }}
{{- include "lakekeeper.workers.validateSettings" (dict "root" . "key" "optimizeWorkers" "noun" "optimize workers" "keda" (eq $mode "keda") "reservedEnv" "lakekeeper.optimize.reservedEnv") }}
{{- include "lakekeeper.workers.validateCatalogCount" (dict "root" . "setting" "optimizeWorkers.enabled" "tasks" "optimize tasks" "variable" "LAKEKEEPER__TASK_OPTIMIZE_WORKERS") }}
{{- if hasKey (.Values.optimizeWorkers.standing | default dict) "replicas" }}
{{- fail "optimizeWorkers.standing.replicas is not a setting: set standing.replicas in each entry of optimizeWorkers.sizeClasses." }}
{{- end }}
{{- if empty .Values.optimizeWorkers.sizeClasses }}
{{- fail "optimizeWorkers.enabled requires at least one entry in optimizeWorkers.sizeClasses." }}
{{- end }}
{{- $seen := list }}
{{- $classOfCpus := dict }}
{{- $lowest := dict }}
{{- $highest := dict }}
{{- range $class := .Values.optimizeWorkers.sizeClasses }}
{{- $name := toString $class.name }}
{{- /* Lakekeeper reads a worker's class name from its environment, where 16 is a number and true a boolean. */ -}}
{{- if or (not (regexMatch "^[a-z]([a-z0-9-]*[a-z0-9])?$" $name)) (has $name (list "true" "false")) }}
{{- fail (printf "optimizeWorkers.sizeClasses: the class name %q must start with a lower case letter, contain only lower case letters, digits and hyphens, not end with a hyphen, and not be true or false." $name) }}
{{- end }}
{{- $jobName := include "lakekeeper.optimize.name" (dict "root" $ "className" $name) }}
{{- if gt (len $jobName) 57 }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: the name %q of its ScaledJob or Deployment has %d characters; at most 57 are allowed, because KEDA adds 6 characters to name each Job. Use a shorter class name, fullnameOverride or release name." $name $jobName (len $jobName)) }}
{{- end }}
{{- if has $name $seen }}
{{- fail (printf "optimizeWorkers.sizeClasses: the class name %q appears more than once." $name) }}
{{- end }}
{{- $seen = append $seen $name }}
{{- if not (and $class.resources $class.resources.cpu $class.resources.memory) }}
{{- fail (printf "optimizeWorkers.sizeClasses %s needs resources.cpu and resources.memory." $name) }}
{{- end }}
{{- /* The CPU limit sets the threads of a worker, which uses whole cores: a limit of 1.5 CPUs gives 1 thread. */ -}}
{{- if not (regexMatch `^[1-9][0-9]*(\.0+|000m)?$` (toString $class.resources.cpu)) }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: resources.cpu is %q; it must be a whole number of CPUs, such as 1, 2 or 4. The chart sets it as the CPU limit of the worker, and a worker uses only whole CPUs." $name (toString $class.resources.cpu)) }}
{{- end }}
{{- $cpus := float64 (include "lakekeeper.optimize.cpus" $class) }}
{{- $cpusKey := toString (int64 $cpus) }}
{{- if hasKey $classOfCpus $cpusKey }}
{{- fail (printf "optimizeWorkers.sizeClasses: %s and %s both have %s CPUs. Every class must have a different number of CPUs: a class takes the tasks larger than the next smaller class, up to its own CPUs." (get $classOfCpus $cpusKey) $name $cpusKey) }}
{{- end }}
{{- $_ := set $classOfCpus $cpusKey $name }}
{{- $classSpill := $class.spill | default dict }}
{{- range $key, $value := $classSpill }}
{{- if not (has $key (list "type" "size" "pvc")) }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: spill.%s is not a known key; the keys are type, size and pvc." $name $key) }}
{{- end }}
{{- end }}
{{- range $key, $value := ($classSpill.pvc | default dict) }}
{{- if ne $key "storageClassName" }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: spill.pvc.%s is not a known key; the only key is storageClassName." $name $key) }}
{{- end }}
{{- end }}
{{- if and (hasKey $classSpill "type") (not (has (toString $classSpill.type) (list "local" "pvc"))) }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: spill.type is %q; it must be local or pvc." $name (toString $classSpill.type)) }}
{{- end }}
{{- if and $classSpill.size (lt (int64 (include "lakekeeper.workers.quantityBytes" $classSpill.size | default 0)) 1073741824) }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: spill.size is %q; it must be a whole number with an optional suffix and at least 1Gi, such as 20Gi." $name (include "lakekeeper.workers.quantityText" $classSpill.size)) }}
{{- end }}
{{- $bytes := include "lakekeeper.workers.quantityBytes" $class.resources.memory }}
{{- if eq $bytes "0" }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: resources.memory is %q; it must be above 0, such as 8Gi." $name (toString $class.resources.memory)) }}
{{- end }}
{{- if not $bytes }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: resources.memory is %q; it must be a whole number with an optional suffix, such as 8Gi." $name (toString $class.resources.memory)) }}
{{- end }}
{{- $ratio := dict "name" $name "memory" (toString $class.resources.memory) "cpu" (toString $class.resources.cpu) "value" (divf (float64 $bytes) $cpus) }}
{{- if or (empty $lowest) (lt $ratio.value $lowest.value) }}
{{- $lowest = $ratio }}
{{- end }}
{{- if or (empty $highest) (gt $ratio.value $highest.value) }}
{{- $highest = $ratio }}
{{- end }}
{{- if eq $mode "keda" }}
{{- $maxJobs := ($class.keda | default dict).maxJobs }}
{{- /* No leading zero: `int` reads "010" as octal. */}}
{{- if not (regexMatch "^[1-9][0-9]*$" (toString $maxJobs)) }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: keda.maxJobs must be a whole number of at least 1." $name) }}
{{- end }}
{{- else }}
{{- $replicas := ($class.standing | default dict).replicas }}
{{- if not (regexMatch "^[1-9][0-9]*$" (toString $replicas)) }}
{{- fail (printf "optimizeWorkers.sizeClasses %s: standing.replicas must be a whole number of at least 1." $name) }}
{{- end }}
{{- end }}
{{- end }}
{{- /* Lakekeeper refuses to start when the memory per CPU of two classes differs by more than 1 %. */ -}}
{{- if gt (divf (subf $highest.value $lowest.value) $lowest.value) 0.01 }}
{{- fail (printf "optimizeWorkers.sizeClasses: %s has %.2f GiB memory per CPU (memory %s, cpu %s) and %s has %.2f GiB (memory %s, cpu %s). Every class must have the same memory per CPU; Lakekeeper refuses classes that differ by more than 1 %%." $highest.name (divf $highest.value 1073741824) $highest.memory $highest.cpu $lowest.name (divf $lowest.value 1073741824) $lowest.memory $lowest.cpu) }}
{{- end }}
{{- $spill := .Values.optimizeWorkers.spill | default dict }}
{{- /* The chart has no values schema: without these checks, a misspelled key would be ignored. */ -}}
{{- range $key, $value := $spill }}
{{- if not (has $key (list "type" "sizePerCpu" "pvc")) }}
{{- fail (printf "optimizeWorkers.spill.%s is not a known key; the keys are type, sizePerCpu and pvc." $key) }}
{{- end }}
{{- end }}
{{- range $key, $value := ($spill.pvc | default dict) }}
{{- if ne $key "storageClassName" }}
{{- fail (printf "optimizeWorkers.spill.pvc.%s is not a known key; the only key is storageClassName." $key) }}
{{- end }}
{{- end }}
{{- if not (has (toString $spill.type) (list "local" "pvc")) }}
{{- fail (printf "optimizeWorkers.spill.type is %q; it must be local or pvc." (toString $spill.type)) }}
{{- end }}
{{- if lt (int64 (include "lakekeeper.workers.quantityBytes" $spill.sizePerCpu | default 0)) 1073741824 }}
{{- fail (printf "optimizeWorkers.spill.sizePerCpu is %q; it must be a whole number with an optional suffix and at least 1Gi, such as 4Gi." (include "lakekeeper.workers.quantityText" $spill.sizePerCpu)) }}
{{- end }}
{{- if eq $mode "keda" }}
{{- $minDeadline := int64 (include "lakekeeper.optimize.minActiveDeadlineSeconds" .) }}
{{- if lt (int64 (include "lakekeeper.optimize.activeDeadlineSeconds" .)) $minDeadline }}
{{- fail (printf "optimizeWorkers.keda.activeDeadlineSeconds is %v; with keda.maxLifetime %s it must be at least %d: maxLifetime, the run limit of 3600 seconds and 600 seconds to start. A smaller value can stop a Job in the middle of a run. Leave it empty to use this minimum." .Values.optimizeWorkers.keda.activeDeadlineSeconds (toString .Values.optimizeWorkers.keda.maxLifetime) $minDeadline) }}
{{- end }}
{{- end }}
{{- $reserved := include "lakekeeper.optimize.reservedEnv" . | splitList " " }}
{{- range $class := .Values.optimizeWorkers.sizeClasses }}
{{- range $class.extraEnv }}
{{- if has .name $reserved }}
{{- fail (printf "optimizeWorkers.sizeClasses %s extraEnv: the chart sets %s for optimize workers; remove it." (toString $class.name) .name) }}
{{- end }}
{{- end }}
{{- end }}
{{- /* The chart's entry overrides catalog.config, which reaches the Pods through envFrom. */ -}}
{{- $available := "LAKEKEEPER__OPTIMIZE__AVAILABLE" }}
{{- if and (hasKey .Values.catalog.config $available) (ne (lower (toString (index .Values.catalog.config $available))) "true") }}
{{- fail (printf "optimizeWorkers.enabled sets %s to true on the catalog and the workers: remove %s=%v from catalog.config, or set optimizeWorkers.enabled to false." $available $available (index .Values.catalog.config $available)) }}
{{- end }}
{{- /* In catalog.extraEnv a name of sharedEnv would be a second entry of the name in the catalog's `env`. */ -}}
{{- range .Values.catalog.extraEnv }}
{{- if has .name (list $available "LAKEKEEPER__OPTIMIZE__SIZE_CLASSES") }}
{{- fail (printf "optimizeWorkers.enabled sets %s on the catalog and the workers: remove %s from catalog.extraEnv, or set optimizeWorkers.enabled to false." .name .name) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
The size classes as the JSON of `LAKEKEEPER__OPTIMIZE__SIZE_CLASSES`. Catalog and workers get the same text.
*/}}
{{- define "lakekeeper.optimize.sizeClassesJson" -}}
{{- $classes := dict }}
{{- range $class := .Values.optimizeWorkers.sizeClasses }}
{{- $_ := set $classes (toString $class.name) (dict "cpu" (include "lakekeeper.workers.quantityText" $class.resources.cpu) "memory" (include "lakekeeper.workers.quantityText" $class.resources.memory)) }}
{{- end }}
{{- toJson $classes -}}
{{- end }}

{{/*
`env` entries of the catalog Pods and of every worker Job: optimize is available, and the size classes.
*/}}
{{- define "lakekeeper.optimize.sharedEnv" }}
- name: LAKEKEEPER__OPTIMIZE__AVAILABLE
  value: "true"
- name: LAKEKEEPER__OPTIMIZE__SIZE_CLASSES
  value: {{ include "lakekeeper.optimize.sizeClassesJson" . | quote }}
{{- end }}

{{/*
The `env` entries only optimize workers get: optimize is available, the size classes, the class of the worker, its
spill limit and its temporary directory. Context: see "lakekeeper.workers.envEntries", with "className" and
"spillBytes".
*/}}
{{- define "lakekeeper.optimize.ownEnv" }}
{{- include "lakekeeper.optimize.sharedEnv" . }}
- name: LAKEKEEPER__OPTIMIZE__SIZE_CLASS
  value: {{ .className | quote }}
{{- /* At the size of the volume the kubelet evicts the Pod (`local`) or writes fail (`pvc`): stay 10 % below it. */}}
- name: LAKEKEEPER__OPTIMIZE__SPILL_DISK_LIMIT_BYTES
  value: {{ div (mul (int64 .spillBytes) 9) 10 | toString | quote }}
- name: TMPDIR
  value: /tmp
{{- end }}

{{/*
The spill volume of a size class, as the first entry of the Pod's `volumes`. Context: dict with "root", "className"
and "spill" (see "lakekeeper.optimize.spill").
*/}}
{{- define "lakekeeper.optimize.spillVolume" }}
- name: spill
  {{- if eq .spill.type "pvc" }}
  ephemeral:
    volumeClaimTemplate:
      metadata:
        labels:
          {{- include "iceberg-catalog.labels" .root | nindent 10 }}
          app.kubernetes.io/component: optimize-worker
          lakekeeper.io/size-class: {{ .className | quote }}
      spec:
        accessModes:
          - ReadWriteOnce
        {{- with .spill.storageClassName }}
        storageClassName: {{ . | quote }}
        {{- end }}
        resources:
          requests:
            storage: {{ .spill.size | quote }}
  {{- else }}
  emptyDir:
    sizeLimit: {{ .spill.size | quote }}
  {{- end }}
{{- end }}

{{/*
The Pod template of the workers of a size class, shared by its ScaledJob and its Deployment. Context: dict with
"root", "class" and "job" (true for the Pods of a KEDA Job, false for the Pods of a Deployment).
*/}}
{{- define "lakekeeper.optimize.podTemplate" }}
{{- $root := .root }}
{{- $class := .class }}
{{- $c := $root.Values.optimizeWorkers }}
{{- $name := toString $class.name }}
{{- $spill := include "lakekeeper.optimize.spill" (dict "root" $root "class" $class) | fromJson }}
{{- $env := dict "Values" $root.Values "Release" $root.Release "Chart" $root.Chart "job" .job "values" $c "counts" (dict "optimize" 1) "readPoolConnections" $c.databasePoolConnections "writePoolConnections" $c.databasePoolConnections "ownEnv" "lakekeeper.optimize.ownEnv" "reservedEnv" "lakekeeper.optimize.reservedEnv" "className" $name "classExtraEnv" $class.extraEnv "spillBytes" $spill.bytes }}
{{- $securityContext := deepCopy ($root.Values.catalog.podSecurityContext | default dict) }}
{{- /* A new volume belongs to root, and the worker does not run as root. */}}
{{- if and (eq $spill.type "pvc") (not (hasKey $securityContext "fsGroup")) }}
{{- $_ := set $securityContext "fsGroup" (int64 $root.Values.catalog.image.gid) }}
{{- end }}
{{- /* The spill volume is /tmp of the worker: a /tmp mount of the catalog would be a second one. */}}
{{- include "lakekeeper.workers.podTemplate" (dict
  "root" $root
  "values" $c
  "job" .job
  "component" "optimize-worker"
  "labels" (printf "lakekeeper.io/size-class: %s" ($name | quote))
  "modeLabel" "lakekeeper.io/optimize-mode"
  "env" $env
  "cpu" (include "lakekeeper.optimize.cpus" $class)
  "memory" (include "lakekeeper.workers.canonicalMemory" $class.resources.memory)
  "ephemeralStorage" (eq $spill.type "local" | ternary $spill.size "")
  "nodeSelector" (hasKey $class "nodeSelector" | ternary $class.nodeSelector $c.nodeSelector)
  "tolerations" (hasKey $class "tolerations" | ternary $class.tolerations $c.tolerations)
  "affinity" (hasKey $class "affinity" | ternary $class.affinity $c.affinity)
  "securityContext" $securityContext
  "volumes" (include "lakekeeper.optimize.spillVolume" (dict "root" $root "className" $name "spill" $spill) | trim)
  "volumeMounts" "- name: spill\n  mountPath: /tmp"
  "skipMountPath" "/tmp") }}
{{- end }}
