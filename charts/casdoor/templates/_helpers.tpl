{{- define "casdoor.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* <release>-<chart>, or the release name when it already has the chart's name. */}}
{{- define "casdoor.fullname" -}}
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

{{- define "casdoor.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{ include "casdoor.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "casdoor.selectorLabels" -}}
app.kubernetes.io/name: {{ include "casdoor.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* A digest wins over the tag, so a pinned image cannot drift. */}}
{{- define "casdoor.image" -}}
{{- $repo := printf "%s/%s" (list .Values.registryFQDN .Values.image.registry | compact | join "/") .Values.image.repository -}}
{{- if .Values.image.digest -}}
{{ $repo }}@{{ .Values.image.digest }}
{{- else -}}
{{ $repo }}:{{ .Values.image.tag | default .Chart.AppVersion }}
{{- end -}}
{{- end }}

{{- define "casdoor.initImage" -}}
{{- $img := .Values.initContainer.image -}}
{{- $repo := printf "%s/%s" (list .Values.registryFQDN $img.registry | compact | join "/") $img.repository -}}
{{- if $img.digest -}}
{{ $repo }}@{{ $img.digest }}
{{- else -}}
{{ $repo }}:{{ $img.tag }}
{{- end -}}
{{- end }}

{{- define "casdoor.imagePullSecrets" -}}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
{{- range . }}
- name: {{ . }}
{{- end }}
{{- end }}
{{- end }}

{{/* https://<global.platform.host>[:<global.platform.httpsPort>]: where platform-ui serves the branding assets. */}}
{{- define "casdoor.platformUrl" -}}
{{- $g := (default dict .Values.global).platform | default dict -}}
{{- $port := int (default 443 $g.httpsPort) -}}
{{- printf "https://%s%s" (default (required "global.platform.host is required" $g.host) $g.consoleHost) (ternary "" (printf ":%d" $port) (eq $port 443)) -}}
{{- end }}

{{/* https://casdoor.<global.platform.host>[:<global.platform.httpsPort>] */}}
{{- define "casdoor.publicUrl" -}}
{{- if .Values.publicUrl -}}
{{- .Values.publicUrl -}}
{{- else -}}
{{- $g := (default dict .Values.global).platform | default dict -}}
{{- $port := int (default 443 $g.httpsPort) -}}
{{- printf "https://casdoor.%s%s" (required "global.platform.host (or publicUrl) is required" $g.host) (ternary "" (printf ":%d" $port) (eq $port 443)) -}}
{{- end -}}
{{- end }}

{{/*
Returns whether the OpenShift distribution is used. Not named distro.openshift: ace, the parent chart, defines that.
*/}}
{{- define "casdoor.openshift" -}}
{{- or (.Capabilities.APIVersions.Has "project.openshift.io/v1/Project") .Values.distro.openshift (dig "distro" "openshift" false (.Values.global | default dict)) -}}
{{- end }}
