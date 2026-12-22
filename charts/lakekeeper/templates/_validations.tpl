{{/* Require that .Values.authz.type is either "allowall" or "openfga" */}}
{{- if not (or (eq .Values.authz.backend "allowall") (eq .Values.authz.backend "openfga")) }}
{{ required "authz.backend must be one of `allowall` or `openfga`. " nil }}
{{- end }}

{{- define "iceberg-catalog.validate.kv2" -}}
{{- $root := . -}}
{{- $kv2 := .Values.secretBackend.kv2 -}}
{{- $method := include "iceberg-catalog.kv2.authMethod" . -}}
{{- if not (or (eq $method "userpass") (eq $method "approle")) -}}
{{- required `secretBackend.kv2.authMethod must be "userpass" or "approle"` nil -}}
{{- end -}}
{{- if eq $method "approle" -}}
{{- if or $kv2.user $kv2.password $kv2.userSecret $kv2.passwordSecret -}}
{{- required "secretBackend.kv2.user, password, userSecret and passwordSecret cannot be set when authMethod is approle" nil -}}
{{- end -}}
{{- if and (empty $kv2.roleId) (empty $kv2.roleIdSecret) (empty (include "iceberg-catalog.kv2.catalogEnvSet" (dict "root" $root "name" "LAKEKEEPER__KV2__ROLE_ID"))) -}}
{{- required "secretBackend.kv2.roleId or secretBackend.kv2.roleIdSecret is required when authMethod is approle" nil -}}
{{- end -}}
{{- if and (empty $kv2.secretId) (empty $kv2.secretIdSecret) (empty (include "iceberg-catalog.kv2.catalogEnvSet" (dict "root" $root "name" "LAKEKEEPER__KV2__SECRET_ID"))) -}}
{{- required "secretBackend.kv2.secretId or secretBackend.kv2.secretIdSecret is required when authMethod is approle" nil -}}
{{- end -}}
{{- if and $kv2.roleIdSecret (include "iceberg-catalog.kv2.secretKeyExplicitlyEmpty" (dict "kv2" $kv2 "name" "roleIdSecretKey")) -}}
{{- required "secretBackend.kv2.roleIdSecretKey must not be empty when secretBackend.kv2.roleIdSecret is set" nil -}}
{{- end -}}
{{- if and $kv2.secretIdSecret (include "iceberg-catalog.kv2.secretKeyExplicitlyEmpty" (dict "kv2" $kv2 "name" "secretIdSecretKey")) -}}
{{- required "secretBackend.kv2.secretIdSecretKey must not be empty when secretBackend.kv2.secretIdSecret is set" nil -}}
{{- end -}}
{{- end -}}
{{- if eq $method "userpass" -}}
{{- if or $kv2.roleId $kv2.secretId $kv2.roleIdSecret $kv2.secretIdSecret -}}
{{- required "secretBackend.kv2.roleId, secretId, roleIdSecret and secretIdSecret cannot be set when authMethod is userpass" nil -}}
{{- end -}}
{{- if and (empty $kv2.user) (empty $kv2.userSecret) (empty (include "iceberg-catalog.kv2.catalogEnvSet" (dict "root" $root "name" "LAKEKEEPER__KV2__USER"))) -}}
{{- required "secretBackend.kv2.user or secretBackend.kv2.userSecret is required when authMethod is userpass" nil -}}
{{- end -}}
{{- if and (empty $kv2.password) (empty $kv2.passwordSecret) (empty (include "iceberg-catalog.kv2.catalogEnvSet" (dict "root" $root "name" "LAKEKEEPER__KV2__PASSWORD"))) -}}
{{- required "secretBackend.kv2.password or secretBackend.kv2.passwordSecret is required when authMethod is userpass" nil -}}
{{- end -}}
{{- if and $kv2.userSecret (include "iceberg-catalog.kv2.secretKeyExplicitlyEmpty" (dict "kv2" $kv2 "name" "userSecretKey")) -}}
{{- required "secretBackend.kv2.userSecretKey must not be empty when secretBackend.kv2.userSecret is set" nil -}}
{{- end -}}
{{- if and $kv2.passwordSecret (include "iceberg-catalog.kv2.secretKeyExplicitlyEmpty" (dict "kv2" $kv2 "name" "passwordSecretKey")) -}}
{{- required "secretBackend.kv2.passwordSecretKey must not be empty when secretBackend.kv2.passwordSecret is set" nil -}}
{{- end -}}
{{- end -}}
{{- end -}}

