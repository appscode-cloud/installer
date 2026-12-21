{{- define "trust-console.name" -}}
{{- .Chart.Name -}}
{{- end -}}

{{- define "trust-console.fullname" -}}
{{- .Release.Name -}}
{{- end -}}

{{- define "trust-console.labels" -}}
app.kubernetes.io/name: {{ include "trust-console.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "trust-console.selectorLabels" -}}
app.kubernetes.io/name: {{ include "trust-console.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "trust-console.image" -}}
{{- $registry := .root.Values.image.registry -}}
{{- if $registry -}}
{{ $registry }}/{{ .image.repository }}:{{ .image.tag }}
{{- else -}}
{{ .image.repository }}:{{ .image.tag }}
{{- end -}}
{{- end -}}

{{/*
Environment shared by every binary that will eventually reach the record
store, the fabric, the workflow engine, authorization or object storage.
Increment 0 wires these through unused; the hub and collector do not yet
read them, but later increments must not need a chart change to start
consuming them.
*/}}
{{- define "trust-console.sharedEnv" -}}
- name: POSTGRES_HOST
  value: {{ .Values.postgres.host | quote }}
- name: POSTGRES_PORT
  value: {{ .Values.postgres.port | quote }}
- name: POSTGRES_DATABASE
  value: {{ .Values.postgres.database | quote }}
- name: POSTGRES_USER
  value: {{ .Values.postgres.username | quote }}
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
- name: NATS_URL
  value: {{ .Values.nats.url | quote }}
- name: CADENCE_HOST_PORT
  value: {{ .Values.cadence.hostPort | quote }}
- name: CADENCE_DOMAIN
  value: {{ .Values.cadence.domain | quote }}
- name: OPENFGA_API_URL
  value: {{ .Values.openfga.apiUrl | quote }}
- name: OPENFGA_STORE_ID
  value: {{ .Values.openfga.storeId | quote }}
- name: EVIDENCE_BUCKET_URL
  value: {{ .Values.objectStorage.evidenceBucketUrl | quote }}
- name: METRICS_ADDR
  value: {{ if .Values.telemetry.metricsPort }}{{ printf ":%v" .Values.telemetry.metricsPort | quote }}{{ else }}""{{ end }}
- name: OTEL_TRACES_SAMPLER_ARG
  value: {{ .Values.telemetry.tracesSamplerArg | quote }}
{{- if .Values.telemetry.enabled }}
- name: OTEL_EXPORTER_OTLP_ENDPOINT
  value: {{ .Values.telemetry.otlpEndpoint | quote }}
{{- if .Values.telemetry.resourceAttributes }}
- name: OTEL_RESOURCE_ATTRIBUTES
  value: {{ .Values.telemetry.resourceAttributes | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Authentication and session environment for the hub (design/authn-authz-
design.md): Casdoor as the relying party target, Valkey for sessions and
login rate limiting, cookie flags, the bootstrap admin list. Secrets come
from existingSecret in production and from a plain value only for local
development, the same rule postgres.password already follows.
*/}}
{{- define "trust-console.authEnv" -}}
{{- $a := .Values.auth -}}
- name: CONSOLE_BASE_URL
  value: {{ $a.consoleBaseUrl | quote }}
- name: CASDOOR_ENDPOINT
  value: {{ $a.casdoor.endpoint | quote }}
- name: CASDOOR_PUBLIC_URL
  value: {{ $a.casdoor.publicUrl | quote }}
- name: CASDOOR_ISSUERS
  value: {{ $a.casdoor.issuers | quote }}
- name: CASDOOR_ORGANIZATION
  value: {{ $a.casdoor.organization | quote }}
- name: CASDOOR_APPLICATION
  value: {{ $a.casdoor.application | quote }}
- name: CASDOOR_CLIENT_ID
  value: {{ $a.casdoor.clientId | quote }}
{{- if $a.casdoor.existingSecret }}
- name: CASDOOR_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $a.casdoor.existingSecret }}
      key: {{ $a.casdoor.existingSecretClientSecretKey }}
{{- else if $a.casdoor.clientSecret }}
- name: CASDOOR_CLIENT_SECRET
  value: {{ $a.casdoor.clientSecret | quote }}
{{- end }}
{{- if $a.casdoor.certificate }}
- name: CASDOOR_CERTIFICATE
  value: {{ $a.casdoor.certificate | quote }}
{{- end }}
- name: IAM_CSRF_KEY
{{- if $a.iam.existingSecret }}
  valueFrom:
    secretKeyRef:
      name: {{ $a.iam.existingSecret }}
      key: {{ $a.iam.existingSecretCsrfKeyKey }}
{{- else }}
  value: {{ required "auth.iam.csrfKey (or auth.iam.existingSecret) is required: the hub does not start without the key iam signs CSRF tokens with" $a.iam.csrfKey | quote }}
{{- end }}
{{- /* Per-organization single sign-on and SCIM (docs/sso-and-scim.md). The sealing key for the providers'
client secrets is derived from the CSRF key above; auth.iam.federationKey only replaces it. */ -}}
{{- $f := $a.iam.federation -}}
{{- $s := $a.iam.scim -}}
{{- if or $f.enabled $s.enabled }}
{{- if not (hasPrefix "https://" (default "" $a.consoleBaseUrl)) }}
{{- if not $f.allowPrivateNetworks }}
{{- fail "auth.iam.federation.enabled and auth.iam.scim.enabled need auth.consoleBaseUrl to be an https address: an identity provider will not redirect to plain http (auth.iam.federation.allowPrivateNetworks is for development only)." }}
{{- end }}
{{- end }}
{{- end }}
- name: IAM_FEDERATION_ENABLED
  value: {{ $f.enabled | quote }}
- name: IAM_SCIM_ENABLED
  value: {{ $s.enabled | quote }}
- name: IAM_TRUSTED_PROXY_HOPS
  value: {{ $a.iam.trustedProxyHops | quote }}
{{- if $f.returnToHosts }}
- name: IAM_FEDERATION_RETURN_TO_HOSTS
  value: {{ join "," $f.returnToHosts | quote }}
{{- end }}
{{- if $f.reservedIssuers }}
- name: IAM_FEDERATION_RESERVED_ISSUERS
  value: {{ join "," $f.reservedIssuers | quote }}
{{- end }}
{{- if $f.allowPrivateNetworks }}
- name: IAM_FEDERATION_ALLOW_PRIVATE_NETWORKS
  value: "true"
{{- end }}
{{- with $f.ratePerAddress }}
- name: IAM_FEDERATION_RATE_PER_ADDRESS
  value: {{ . | quote }}
{{- end }}
{{- with $f.ratePerIdp }}
- name: IAM_FEDERATION_RATE_PER_IDP
  value: {{ . | quote }}
{{- end }}
{{- with $f.rateWindow }}
- name: IAM_FEDERATION_RATE_WINDOW
  value: {{ . | quote }}
{{- end }}
{{- with $s.maxBodyBytes }}
- name: IAM_SCIM_MAX_BODY_BYTES
  value: {{ . | quote }}
{{- end }}
{{- with $s.maxFailuresPerAddress }}
- name: IAM_SCIM_MAX_FAILURES_PER_ADDRESS
  value: {{ . | quote }}
{{- end }}
{{- with $s.maxFailuresPerToken }}
- name: IAM_SCIM_MAX_FAILURES_PER_TOKEN
  value: {{ . | quote }}
{{- end }}
{{- with $s.rateWindow }}
- name: IAM_SCIM_RATE_WINDOW
  value: {{ . | quote }}
{{- end }}
{{- if $a.iam.existingSecret }}
- name: IAM_FEDERATION_KEY
  valueFrom:
    secretKeyRef:
      name: {{ $a.iam.existingSecret }}
      key: {{ $a.iam.existingSecretFederationKeyKey }}
      optional: true
{{- else if $a.iam.federationKey }}
- name: IAM_FEDERATION_KEY
  value: {{ $a.iam.federationKey | quote }}
{{- end }}
- name: VALKEY_ADDR
  value: {{ $a.valkey.addr | quote }}
{{- if $a.valkey.existingSecret }}
- name: VALKEY_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ $a.valkey.existingSecret }}
      key: {{ $a.valkey.existingSecretPasswordKey }}
{{- else if $a.valkey.password }}
- name: VALKEY_PASSWORD
  value: {{ $a.valkey.password | quote }}
{{- end }}
- name: SESSION_TTL
  value: {{ $a.session.ttl | quote }}
