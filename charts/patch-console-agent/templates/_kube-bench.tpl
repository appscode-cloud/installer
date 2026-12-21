{{/*
What each platform runs, as the job-*.yaml of the pinned kube-bench release do (docs/kube-bench.md has the table):
  roles    the Jobs: control-plane and node run on a node's host (hostPID, read-only host mounts), api reads the Kubernetes API.
  targets  `kube-bench run --targets` of each role.
  mounts   the host directories the role's Job mounts read-only: the release's job-master.yaml and job-node.yaml for the
           kubeadm-style platforms, job-eks/gke/aks/ack.yaml for the managed ones.
  benchmark the default when jobs.benchmark is empty; "" lets kube-bench detect it.
*/}}
{{- define "patch-console-agent.kubeBench.platforms" -}}
generic: &generic
  benchmark: ""
  roles: [control-plane, node, api]
  targets: { control-plane: "master,etcd,controlplane", node: "node", api: "policies" }
  mounts: { control-plane: cp, node: node }
ocp: *generic
rke: *generic
rke2: *generic
k3s: *generic
vks:
  benchmark: ""
  roles: [node, api]
  targets: { node: "node", api: "policies" }
  mounts: { node: node }
eks:
  benchmark: eks-1.8.0
  roles: [node, api]
  targets: { node: "node", api: "controlplane,policies,managedservices" }
  mounts: { node: eks }
gke:
  benchmark: gke-1.9.0
  roles: [node, api]
  targets: { node: "node", api: "policies,managedservices" }
  mounts: { node: gke }
aks:
  benchmark: aks-1.8
  roles: [node, api]
  targets: { node: "node", api: "controlplane,policies,managedservices" }
  mounts: { node: aks }
ack:
  benchmark: ack-1.0
  roles: [node, api]
  targets: { node: "node", api: "policies,managedservices" }
  mounts: { node: ack }
{{- end -}}

{{/* The host directories, by mount set. Each is [name, host path, path in the container]. */}}
{{- define "patch-console-agent.kubeBench.mounts" -}}
cp:
  - [var-lib-cni, /var/lib/cni, /var/lib/cni]
  - [var-lib-etcd, /var/lib/etcd, /var/lib/etcd]
  - [var-lib-kubelet, /var/lib/kubelet, /var/lib/kubelet]
  - [var-lib-kube-scheduler, /var/lib/kube-scheduler, /var/lib/kube-scheduler]
  - [var-lib-kube-controller-manager, /var/lib/kube-controller-manager, /var/lib/kube-controller-manager]
  - [etc-systemd, /etc/systemd, /etc/systemd]
  - [lib-systemd, /lib/systemd, /lib/systemd/]
  - [srv-kubernetes, /srv/kubernetes, /srv/kubernetes/]
  - [etc-kubernetes, /etc/kubernetes, /etc/kubernetes]
  - [usr-bin, /usr/bin, /usr/local/mount-from-host/bin]
  - [etc-cni-netd, /etc/cni/net.d/, /etc/cni/net.d/]
  - [opt-cni-bin, /opt/cni/bin/, /opt/cni/bin/]
  - [etc-passwd, /etc/passwd, /etc/passwd]
  - [etc-group, /etc/group, /etc/group]
node:
  - [var-lib-cni, /var/lib/cni, /var/lib/cni]
  - [var-lib-etcd, /var/lib/etcd, /var/lib/etcd]
  - [var-lib-kubelet, /var/lib/kubelet, /var/lib/kubelet]
  - [var-lib-kube-scheduler, /var/lib/kube-scheduler, /var/lib/kube-scheduler]
  - [var-lib-kube-controller-manager, /var/lib/kube-controller-manager, /var/lib/kube-controller-manager]
  - [etc-systemd, /etc/systemd, /etc/systemd]
  - [lib-systemd, /lib/systemd, /lib/systemd/]
  - [srv-kubernetes, /srv/kubernetes, /srv/kubernetes/]
  - [etc-kubernetes, /etc/kubernetes, /etc/kubernetes]
  - [usr-bin, /usr/bin, /usr/local/mount-from-host/bin]
  - [etc-cni-netd, /etc/cni/net.d/, /etc/cni/net.d/]
  - [opt-cni-bin, /opt/cni/bin/, /opt/cni/bin/]
eks: &managed
  - [var-lib-kubelet, /var/lib/kubelet, /var/lib/kubelet]
  - [etc-systemd, /etc/systemd, /etc/systemd]
  - [etc-kubernetes, /etc/kubernetes, /etc/kubernetes]
ack: *managed
gke:
  - [var-lib-kubelet, /var/lib/kubelet, /var/lib/kubelet]
  - [etc-systemd, /etc/systemd, /etc/systemd]
  - [etc-kubernetes, /etc/kubernetes, /etc/kubernetes]
  - [home-kubernetes, /home/kubernetes, /home/kubernetes]
aks:
  - [var-lib-kubelet, /var/lib/kubelet, /var/lib/kubelet]
  - [etc-systemd, /etc/systemd, /etc/systemd]
  - [etc-default, /etc/default, /etc/default]
  - [etc-kubernetes, /etc/kubernetes, /etc/kubernetes]
{{- end -}}

{{- define "patch-console-agent.kubeBench.image" -}}
{{- $i := .Values.agent.kubeBench.jobs.image -}}
{{- if $i.digest -}}
{{ $i.repository }}:{{ $i.tag }}@{{ $i.digest }}
{{- else -}}
{{ $i.repository }}:{{ $i.tag }}
{{- end -}}
{{- end -}}

{{- define "patch-console-agent.kubeBench.labels" -}}
app.kubernetes.io/name: kube-bench
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: patch-console-agent
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/* The read-only API access of the api role: what the kubectl-based checks of the pinned benchmarks read, nothing else. */}}
{{- define "patch-console-agent.kubeBench.apiRules" -}}
- apiGroups: [""]
  resources: ["pods", "services", "serviceaccounts", "namespaces", "replicationcontrollers"]
  verbs: ["get", "list"]
- apiGroups: ["rbac.authorization.k8s.io"]
  resources: ["roles", "rolebindings", "clusterroles", "clusterrolebindings"]
  verbs: ["get", "list"]
- apiGroups: ["networking.k8s.io"]
  resources: ["networkpolicies", "ingresses"]
  verbs: ["get", "list"]
- apiGroups: ["apps"]
  resources: ["deployments", "daemonsets", "statefulsets", "replicasets"]
  verbs: ["get", "list"]
- apiGroups: ["batch"]
  resources: ["jobs", "cronjobs"]
  verbs: ["get", "list"]
- apiGroups: ["autoscaling"]
  resources: ["horizontalpodautoscalers"]
  verbs: ["get", "list"]
- apiGroups: ["certificates.k8s.io"]
  resources: ["certificatesigningrequests"]
  verbs: ["get", "list"]
{{- end -}}
