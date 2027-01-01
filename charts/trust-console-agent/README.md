# Trust Console Agent

[Trust Console Agent by AppsCode](https://github.com/appscode-cloud) - Trust Console Agent

## TL;DR;

```bash
$ helm repo add appscode https://charts.appscode.com/stable/
$ helm repo update
$ helm search repo appscode/trust-console-agent --version=v2026.11.15
$ helm upgrade -i trust-console-agent appscode/trust-console-agent -n ace --create-namespace --version=v2026.11.15
```

## Introduction

This chart deploys a Trust Console Agent on a [Kubernetes](http://kubernetes.io) cluster using the [Helm](https://helm.sh) package manager.

## Prerequisites

- Kubernetes 1.29+

## Installing the Chart

To install/upgrade the chart with the release name `trust-console-agent`:

```bash
$ helm upgrade -i trust-console-agent appscode/trust-console-agent -n ace --create-namespace --version=v2026.11.15
```

The command deploys a Trust Console Agent on the Kubernetes cluster in the default configuration. The [configuration](#configuration) section lists the parameters that can be configured during installation.

> **Tip**: List all releases using `helm list`

## Uninstalling the Chart

To uninstall the `trust-console-agent`:

```bash
$ helm uninstall trust-console-agent -n ace
```

The command removes all the Kubernetes components associated with the chart and deletes the release.

## Configuration

The following table lists the configurable parameters of the `trust-console-agent` chart and their default values.

|              Parameter              |                                                                                                                      Description                                                                                                                       |                                                     Default                                                     |
|-------------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------|
| image.registry                      |                                                                                                                                                                                                                                                        | <code>ghcr.io</code>                                                                                            |
| image.repository                    |                                                                                                                                                                                                                                                        | <code>appscode/trust-console</code>                                                                             |
| image.tag                           |                                                                                                                                                                                                                                                        | <code>v2026.11.15</code>                                                                                        |
| image.pullPolicy                    |                                                                                                                                                                                                                                                        | <code>IfNotPresent</code>                                                                                       |
| imagePullSecrets                    |                                                                                                                                                                                                                                                        | <code>[]</code>                                                                                                 |
| replicaCount                        | Two pods: Envoy's audit exports go to either, so one can restart without a hole.                                                                                                                                                                       | <code>2</code>                                                                                                  |
| bootstrapSecret                     | The Secret the console's EnrollCluster answer holds.                                                                                                                                                                                                   | <code>trust-console-agent-bootstrap</code>                                                                      |
| otlp.grpcPort                       |                                                                                                                                                                                                                                                        | <code>4317</code>                                                                                               |
| otlp.httpPort                       |                                                                                                                                                                                                                                                        | <code>4318</code>                                                                                               |
| outbox.size                         |                                                                                                                                                                                                                                                        | <code>2Gi</code>                                                                                                |
| outbox.maxBytes                     | Bytes the outbox may use; past it audit exports are refused (the gap scan reports the hole).                                                                                                                                                           | <code>1800000000</code>                                                                                         |
| outbox.storageClass                 |                                                                                                                                                                                                                                                        | <code>""</code>                                                                                                 |
| heartbeatInterval                   |                                                                                                                                                                                                                                                        | <code>30s</code>                                                                                                |
| resources.requests.cpu              |                                                                                                                                                                                                                                                        | <code>50m</code>                                                                                                |
| resources.requests.memory           |                                                                                                                                                                                                                                                        | <code>64Mi</code>                                                                                               |
| resources.limits.memory             |                                                                                                                                                                                                                                                        | <code>256Mi</code>                                                                                              |
| podSecurityContext                  | Security options of the agent pods                                                                                                                                                                                                                     | <code>{"fsGroup":65534,"runAsNonRoot":true,"runAsUser":65534,"seccompProfile":{"type":"RuntimeDefault"}}</code> |
| securityContext                     | Security options of the agent container                                                                                                                                                                                                                | <code>{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}</code>   |
| distro.openshift                    |                                                                                                                                                                                                                                                        | <code>false</code>                                                                                              |
| nodeSelector                        |                                                                                                                                                                                                                                                        | <code>{}</code>                                                                                                 |
| tolerations                         |                                                                                                                                                                                                                                                        | <code>[]</code>                                                                                                 |
| affinity                            |                                                                                                                                                                                                                                                        | <code>{}</code>                                                                                                 |
| writes.enabled                      |                                                                                                                                                                                                                                                        | <code>true</code>                                                                                               |
| writes.secretNamespaces             | secretNamespaces are the namespaces whose Secrets the agent may read and delete: where a grant's certificate key is written (the hub's access.certNamespace) and every managed database's namespace, where its login is written. Empty: any namespace. | <code>[]</code>                                                                                                 |
| writes.directActuator               | directActuator lets the agent change an unmanaged Postgres StatefulSet for the direct actuator (the hub's TARGET_NAMESPACE/TARGET_STATEFULSET). Off: the direct actuator's changes are refused by the API server.                                      | <code>false</code>                                                                                              |
| writes.provisioning                 | provisioning lets the agent make the Postgres StatefulSets and Services Fleet's "Provision database" asks for.                                                                                                                                         | <code>false</code>                                                                                              |
| writes.grants.certNamespace         |                                                                                                                                                                                                                                                        | <code>""</code>                                                                                                 |
| writes.grants.certIssuerName        |                                                                                                                                                                                                                                                        | <code>""</code>                                                                                                 |
| writes.grants.certIssuerKind        |                                                                                                                                                                                                                                                        | <code>""</code>                                                                                                 |
| writes.grants.vaultRequestNamespace |                                                                                                                                                                                                                                                        | <code>""</code>                                                                                                 |
| sessionCertificates.create          |                                                                                                                                                                                                                                                        | <code>true</code>                                                                                               |
| sessionCertificates.issuerName      |                                                                                                                                                                                                                                                        | <code>trust-console-client</code>                                                                               |
| sessionCertificates.caSecretName    |                                                                                                                                                                                                                                                        | <code>trust-console-client-ca</code>                                                                            |
| sessionCertificates.caDuration      |                                                                                                                                                                                                                                                        | <code>87600h</code>                                                                                             |
| admission.enabled                   |                                                                                                                                                                                                                                                        | <code>false</code>                                                                                              |
| admission.tlsIssuer                 | A cert-manager Issuer in this namespace that signs the webhook's serving certificate. Empty: the chart makes a self-signed one, which only the API server needs to trust.                                                                              | <code>""</code>                                                                                                 |
| admission.failurePolicy             | Ignore: an outage of the agent never becomes an outage of self-service database creation.                                                                                                                                                              | <code>Ignore</code>                                                                                             |


Specify each parameter using the `--set key=value[,key=value]` argument to `helm upgrade -i`. For example:

```bash
$ helm upgrade -i trust-console-agent appscode/trust-console-agent -n ace --create-namespace --version=v2026.11.15 --set image.registry=ghcr.io
```

Alternatively, a YAML file that specifies the values for the parameters can be provided while
installing the chart. For example:

```bash
$ helm upgrade -i trust-console-agent appscode/trust-console-agent -n ace --create-namespace --version=v2026.11.15 --values values.yaml
```
