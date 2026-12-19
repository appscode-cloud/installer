#!/bin/bash

# Copyright AppsCode Inc. and Contributors
#
# Licensed under the AppsCode Community License 1.0.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://github.com/appscode/licenses/raw/1.0.0/AppsCode-Community-1.0.0.md
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# ct.sh only lints the ace chart, so its pods never meet the "restricted"
# namespaces that ct.sh installs the other charts into. This renders the ace
# chart and checks every workload against the Pod Security Standard
# "restricted": each one is applied with a server-side dry run into a namespace
# labelled pod-security.kubernetes.io/warn=restricted, and the API server warns
# about each workload that would violate it. Only workloads are applied, so no
# CRDs are needed.
#
# Usage: ./hack/scripts/check-pod-security.sh (needs helm, kubectl and a cluster; ct.sh runs it)

set -eou pipefail

# Violations that cannot be fixed from this repo yet, as "<kind>/<name>: <warning>".
# A workload in this list must produce exactly this warning; any other warning fails.
# The cadence chart (1.6.7) has no securityContext value for its wait-for-schema init
# container; the ace chart makes it run as non-root with seccomp from the pod level.
wait_for_schema='would violate PodSecurity "restricted:latest": allowPrivilegeEscalation != false (container "wait-for-schema" must set securityContext.allowPrivilegeEscalation=false), unrestricted capabilities (container "wait-for-schema" must set securityContext.capabilities.drop=["ALL"])'
KNOWN_VIOLATIONS=(
    "Deployment/ace-cadence-frontend: $wait_for_schema"
    "Deployment/ace-cadence-history: $wait_for_schema"
    "Deployment/ace-cadence-matching: $wait_for_schema"
    "Deployment/ace-cadence-worker: $wait_for_schema"
)

ns=pss-check-$(date +%s)
tmp=$(mktemp -d)
created=""
cleanup() {
    rm -rf "$tmp"
    if [ -n "$created" ]; then
        kubectl delete ns "$ns" --ignore-not-found --wait=false >/dev/null
    fi
}
trap cleanup EXIT

# pgoutbox is off by default and its security contexts are set by lib-selfhost;
# these are the values it generates outside OpenShift. Keep them in sync with
# pgoutboxSecurityContexts in lib-selfhost (lib/installer.go).
cat >"$tmp/values.yaml" <<'VALUES'
pgoutbox:
  enabled: true
  app:
    configSecretName: pgoutbox-config
  podSecurityContext:
    runAsNonRoot: true
    seccompProfile:
      type: RuntimeDefault
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
      - ALL
    readOnlyRootFilesystem: true
    runAsGroup: 65534
    runAsNonRoot: true
    runAsUser: 65534
    seccompProfile:
      type: RuntimeDefault
VALUES

# A fresh helm has no repository for the cadence dependency (see update-chart-dependencies.sh).
helm repo add cadence https://cadence-workflow.github.io/cadence-charts >/dev/null 2>&1 || true
helm dependency build charts/ace >"$tmp/dep.log" 2>&1 || {
    cat "$tmp/dep.log"
    exit 1
}
helm template ace charts/ace --namespace "$ns" -f "$tmp/values.yaml" >"$tmp/ace.yaml"

# Write each workload to its own file.
awk -v dir="$tmp" '
    function flush() { if (keep) printf "%s", doc > (dir "/obj-" n ".yaml"); close(dir "/obj-" n ".yaml") }
    /^---/ { flush(); n++; doc = ""; keep = 0; next }
    /^kind: (Pod|Deployment|StatefulSet|DaemonSet|ReplicaSet|Job|CronJob)$/ { keep = 1 }
    { doc = doc $0 "\n" }
    END { flush() }
' "$tmp/ace.yaml"

kubectl create ns "$ns" >/dev/null
created=1
kubectl label ns "$ns" pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/warn-version=latest >/dev/null

failed=0
checked=0
for f in "$tmp"/obj-*.yaml; do
    [ -e "$f" ] || continue
    checked=$((checked + 1))
    if ! obj=$(kubectl apply --dry-run=server -n "$ns" -f "$f" -o jsonpath='{.kind}/{.metadata.name}' 2>"$tmp/warn"); then
        failed=1
        echo "FAIL $(grep -m1 '^  name:' "$f")"
        sed 's/^/  /' "$tmp/warn"
        continue
    fi
    warning=$(sed -n 's/^Warning: //p' "$tmp/warn" | grep 'PodSecurity' || true)
    known=""
    for v in "${KNOWN_VIOLATIONS[@]}"; do
        if [[ "$v" == "$obj: "* ]]; then
            known=${v#"$obj: "}
        fi
    done
    if [ "$warning" != "$known" ]; then
        failed=1
        echo "FAIL $obj"
        echo "  got:      ${warning:-no warning}"
        echo "  expected: ${known:-no warning}"
    else
        echo "ok   $obj${known:+ (known violation)}"
    fi
done

if [ "$checked" -eq 0 ]; then
    echo "no workloads rendered"
    exit 1
fi
if [ "$failed" -ne 0 ]; then
    echo "some workloads do not meet the restricted Pod Security Standard"
    exit 1
fi
