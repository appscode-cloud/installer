{{- define "patch-console-agent.name" -}}
{{- .Chart.Name -}}
{{- end -}}

{{/* The release name when it holds the chart name, else "<release>-<chart>"; fullnameOverride wins. */}}
{{- define "patch-console-agent.fullname" -}}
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

{{/* imagePullSecrets of the pod: the umbrella's global list, then the chart's own. */}}
{{- define "patch-console-agent.imagePullSecrets" -}}
{{- $all := concat ((.Values.global | default dict).imagePullSecrets | default list) (.Values.imagePullSecrets | default list) -}}
{{- with $all }}
imagePullSecrets:
{{- range . }}
  - name: {{ if kindIs "string" . }}{{ . }}{{ else }}{{ .name }}{{ end }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "patch-console-agent.labels" -}}
app.kubernetes.io/name: {{ include "patch-console-agent.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/component: agent
{{- end -}}

{{- define "patch-console-agent.selectorLabels" -}}
app.kubernetes.io/name: {{ include "patch-console-agent.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: agent
{{- end -}}

{{- define "patch-console-agent.image" -}}
{{- $repo := ternary (printf "%s/%s" .Values.image.registry .Values.image.repository) .Values.image.repository (ne .Values.image.registry "") -}}
{{- if .Values.image.digest -}}
{{ $repo }}@{{ .Values.image.digest }}
{{- else -}}
{{ $repo }}:{{ .Values.image.tag }}
{{- end -}}
{{- end -}}

{{/* Name of the Secret holding the agent token: the operator's, or the chart's own dev one. */}}
{{- define "patch-console-agent.tokenSecretName" -}}
{{- default (printf "%s-token" (include "patch-console-agent.fullname" .)) .Values.token.existingSecret -}}
{{- end -}}

{{/* True when the agent gets its token by trading an enrollment token. */}}
{{- define "patch-console-agent.enrolling" -}}
{{- if and (not .Values.token.existingSecret) (not .Values.token.value) (or .Values.enrollment.token .Values.enrollment.existingSecret) -}}true{{- end -}}
{{- end -}}

{{- define "patch-console-agent.enrollmentSecretName" -}}
{{- default (printf "%s-enrollment" (include "patch-console-agent.fullname" .)) .Values.enrollment.existingSecret -}}
{{- end -}}

{{/*
Returns whether the OpenShift distribution is used
*/}}
{{- define "distro.openshift" -}}
{{- or (.Capabilities.APIVersions.Has "project.openshift.io/v1/Project") .Values.distro.openshift -}}
{{- end }}
