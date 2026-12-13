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

|     Parameter     |                                                                                                                                                                                                                          Description                                                                                                                                                                                                                          |                                                                                                                                                                                                                                                                                          Default                                                                                                                                                                                                                                                                                           |
|-------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| nameOverride      |                                                                                                                                                                                                                                                                                                                                                                                                                                                               | <code>""</code>                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| fullnameOverride  |                                                                                                                                                                                                                                                                                                                                                                                                                                                               | <code>""</code>                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| namespaces        | Namespaces of privileged controllers. Pods and workloads (Deployments, StatefulSets, DaemonSets, ReplicaSets, ReplicationControllers, Jobs, CronJobs) in them may only be created, or have their pod spec or pod template changed, by trustedUsernames or trustedGroups, and bare pods (no ownerReferences) only by trustedGroups.                                                                                                                            | <code>["kubeops","flux-system"]</code>                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| trustedUsernames  | The kube-controller-manager (one shared user, or one ServiceAccount per controller with --use-service-account-credentials), the Flux helm-controller and the OCM work agent. Check the warnings and the audit log for other legitimate requesters before using Deny. Trusting helm-controller lets anyone who can create a HelmRelease that installs into these namespaces through, unless Flux runs with --default-service-account (multi-tenancy lockdown). | <code>["system:kube-controller-manager","system:serviceaccount:kube-system:replicaset-controller","system:serviceaccount:kube-system:job-controller","system:serviceaccount:kube-system:cronjob-controller","system:serviceaccount:kube-system:statefulset-controller","system:serviceaccount:kube-system:daemon-set-controller","system:serviceaccount:kube-system:deployment-controller","system:serviceaccount:kube-system:replication-controller","system:serviceaccount:flux-system:helm-controller","system:serviceaccount:open-cluster-management-agent:klusterlet-work-sa"]</code> |
| trustedGroups     | Groups that are always allowed (break glass). system:masters holds the cluster admins only on some distributions: kubeadm 1.29+ admin.conf uses kubeadm:cluster-admins (only super-admin.conf is in system:masters), and EKS, GKE and AKS admins are normally not in it. Add the admin group of your distribution before using Deny.                                                                                                                          | <code>["system:masters"]</code>                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| validationActions | Warn and Audit only report the requests the policy would reject. Set to [Deny, Audit] to reject them, after checking that (1) the warnings and audit log show no other legitimate requester, (2) trustedGroups holds your cluster admins and (3) HelmRelease creation for these namespaces is restricted (see trustedUsernames).                                                                                                                              | <code>["Warn","Audit"]</code>                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |


Specify each parameter using the `--set key=value[,key=value]` argument to `helm upgrade -i`. For example:

```bash
$ helm upgrade -i workload-guard appscode/workload-guard -n kubeops --create-namespace --version=v2026.11.15 --set validationActions={Deny,Audit}
```

Alternatively, a YAML file that specifies the values for the parameters can be provided while
installing the chart. For example:

```bash
$ helm upgrade -i workload-guard appscode/workload-guard -n kubeops --create-namespace --version=v2026.11.15 --values values.yaml
```
