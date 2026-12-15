# trust-console

The KubeDB Trust Console, part of the AppsCode KubeDB Platform. This
chart ships the hub, the collectors, the UI, and the routes and
policies that expose them: `HTTPRoute`, `GRPCRoute` (when a gRPC
surface is exposed alongside Connect) and Envoy Gateway's own
`BackendTrafficPolicy`/`SecurityPolicy` extensions where a route needs
one.

## Secrets: existingSecret in production, plain values only for local development

`postgres.password` and `objectStorage.secretAccessKey` are plain-value
fields that exist for one reason: a KIND cluster has no IMDS or
workload identity to source a credential from ambiently, and a
one-command local dev loop needs *some* way to reach Postgres. They
are not a production secret-handling mechanism.

Set `postgres.existingSecret` (a Secret in this release's own
namespace, keyed by `postgres.existingSecretPasswordKey`, default
`password`) and, for object storage, either
`objectStorage.existingSecret` (keyed by
`existingSecretAccessKeyIdKey`/`existingSecretSecretAccessKeyKey`) or
leave both `objectStorage.existingSecret` and `objectStorage.accessKeyId`
unset entirely to rely on the ambient credential (workload identity in
a cloud cluster, the institution's own mechanism on premises) per
StorageRetention section 9.1: the console is designed to hold no long
lived storage keys of its own.

Set `production: true` to have `values.schema.json` enforce this at
install time: `helm install`/`helm upgrade` refuses to proceed if
`postgres.password` or `objectStorage.secretAccessKey` is non-empty
while `production` is true. `postgres.existingSecret` (or
`postgres.password`) is always required, in every mode, since this
chart has no ambient-credential path for Postgres the way it does for
object storage. `make chart-lint` runs this validation against both
the KIND dev values and a `production: true` snapshot, so a schema
regression is caught locally, not just in CI.

## Authentication, authorization and sessions

The hub authenticates every RPC except the health probe (design/authn-
authz-design.md, the shared Unistax pattern). People sign in through
Casdoor: the hub is an OIDC relying party against one Casdoor
Organization and Application (`auth.casdoor.*`), exchanges the code and
validates the token itself, and hands the person to iam, which keeps the
accounts, sessions, tokens, roles and grants in the hub's own Postgres
and sets the session in an HttpOnly cookie. The hub does not start without
the key iam signs CSRF tokens with (`auth.iam.*`). Valkey (`auth.valkey.*`)
holds the login rate limiter and, when `rest.enabled`, the limits of the public REST API
(`/api/v1`, docs/rest-api.md; `rest.*`). Machine callers (the DAM collector,
the schema snapshot, scripts) present an iam robot token, issued with
`trust-console iam robot-token --name dam-collector --permission ...` and
given to the machine as `DAM_COLLECTOR_TOKEN` or `SCHEMA_SNAPSHOT_TOKEN`.
Which RPCs a caller may invoke is decided by iam from the roles the
console's Roles & Teams screens manage, and which Casdoor groups grant
which role is iam's group map (`iam_group_role_map`, the Identity & SSO
screen), applied at every sign-in. OpenFGA holds only the product objects
(estates, scopes, evidence packs, exceptions, intents and the organization's
compliance relations), and a person in a tuple is their iam account id:
the hub rewrites tuples written for a Casdoor subject when it starts, and
`trust-console authz rekey [--dry-run]` does the same by hand and reports
what it did. A relation can be given only to a person who has signed in once,
and a token issued with every permission (`--all-permissions`) is the tenant
administrator. Moving an install from the console's
earlier identity needs nothing but the upgrade: the migrate job (which gets `auth.iam`'s keys) makes iam's tables, copies the console's people, roles and teams into iam, and then drops the console's own tables; people sign in again, and API tokens are issued again. `auth.bootstrapAdmins` names the first
administrator by Casdoor username, email or subject. There is no
authentication bypass: a hub with no Casdoor endpoint refuses to start.

## Single sign-on and SCIM for a tenant's own identity provider

Besides Casdoor, a tenant can sign its people in through its own OIDC or SAML
identity provider, require it, and have the provider provision and deprovision
people over SCIM 2.0. Both are iam's and both are off until asked for
(`auth.iam.federation.enabled`, `auth.iam.scim.enabled`; they need an https
`auth.consoleBaseUrl`, and the chart refuses otherwise). The routes are served
under the `/api` prefix the gateway route and the ingress fallback already
forward to the hub, so neither needs a new route; the sealing key for the
providers' client secrets is derived from `auth.iam.csrfKey`, so no new secret is
needed. The administrator registers providers and mints SCIM tokens through iam's
API; `docs/sso-and-scim.md` has the addresses to give the provider, what
enforcement does, what SCIM supports, and what was and was not tested. One
release is one iam organization, so "per organization" is "per tenant release".

## Several tenants on shared infrastructure

The console is single-tenant per process: one release serves one
organization (`org`), and every row it writes carries that
organization. Run one release per tenant, each in its own namespace,
and they may share the same Postgres server, NATS, Cadence, OpenFGA,
Casdoor and Valkey as long as each release gets:

- its own Postgres database (`postgres.database`), which is also its
  own iam;
- its own Casdoor Organization and Application pair (`auth.casdoor.*`),
  the identity-layer tenant boundary: a token minted for one tenant's
  Application is refused by every other tenant's hub;
- its own Cadence domain (`cadence.domain`);
- a distinct release name, which prefixes every cluster-scoped resource.

The two NATS signal streams are shared on purpose and filter by
organization in each hub's own durable consumers, which are named per
organization; an OpenFGA store may be shared too, since every object
is scoped to the organization, or set `openfga.storeId` per tenant.
`make deploy-tenant-b` and `make e2e-tenants` stand up and test exactly
this shape in the KIND loop (deploy/kind/tenant-b).

Size the NATS file store for the two stream caps together. JetStream
reserves each stream's size cap against the store (`max_file_store`) and
refuses to create or update a stream that would not fit. The hub asks for
256 MiB for the verdict transitions (fixed in the code: it holds about
fourteen managed databases for the 72 hours a message is kept) and for
`damAudit.streamMaxBytes` for the audit backlog, 1 GiB by default, so the
defaults need a file store of at least 1.5 GiB. A smaller store needs a
lower `damAudit.streamMaxBytes`: the dev cluster's 1 GiB store runs it at
512 MiB.

## NATS with credentials or a private CA

A NATS in operator/JWT mode (ACE's own NATS is one) admits only a user
holding a credentials file. Put the user's `.creds` file in a Secret and
name it in `nats.credentials.existingSecret` (key `nats.credentials.key`,
`user.creds` by default): the chart mounts it and sets `NATS_CREDS_FILE`.
For a NATS that serves TLS with a private CA's certificate, name the
Secret holding the CA in `nats.ca.existingSecret` (`NATS_CA_FILE`); the hub
then requires TLS. Every role that connects to NATS (serve, worker,
projector, the reconciliation observer) reads both. A file that is named
and cannot be used stops the hub at startup with a sentence naming the
variable and the file; it never connects anonymously instead. The files
are read again on every reconnect, so a rotated Secret is picked up.

## Evidence on an S3-compatible store

`objectStorage.evidenceBucketUrl` takes an `endpoint` and `use_path_style`
for a store other than AWS (ACE's s3proxy, MinIO, RustFS):

    s3://backupbucket?endpoint=https://ace-s3proxy.ace.svc:4224&use_path_style=true&region=us-east-1

With an endpoint and no checksum setting the hub computes request checksums
and validates response checksums only when an operation requires them
(`request_checksum_calculation=when_required`,
`response_checksum_validation=when_required`): the AWS SDK's default
uploads with a trailing CRC32 in an `aws-chunked` body, which s3proxy
refuses (`400 XAmzContentSHA256Mismatch`). Put
`request_checksum_calculation=when_supported` in the URL, or set
`AWS_REQUEST_CHECKSUM_CALCULATION`, to keep the checksums on a store that
takes them. For an HTTPS endpoint whose certificate a private CA signs,
name the Secret holding the CA in `objectStorage.caSecret.name` (key
`objectStorage.caSecret.key`): the hub trusts it for the evidence bucket
only, beside the system roots (`EVIDENCE_BUCKET_CA_FILE`), unlike
`AWS_CA_BUNDLE`, which replaces the system roots for every AWS client in
the process.

## Reading the cluster: the agent's inventory

The hub judges each database instance by the path to it and by how the
platform runs it. It holds no role in any cluster beyond its own namespace:
each cluster's agent (the `trust-console-agent` chart) reads the cluster's
API with its own read-only ClusterRole and sends the hub an inventory of it,
and the hub reads that. The read is `get`, `list` and `watch`, never a write,
and no Secret is among what it reads. What it reads, by what it is for:

- the database's own objects and the path to it: Services, pods and
  namespaces, NetworkPolicies, the gateway's Gateways, BackendTLSPolicies,
  PostgresRoutes and DatabaseAuditPolicies, the KubeDB objects (databases,
  version catalog, AppBindings, autoscalers, archivers), KubeStash backups,
  restores and verifications and the Repositories and Snapshots they keep,
  cert-manager Certificates, KubeVault roles and engines, and StorageClasses;
- who can reach a database's credentials and pods, for KDB-C-006 (operator
  custody): `roles`, `rolebindings`, `clusterroles` and `clusterrolebindings`
  of `rbac.authorization.k8s.io`, and the `serviceaccounts` of the database's
  namespace, to tell the ones KubeDB and KubeVault make for the servers they run
  from a tenant's own;
- what sets the database's namespace apart from other tenants, for KDB-C-032
  (multi-tenant isolation): `resourcequotas` and `limitranges`;
- the changes made to the database, for KDB-C-020 (declarative, audited change
  management): the `postgresopsrequests` of `ops.kubedb.com`.

Until an agent's role carries the reads for KDB-C-006, KDB-C-020 and
KDB-C-032, those controls read Unknown and say that the console has no
permission to read them; no other control is affected. An agent installed from
its chart gets the rules with the chart. While a cluster's agent is not
reporting, the controls it senses read Unknown rather than a verdict from an
inventory that is out of date.

## Managed databases: chosen in the console

The databases this console manages are chosen in the console
(Administration, Platform, Managed Databases) and kept in the console's own
database. A database that is managed has everything in it managed too: its
logical databases are read, judged and kept, the built-in `postgres` database
included. Stopping a database deletes no record of what happened to it. The
console removes its own gateway rule for reading the layout of the databases
and ends open sessions, which deletes their short-lived certificates and
logins; it neither reads nor changes the data in the database. Who chose or
stopped a database, when, and the reason given are kept in a record that only
grows.

Earlier versions took the list from the hub settings `DATABASE_ENDPOINTS` and
`ACCESS_VAULT_ROLES` (environment variables of the hub; this chart does not
set them). The first hub that starts on a console with no list yet copies what
those two settings name into the list, once, and from then on ignores them (it
says so in its log). A database the settings name that is not registered in
the estate is not copied; the Managed Databases page lists it so that an
administrator can choose it. Stopping a database in the console therefore
sticks across restarts even if a setting still names it. Leave the two
settings in place until the list shows the databases you expect: rolling back
to an older version needs them, and a database stopped in the console must be
removed from them first. The list is kept in tables the migrate Job creates; a
hub that starts before the migration has run stops and says so.

What the page needs, and what it does not do:

- **Who may use it.** Listing the cluster's databases, choosing one, changing
  its logins, reading it again and stopping it need the permission
  `manageddatabase.instance.manage`. Administrators hold it; for anyone else,
  give it to a console role (Administration, Console, Console RBAC, then
  Roles & Teams). Everyone who is signed in can read what the console manages,
  without the logins it uses.
- **What it reads and writes in the cluster.** The cluster's databases are
  listed from the agent's inventory above, and the rules already on a gateway
  route are counted from the `DatabaseAccessPolicy` objects in it. Choosing a
  database writes nothing to the cluster at once: the console puts its own
  rule on the route when it first reads the database, through the cluster's
  agent (its chart's `writes.enabled`), and takes it away when the database is
  stopped. Each read opens a short session of its own, a certificate and a
  login that last minutes, and ends it when the read is done.
- **No address is typed.** The address the console connects to is the one the
  gateway's own objects state, and it has to be an IP address. It is checked
  before a choice is kept (loopback, link-local, unspecified, multicast and
  broadcast addresses are refused), and the gateway's listener must answer a
  connection that sends nothing.
- **A route that nobody else has written rules for.** The console's own rule
  makes the gateway refuse every statement that no rule allows. Whoever
  chooses a database whose route has no rules of anyone else is asked to
  confirm that first, and so is whoever moves a managed database onto another
  route that has none. A database whose route's rules cannot be read is not
  offered until they can be, so that nothing is chosen on a guess.
- **Sessions.** The console refuses to manage a database until the hub can
  issue the certificates and logins of sessions at all, for example when it
  has a cert-manager issuer (the hub settings `ACCESS_CERT_ISSUER_NAME` and
  `ACCESS_CERT_NAMESPACE`, which this chart does not set). The page says so.
- **The cluster name.** `cluster` (the hub's `CLUSTER`) is the cluster name a
  database is registered under when an administrator chooses one that is not
  registered yet. A hub started without it (the chart always sets it) uses the
  one cluster its managed databases are already in; when there is none or more
  than one, it refuses to register a new database and tells an administrator
  to set the cluster name. A database that is registered already (one the
  console stopped managing and is chosen again, or one that discovery or
  provisioning registered) keeps the cluster it is in and is chosen all the
  same. Unlike discovery and provisioning, the page never falls back to
  `kind`.

## Monitoring: metrics, traces, dashboards and alerts

Every hub, collector and DAM collector pod serves Prometheus exposition on
its own `metrics` port (`telemetry.metricsPort`, default 9464), the OTel
SDK's Prometheus reader over the same instruments the OTLP push carries
plus the Cadence SDK's own worker metrics, so it works with or without
`telemetry.enabled`. `telemetry.enabled` with `telemetry.otlpEndpoint`
adds traces (Connect RPCs, Postgres queries, the Cadence remediation
workflow and its activities, outbound HTTP) and logs over OTLP;
`telemetry.tracesSamplerArg` is the head sampling ratio.

`monitoring.enabled: true` renders, for a prometheus-operator already in
the cluster (this chart does not install one, its bring-your-own
convention): a `ServiceMonitor` for the hub, a `PodMonitor` for the
collectors, and a `PrometheusRule` with the console's alerts, thresholds
under `monitoring.alerts`. Add whatever labels your operator's selectors
need under `monitoring.serviceMonitor.labels` and
`monitoring.prometheusRule.labels` (kube-prometheus-stack's default is
`release: <its release name>`). The job label is
`app.kubernetes.io/component` (`hub`, `collector`), which is what the
alerts and dashboards select on.

The dashboards live in this repository, not in the chart:
`deploy/monitoring/dashboards/grafana` (import into Grafana, the datasource
is a `DS_PROMETHEUS` variable) and `deploy/monitoring/dashboards/perses`
(apply with `percli apply -f` into a project named `trust-console` with a
datasource named `prometheus`, or edit the two names). The same alert
rules and an Alertmanager routing skeleton are in
`deploy/monitoring/prometheus` and `deploy/monitoring/alertmanager` for a
Prometheus that is not operator managed.

## Ingress: Gateway API by default, Ingress API as a fallback

This chart never installs a Gateway API controller, and never installs
the Gateway API CRDs. It assumes a `Gateway` already exists, the same
way it assumes a database already exists: something else provisioned
it, this chart only attaches to it.

```yaml
gateway:
  enabled: true
  name: trust-console      # an existing Gateway's own name
  namespace: trust-console # and namespace
```

For local KIND development, `charts/trust-console-devdeps` provisions
that `Gateway` (along with Envoy Gateway itself and the Gateway API
CRDs, both pinned and installed by `hack/install-envoy-gateway.sh`,
never by this chart). In a real deployment, an institution's own
platform team provisions the `Gateway`, using whatever `GatewayClass`
they already operate: Envoy Gateway, Istio, Contour, a cloud
provider's own implementation. Gateway API is the portable surface;
this chart's own routes attach to whatever implements it, not
specifically to Envoy Gateway. Envoy Gateway is this project's own
default and development target, not a requirement imposed on every
institution that installs this chart, and it is worth stating as
consistency rather than coincidence: KubeDB Access, the platform's own
access component, is Envoy based too.

### Fallback: the Ingress API

Set `gateway.enabled: false` to fall back to a plain
`networking.k8s.io/v1` `Ingress` instead, for an institution that has
not adopted Gateway API yet. The Ingress API is feature frozen, not
removed; several maintained controllers still implement it.

```yaml
gateway:
  enabled: false
ingress:
  className: "your-ingress-class"   # required; this chart refuses to guess
  host: ""                          # optional
```

**The fallback never means ingress-nginx.** That project reached end
of life in March 2026 and receives no further security patches
(Kubernetes SIG Network and the Security Response Committee's own
retirement announcement, November 2025; joint Steering
Committee/Security Response Committee statement, January 2026). This
chart's own `ingress.className` has no default, and the template
render fails outright with an explanation if it is left unset, rather
than silently picking a controller for you. Point it at whatever
Ingress controller your institution already operates and already
takes responsibility for the support and patch status of.

**What the fallback gives up**, concretely, not just in principle:

- **Streaming behavior becomes controller dependent.** `PostureService`
  is server streaming. The Gateway API path gives it a real HTTP/2
  cleartext hop to the hub and an explicit, long stream idle timeout
  (`BackendTrafficPolicy`, scoped to that one RPC's own route rule, so
  unary calls keep failing fast). A plain `Ingress` has no standard
  field for either of those; whether streaming works, and for how
  long a quiet connection survives, depends entirely on which
  controller answers the `Ingress` and how its own defaults happen to
  be configured. It may work. It may not. This chart cannot promise
  either way in this mode.
- **No NATS WebSocket route at all.** The live event ticker on Posture
  Home connects over a native NATS WebSocket
  (`internal/activity`'s own sanitized feed). A plain `Ingress` has no
  standard mechanism for a WebSocket upgrade or for the long idle
  timeout that connection needs to survive a quiet stretch. The
  Gateway API path gives this its own `HTTPRoute` and its own
  `BackendTrafficPolicy`; the Ingress fallback gives it nothing. The
  ticker will not connect in this mode.
- **The institution takes on responsibility for the controller's own
  support status.** This chart validates only that a class name was
  provided, never which controller answers it, whether that
  controller is maintained, or what it does with a WebSocket upgrade
  request it does not understand. That responsibility sits with
  whoever configured `ingress.className`, the same way it would for
  any other workload attached to that same controller.

If your institution can adopt Gateway API, prefer it: it is not just
this chart's own default, it is the only mode that gives Posture
Home's own live features their real, verified behavior.
