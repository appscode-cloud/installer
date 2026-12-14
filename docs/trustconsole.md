# Trust Console standalone demo (`charts/trustconsole`)

This document describes the **standalone demo chart** `charts/trustconsole`, with its scripts in `hack/trustconsole/`. It
is not the installer path. The installer path is the `ace` chart with `ProductLine: TrustConsole` (or `AKP_Plus`),
described in `docs/product-line.md`; read that first for the terms used here (b3, iam, Casdoor, hub, AKP mode,
`v2_only`).

## What the demo is

The chart installs the Trust Console (hub and UI) next to **AKP v2**: b3 running `[iam] MODE = v2_only`, with
platform-ui and cluster-ui ("AKP v2" is AKP in mode `v2_only`, not a product line). It is a sibling of the
`charts/kubepatch` demo (`docs/kubepatch.md`) and is built on it: the Postgres, the NATS in operator mode, the Casdoor,
the b3 StatefulSet with its init containers, the credentials and the self-signed certificate are the same templates
under the name `trustconsole`. It does not depend on the `ace` chart: no KubeDB, Redis, Cadence or setup Job.

PostgreSQL 18 or newer is what this is run and documented against; the chart does not check the version.

How it differs from `ProductLine: TrustConsole` in ace:

| | `charts/trustconsole` (this demo) | ace, `ProductLine: TrustConsole` |
|---|---|---|
| b3 web (b3, platform-ui, cluster-ui) | runs, in `v2_only` | runs, in `v2_only`; kubedb-ui refused |
| Console API | the standalone hub (`trust-console-api`) | b3 (`[trust_console]`, under a `trustconsole-enterprise` license); `trust-console-api` refused |
| Console database | its own database `trustconsole` | its own database `trust_console` on ace's Postgres |
| Valkey | a Valkey Deployment in the chart | none (b3 embeds the console without it) |
| OpenFGA | an OpenFGA Deployment in the chart | ace's `openfga` sub-chart, on every product line like NATS (the console keeps its own store in it) |
| Casdoor | templated in the chart | the `charts/casdoor` sub-chart |
| Where the console is | its own host, listener 443 (or `routing.gateway.listenerPort`) | AKP's host, `/trust/` and `/trust/api` |

Both use the `trust-console-ui` sub-chart; only the demo uses `trust-console-api`.

## Layout

One Casdoor with one organization and an application per product (`akp`, `trust-console`) signs people in. Each product
embeds iam and keeps its own `iam_*` tables in its own database (`akp`, `trustconsole`), so an account exists once per
product, linked to the same Casdoor subject.

| Host | Path | Served by |
|---|---|---|
| `<host>` | `/id`, `/console` | platform-ui, cluster-ui |
| `<host>` | `/api`, `/accounts` (and `/iam` with federation or SCIM) | b3 |
| `<host>` | `/nats` | NATS WebSocket (placeholder) |
| `trust.<host>` | `/trust` | Trust Console UI |
| `trust.<host>` | `/api` | Trust Console hub (the prefix is stripped; `WatchPosture` has its own stream rule) |
| `casdoor.<host>` | `/` | Casdoor |

The Trust Console has its own host because the hub's API prefix `/api` is AKP's too
(`charts/trustconsole/templates/_helpers.tpl:132-134`); ace does the same for the same reason. Routing is Gateway API
(Voyager Gateway, GatewayClass `ace`); no Traefik. `routing.mode=ingress` and `none` are as in kubepatch.

## What the hub needs

| Dependency | In the chart | If missing |
|---|---|---|
| Postgres | database `trustconsole` in the chart's Postgres (or yours) | the hub does not start |
| Casdoor | the chart's, application `trust-console` | the hub does not start |
| OpenFGA | `openfga` (Deployment, database `openfga`) | the hub does not start |
| Valkey | `valkey` (Deployment, no volume) | the hub does not start |
| iam keys | `trust-iam-csrf-key` in the credentials Secret | the hub does not start |
| NATS | the chart's, as a user of its own account `trust-console` (below) | live posture, the audit stream and enrolling clusters are off |
| Cadence, object storage | not run | workflows and evidence bundles that need them are off |

### The hub's NATS account and the agents

NATS runs in operator mode for b3 (`docs/kubepatch.md`). The same NATS keys hook Job also makes, with the same operator,
an account `trust-console` (JetStream on) with a signing key, and a user `trust-console-hub` signed by that key. It writes
them to Secret `<release>-trust-console-api-nats` (`user.creds`, `signing.nk`, `account.pub`, `account.jwt`): the hub
connects as that user (`NATS_CREDS_FILE`) and signs each enrolled cluster's agent credential with the signing key
(`NATS_ACCOUNT`, `NATS_ACCOUNT_SIGNING_KEY_FILE`); it never holds the account's own key. On a first install the account is
preloaded in `nats.conf`; on an upgrade of an install made before it, the Job pushes it to the running server with the
system user and adds it to `nats.conf`'s preload. Like the other NATS Secrets it is not Helm's and outlives the release.