- name: SESSION_COOKIE_SECURE
  value: {{ $a.session.cookieSecure | quote }}
- name: SESSION_COOKIE_SAMESITE
  value: {{ $a.session.cookieSameSite | quote }}
- name: LOGIN_RATE_LIMIT_MAX_ATTEMPTS
  value: {{ $a.loginRateLimit.maxAttempts | quote }}
- name: LOGIN_RATE_LIMIT_WINDOW
  value: {{ $a.loginRateLimit.window | quote }}
- name: CONSOLE_BOOTSTRAP_ADMINS
  value: {{ join "," $a.bootstrapAdmins | quote }}
{{- end -}}

{{/*
The public REST API (docs/rest-api.md), off unless rest.enabled. It counts its rate limits in the
Valkey auth.valkey already names, so there is nothing more to bring. A number left empty keeps the
console's default.
*/}}
{{- define "trust-console.restEnv" -}}
{{- $r := .Values.rest -}}
- name: REST_ENABLED
  value: {{ $r.enabled | quote }}
{{- if $r.enabled }}
{{- range $name, $value := dict "REST_RATE_READ_PER_MINUTE" $r.rateLimit.read.perMinute "REST_RATE_READ_BURST" $r.rateLimit.read.burst "REST_RATE_WRITE_PER_MINUTE" $r.rateLimit.write.perMinute "REST_RATE_WRITE_BURST" $r.rateLimit.write.burst "REST_RATE_HEAVY_PER_MINUTE" $r.rateLimit.heavy.perMinute "REST_RATE_HEAVY_BURST" $r.rateLimit.heavy.burst "REST_RATE_ORGANIZATION_PER_MINUTE" $r.rateLimit.organizationPerMinute "REST_RATE_ADDRESS_PER_MINUTE" $r.rateLimit.addressPerMinute "REST_AUTH_FAILURES_PER_ADDRESS" $r.rateLimit.maxFailuresPerAddress "REST_AUTH_FAILURES_PER_TOKEN" $r.rateLimit.maxFailuresPerToken }}
{{- if ne (toString $value) "" }}
- name: {{ $name }}
  value: {{ $value | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}
