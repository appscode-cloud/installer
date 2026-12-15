{{- define "trust-console-api.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* <release>-<chart>, or the release name when it already has the chart's name. */}}
{{- define "trust-console-api.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "trust-console-api.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{ include "trust-console-api.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "trust-console-api.selectorLabels" -}}
app.kubernetes.io/name: {{ include "trust-console-api.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* A digest wins over the tag, so a pinned image cannot drift. */}}
{{- define "trust-console-api.image" -}}
{{- $repo := printf "%s/%s" (list .Values.registryFQDN .Values.image.registry | compact | join "/") .Values.image.repository -}}
{{- if .Values.image.digest -}}
{{ $repo }}@{{ .Values.image.digest }}
{{- else -}}
{{ $repo }}:{{ .Values.image.tag | default .Chart.AppVersion }}
{{- end -}}
{{- end }}

{{- define "trust-console-api.imagePullSecrets" -}}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
{{- range . }}
- name: {{ . }}
{{- end }}
{{- end }}
{{- end }}

{{- define "trust-console-api.serviceAccountName" -}}
{{- default (include "trust-console-api.fullname" .) .Values.serviceAccount.name }}
{{- end }}

{{/* https://<global.platform.host>[:<global.platform.httpsPort>] */}}
{{- define "trust-console-api.baseUrl" -}}
{{- $g := (default dict .Values.global).platform | default dict -}}
{{- $port := int (default 443 $g.httpsPort) -}}
{{- printf "https://%s%s" (required "global.platform.host (or publicUrl) is required" $g.host) (ternary "" (printf ":%d" $port) (eq $port 443)) -}}
{{- end }}

{{/* The Secret the umbrella chart makes for the credentials: global.credentials.secretName or <release>-credentials. */}}
{{- define "trust-console-api.credentialsSecret" -}}
{{- $g := (default dict .Values.global).credentials | default dict -}}
{{- default (printf "%s-credentials" .Release.Name) $g.secretName -}}
{{- end }}

{{/* The address people reach the console at: publicUrl, or https://trust.<global.platform.host>[:<httpsPort>]. */}}
{{- define "trust-console-api.publicUrl" -}}
{{- $g := (default dict .Values.global).platform | default dict -}}
{{- $port := ternary "" (printf ":%d" (int $g.httpsPort)) (or (not $g.httpsPort) (eq (int $g.httpsPort) 443)) -}}
{{- default (printf "https://trust.%s%s" (required "global.platform.host (or publicUrl) is required" $g.host) $port) .Values.publicUrl -}}
{{- end }}

{{/* tpl: dict "value" <string> "root" . ; a parent chart names its own objects in these values. */}}
{{- define "trust-console-api.tpl" -}}
{{- if .value }}{{ tpl (toString .value) .root }}{{ end -}}
{{- end }}