A cluster with databases runs the `trust-console-agent` chart (the opscenter-security Feature `trust-console-agent`). Its
agent dials out to `wss://<trustConsole.host>/nats`, which the Trust Console's route sends to the NATS WebSocket listener
(`trust-console-api.agents.natsURLs`), and trusts the CA in `<release>-trust-console-api-agent-ca`: the self-signed
certificate with `tls.mode: selfSigned`, otherwise `trustConsole.agentCA` (empty: the system roots). Enroll the cluster in
the console (Clusters > Enroll) and apply the Secret it answers with in the cluster's `trust-console-agent` namespace.

The sub-chart's `nats` and `agents` values are rendered with `tpl` and name this chart's objects by release. With
`nats.enabled: false` empty them (or point them at your NATS); with `fullnameOverride` set `trust-console-api.nats.url`
(the chart says which).

The console's first administrator is the Casdoor user `casdoor.admin.username` (`CONSOLE_BOOTSTRAP_ADMINS`,
`charts/trust-console-api/templates/deployment.yaml:90`); the same user is AKP's first site administrator
(`b3 admin iam-bootstrap-admin`). Both products see the same Casdoor subject.

## Install

```sh
helm dependency update charts/trustconsole
helm install trustconsole charts/trustconsole -n trustconsole --create-namespace -f charts/trustconsole/profiles/k3s-test.yaml
```

`global.platform.host` is the AKP host; the console is at `trust.<host>` and Casdoor at `casdoor.<host>` unless
`trustConsole.host` and `casdoor.host` say otherwise (`charts/trustconsole/values.yaml`). The self-signed certificate
covers all three names. `profiles/production.yaml` refuses generated credentials, a self-signed certificate, the chart's
Postgres and images without a digest.

## The k3s demo (`profiles/k3s-test.yaml`)

It runs next to the kubepatch release on the same k3s (10.2.0.5, namespace `trustconsole`) and touches nothing of it.

- The kubepatch Gateway holds port 443 of the node. This release has a Gateway of its own whose listener is on 8443
  (`routing.gateway.listenerPort`) while every public URL stays on 443 (`routing.httpsPort`). platform-ui and cluster-ui
  build their API addresses without a port, so they cannot be used on 8443: a browser must reach the Gateway as `:443`.
  For a test, Chrome's `--host-resolver-rules="MAP *.appscode.test 10.2.0.5:8443"` or
  `curl --connect-to host:443:10.2.0.5:8443` do it; a load balancer or a DNAT does it for people. (This 8443 is the demo's
  workaround for a taken port; it is unrelated to ace's IP listeners on 8443/9443.)
- Names: put `trustconsole.appscode.test`, `trust.trustconsole.appscode.test` and `casdoor.trustconsole.appscode.test` on
  the node in `/etc/hosts`. Not nip.io: b3 sets its cookies on the last two labels of the host and nip.io is a public
  suffix (https://publicsuffix.org/list/).
- Images: b3, platform-ui and cluster-ui are the ones the kubepatch demo imported (`kubepatch-a3c72f5a32-dev2`,
  `kubepatch-6e9d41b92c`, `kubepatch-eae279409c`). The Trust Console images (`tc-1f106b95c3`) are built from trust-console
  `design/platform-and-akp-console` by `hack/trustconsole/build-images.sh` and imported with `k3s ctr`; OpenFGA and Valkey
  are pulled by `k3s ctr images pull`.
- `hack/trustconsole/teardown.sh --yes` on the node removes what the demo made.

## Known gaps

Found with the images above; whether later b3 and UI releases fix them is unverified.

- **No cluster in AKP.** In v2_only on b3 `a3c72f5a32` an organization cannot be made:
  `akp.org.v2.OrganizationService/CreateOrganization` fails with `relation "org" does not exist`, and `ValidateImport` with
  `org does not exist`. `docs/akp-v2-demo.md` later traced this: `org` is a Grafana table in b3's database, and the demo
  had no Grafana; with Grafana installed first, `CreateOrganization` works there. So no cluster could be imported into
  AKP v2 here, and the console's cluster list (`ClusterService`, a name, a role and a region) is not linked to AKP
  clusters: the hub has no AKP client yet (`design/iam-and-akp-console.md` section 6, in the trust-console repository;
  not verified here).
- **No shared iam session.** The hub embeds iam with its own tables, so the session cookies (`trust-console-session`,
  `akp_iam_session`) are separate. What is shared is the Casdoor session and the Casdoor subject: signing in at one
  product and then the other does not ask for the password again. A shared session needs the hub in iam service mode,
  which the hub does not have.
- **AKP's sign-in form does not work in v2_only** (`docs/kubepatch.md`): `POST /api/v1/user/signin` is the way in;
  platform-ui and cluster-ui load with that session.
- platform-ui and cluster-ui build API URLs without the port: see the demo above.
- The two UIs and b3 are the kubepatch demo's local builds, not released images.

## Structure

The hub and the UI are not templated by this chart: it depends on the `trust-console-api` and `trust-console-ui`
charts, which ace uses too. This chart keeps what they need around them (Postgres, NATS in operator mode, Casdoor,
OpenFGA, Valkey, the Gateway, the Secrets and the first-administrator Jobs). The settings the sub-charts share with this
chart (`global.platform.host`, `global.platform.httpsPort`, `global.credentials.secretName`, the Casdoor organization and
application) are checked against each other in `charts/trustconsole/templates/validate.yaml`.
