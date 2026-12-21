# patch-console

Helm chart for Patch Console: one hub Deployment (`patch-console hub`), the UI
Deployment (nginx, serves `/patch/` and proxies `/patch/api/` to the hub), and a
`migrate up` pre-install/pre-upgrade hook Job. The chart bundles no datastore
and gives the hub no Kubernetes API access: no Role or ClusterRole, and the
ServiceAccount token is never mounted.

## Requirements

- **PostgreSQL 18 or newer.** Documented only; nothing in the product checks
  the server version. The dev loop uses `postgres:18`
  (`charts/patch-console-devdeps`).
- Casdoor, with an application whose redirect URI is exactly
  `<publicUrl><apiPrefix>/iam/casdoor/callback` (`<publicUrl>/patch/api/iam/casdoor/callback` by default).
- Optional: NATS (`nats.url`, unused in phase 0), an OTLP endpoint
  (`telemetry.otlpEndpoint`), the Prometheus Operator
  (`monitoring.serviceMonitor.enabled`, scrapes `/metrics` on the hub port).

## Hub environment

| Variable | Source |
|---|---|
| `HTTP_ADDR` | `hub.httpAddr` |
| `PATCH_CONSOLE_PUBLIC_URL` | `publicUrl` (or `global.publicUrl`) |
| `PATCH_CONSOLE_API_PREFIX`, `PATCH_CONSOLE_BASE_PATH` | `apiPrefix`, `basePath` (the UI's nginx gets `API_PREFIX`, `/patch/config.js` gets `apiPrefix`) |
| `PATCH_CONSOLE_INSECURE_HTTP` | `insecureHttp` (set only when true) |
| `PATCH_CONSOLE_DATABASE_URL_FILE` | `postgres.databaseUrlSecret` (preferred, mounted file) |
| `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_DATABASE`, `POSTGRES_USER`, `POSTGRES_SSLMODE`, `POSTGRES_PASSWORD` | `postgres.*` when no URL Secret is set |
| `IAM_ROOT_KEY` | `iam.existingSecret`, or `iam.rootKey`, or a generated Secret |
| `CASDOOR_ENDPOINT`, `CASDOOR_PUBLIC_URL`, `CASDOOR_ORGANIZATION`, `CASDOOR_APPLICATION`, `CASDOOR_CLIENT_ID` | `casdoor.*` |
| `CASDOOR_CLIENT_SECRET` | `casdoor.existingSecret` or `casdoor.clientSecret` |
| `PATCH_CONSOLE_NATS_URL`, `PATCH_CONSOLE_NATS_MANAGE_STREAM`, `PATCH_CONSOLE_NATS_USER`, `PATCH_CONSOLE_NATS_PASSWORD` | `nats.*` (only when `nats.url` is set) |
| `PATCH_CONSOLE_CLUSTER_DIRECTORY` | `hub.clusterDirectory` (`akp` is required when `production` is true) |
| `PATCH_CONSOLE_AKP_URL`, `PATCH_CONSOLE_AKP_TOKEN` (a reference to the Secret named by `akp.tokenSecret`) | `akp.url`, `akp.tokenSecret.name`, `akp.tokenSecret.key` |
| `PATCH_CONSOLE_REST_ENABLED`, `PATCH_CONSOLE_REST_RATE_LIMIT`, `PATCH_CONSOLE_REST_RATE_LIMIT_TENANT` | `rest.enabled`, `rest.rateLimit.enabled`, `rest.rateLimit.tenant` |
| `PATCH_CONSOLE_VALKEY_ADDR`, `PATCH_CONSOLE_VALKEY_TLS`, `PATCH_CONSOLE_VALKEY_PASSWORD` | `rest.rateLimit.valkey.*` (only when `addr` is set; the password from `existingSecret`) |
| `PATCH_CONSOLE_PRODUCTION` | `production` |
| `PATCH_CONSOLE_BLOB_DIR` | `blobStore.enabled` (a volume at /var/lib/patch-console/blobs) |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | `telemetry.otlpEndpoint` (only when set) |

The migrate Job gets only the database variables. The hub serves `/healthz`
(liveness), `/readyz` (readiness) and `/metrics` on port 8080.

## Production

`production: true` makes `values.schema.json` refuse: plain-text secrets
(`postgres.password`, `iam.rootKey`, `iam.generateRootKey`,
`casdoor.clientSecret`; use `postgres.existingSecret` or
`postgres.databaseUrlSecret.name`, `iam.existingSecret`,
`casdoor.existingSecret`), `insecureHttp`, non-https `publicUrl` and Casdoor
URLs, Postgres without TLS, weaker pod security than restricted, and a missing
NetworkPolicy. `make chart-lint` lints the chart against the kind dev values and
a production snapshot.

Fill `networkPolicy.egress.*.to` (and `ingressFrom`, `metricsFrom`) with the
peers your cluster uses: the policy is default-deny, DNS is always allowed, and
an egress rule exists only when its `to` is set.

## Exposure

`httpRoute` (Gateway API) or `ingress` (both off by default) route `path` to the UI
Service. Without either, expose the UI Service yourself, or let an umbrella chart route
`basePath` to it: see [docs/kubepatch.md](../../docs/kubepatch.md), which also covers use as a
subchart, the database, the Secrets and `make chart-package`.
