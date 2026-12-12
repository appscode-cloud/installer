# Workload Guard

[Workload Guard by AppsCode](https://github.com/appscode-cloud) - Admission policy for the namespaces of privileged controllers

## TL;DR;

```bash
$ helm repo add appscode https://charts.appscode.com/stable/
$ helm repo update
$ helm search repo appscode/workload-guard --version=v2026.11.15
$ helm upgrade -i workload-guard appscode/workload-guard -n kubeops --create-namespace --version=v2026.11.15
```

## Introduction

This chart deploys a Workload Guard on a [Kubernetes](http://kubernetes.io) cluster using the [Helm](https://helm.sh) package manager.

## Prerequisites

- Kubernetes 1.30+

## Installing the Chart

To install/upgrade the chart with the release name `workload-guard`:

```bash
$ helm upgrade -i workload-guard appscode/workload-guard -n kubeops --create-namespace --version=v2026.11.15
```

The command deploys a Workload Guard on the Kubernetes cluster in the default configuration. The [configuration](#configuration) section lists the parameters that can be configured during installation.

> **Tip**: List all releases using `helm list`

## Uninstalling the Chart

To uninstall the `workload-guard`:

```bash
$ helm uninstall workload-guard -n kubeops
```

The command removes all the Kubernetes components associated with the chart and deletes the release.

## Configuration

The following table lists the configurable parameters of the `workload-guard` chart and their default values.

|    Parameter     | Description |     Default     |
|------------------|-------------|-----------------|
| nameOverride     |             | <code>""</code> |
| fullnameOverride |             | <code>""</code> |


Specify each parameter using the `--set key=value[,key=value]` argument to `helm upgrade -i`. For example:

```bash
$ helm upgrade -i workload-guard appscode/workload-guard -n kubeops --create-namespace --version=v2026.11.15 --set -- generate from values file --
```

Alternatively, a YAML file that specifies the values for the parameters can be provided while
installing the chart. For example:

```bash
$ helm upgrade -i workload-guard appscode/workload-guard -n kubeops --create-namespace --version=v2026.11.15 --values values.yaml
```
