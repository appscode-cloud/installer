{{- define "patch-console.name" -}}
{{- .Chart.Name -}}
{{- end -}}

{{/*
Resource name prefix. The release name when it already holds the chart name (so release "patch-console" keeps "patch-console-hub"),
otherwise "<release>-<chart>": as a subchart of an umbrella several charts share one release and must not collide. 50 characters
leave room for the "-hub", "-ui-config" and "-migrate" suffixes under the 63 of a DNS label.
*/}}
{{- define "patch-console.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 50 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 50 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 50 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* The origin of the console: the chart's own value, else the umbrella's global one. */}}
{{- define "patch-console.publicUrl" -}}
{{- default (dig "publicUrl" "" (.Values.global | default dict)) .Values.publicUrl | trimSuffix "/" -}}
{{- end -}}

{{/*
The API prefix and the base path, checked: the API lies under the base path, because the session cookie is scoped to the base
path and an API outside it would never receive it. Fails the render otherwise; the hub refuses the same at start.
*/}}
{{- define "patch-console.apiPrefix" -}}
{{- $base := trimSuffix "/" .Values.basePath | default "/" -}}
{{- $api := trimSuffix "/" .Values.apiPrefix -}}
{{- if or (eq $api "") (not (hasPrefix "/" $api)) -}}{{ fail "apiPrefix must be an absolute path such as /patch/api" }}{{- end -}}
{{- if and (ne $base "/") (ne $api $base) (not (hasPrefix (printf "%s/" $base) $api)) -}}
{{ fail (printf "apiPrefix %q must lie under basePath %q: the session cookie is scoped to the base path" $api $base) }}
{{- end -}}
{{- $api -}}
{{- end -}}

{{- define "patch-console.basePath" -}}
{{- trimSuffix "/" .Values.basePath | default "/" -}}
{{- end -}}

{{/* imagePullSecrets of every pod: the umbrella's global list, then the chart's own. */}}
{{- define "patch-console.imagePullSecrets" -}}
{{- $all := concat ((.Values.global | default dict).imagePullSecrets | default list) (.Values.imagePullSecrets | default list) -}}
{{- with $all }}
imagePullSecrets:
{{- range . }}
  - name: {{ if kindIs "string" . }}{{ . }}{{ else }}{{ .name }}{{ end }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "patch-console.labels" -}}
app.kubernetes.io/name: {{ include "patch-console.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "patch-console.selectorLabels" -}}
app.kubernetes.io/name: {{ include "patch-console.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "patch-console.image" -}}
{{- $registry := .root.Values.image.registry -}}
{{- $repo := ternary (printf "%s/%s" $registry .image.repository) .image.repository (ne $registry "") -}}
{{- if .image.digest -}}
{{ $repo }}@{{ .image.digest }}
{{- else -}}
{{ $repo }}:{{ .image.tag }}
{{- end -}}
{{- end -}}

{{/* Name of the Secret holding the IAM root key: the operator's, or the chart-generated dev one. */}}
{{- define "patch-console.iamSecretName" -}}
{{- default (printf "%s-iam" (include "patch-console.fullname" .)) .Values.iam.existingSecret -}}
{{- end -}}

{{/*
Database environment shared by the hub and the migrate job. Preferred: a
Secret holding the whole URL, mounted as a file. Otherwise the discrete
POSTGRES_* variables, the password from a Secret (a plain value is for the
local dev loop only; values.schema.json refuses it when production is true).
*/}}
{{- define "patch-console.databaseEnv" -}}
{{- if .Values.postgres.databaseUrlSecret.name }}
- name: PATCH_CONSOLE_DATABASE_URL_FILE
  value: /var/run/secrets/patch-console/database/url
{{- else }}
- name: POSTGRES_HOST
  value: {{ .Values.postgres.host | quote }}
- name: POSTGRES_PORT
  value: {{ .Values.postgres.port | quote }}
- name: POSTGRES_DATABASE
  value: {{ .Values.postgres.database | quote }}
- name: POSTGRES_USER
  value: {{ .Values.postgres.username | quote }}
- name: POSTGRES_SSLMODE
  value: {{ .Values.postgres.sslmode | quote }}
{{- if .Values.postgres.existingSecret }}
- name: POSTGRES_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ .Values.postgres.existingSecret }}
      key: {{ .Values.postgres.existingSecretPasswordKey }}
{{- else if .Values.postgres.password }}
- name: POSTGRES_PASSWORD
  value: {{ .Values.postgres.password | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "patch-console.databaseVolumeMounts" -}}
{{- if .Values.postgres.databaseUrlSecret.name }}
- name: database-url
  mountPath: /var/run/secrets/patch-console/database
  readOnly: true
{{- end }}
{{- end -}}

{{- define "patch-console.databaseVolumes" -}}
{{- if .Values.postgres.databaseUrlSecret.name }}
- name: database-url
  secret:
    secretName: {{ .Values.postgres.databaseUrlSecret.name }}
    items:
      - key: {{ .Values.postgres.databaseUrlSecret.key }}
        path: url
{{- end }}
{{- end -}}
