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

set -eou pipefail

FLUX2_CHART_VERSION=${FLUX2_CHART_VERSION:-2.19.1}
# Same version as sigs.k8s.io/gateway-api in go.mod.
GATEWAY_API_VERSION=${GATEWAY_API_VERSION:-v1.4.1}

# Installer charts render Flux HelmRepository/HelmRelease objects but do not ship their CRDs.
# Only the CRDs are applied, so the HelmReleases are not reconciled inside the test cluster.
applyFluxCRDs() {
    helm template flux2 oci://ghcr.io/appscode-charts/flux2 \
        --version ${FLUX2_CHART_VERSION} \
        --show-only templates/helm-controller.crds.yaml \
        --show-only templates/source-controller.crds.yaml |
        kubectl apply --server-side -f -
}

# akp-prereqs renders an HTTPRoute for the Gateway made by the ace chart, which is installed after it.
applyGatewayAPICRDs() {
    kubectl apply --server-side -f https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml
}

for dir in charts/*/; do
    dir=${dir%*/}
    dir=${dir##*/}
    num_files=$(find charts/${dir}/templates -type f | wc -l)
    echo $dir
    if [ $num_files -le 1 ] ||
        [[ "$dir" = "acaas" ]] ||
        [[ "$dir" = "accounts-ui" ]] ||
        [[ "$dir" = "ace" ]] ||
        [[ "$dir" = "billing" ]] ||
        [[ "$dir" = "catalog-manager" ]] ||
        [[ "$dir" = "dns-proxy" ]] ||
        [[ "$dir" = "gh-ci-webhook" ]] ||
        [[ "$dir" = "grafana" ]] ||
        [[ "$dir" = "learn-ui" ]] ||
        [[ "$dir" = "license-proxyserver-manager" ]] ||
        [[ "$dir" = "marketplace-api" ]] ||
        [[ "$dir" = "offline-license-server" ]] ||
        [[ "$dir" = "opscenter-features" ]] ||
        [[ "$dir" = "outbox-syncer" ]] ||
        [[ "$dir" = "platform-api" ]] ||
        [[ "$dir" = "platform-links" ]] ||
        [[ "$dir" = "platform-ui" ]] ||
        [[ "$dir" = "selfhost-api" ]] ||
        [[ "$dir" = "service-backend" ]] ||
        [[ "$dir" = "service-gateway-presets" ]] ||
        [[ "$dir" = "service-provider" ]] ||
        [[ "$dir" = "service-vault" ]] ||
        [[ "$dir" = "patch-console" ]] ||
        [[ "$dir" = "patch-console-agent" ]] ||
        [[ "$dir" = "smtprelay" ]] ||
        [[ "$dir" = "trust-console" ]] ||
        [[ "$dir" = "trust-console-agent" ]] ||
        [[ "$dir" = "website" ]]; then
        make ct CT_COMMAND=lint TEST_CHARTS=charts/$dir
    elif [[ "$dir" = "cert-manager-webhook-ace" ]]; then
        make ct TEST_CHARTS=charts/$dir || true
    else
        ns=app-$(date +%s | head -c 6)
        ct_cleanup=true
        kubectl create ns $ns
        kubectl label ns $ns pod-security.kubernetes.io/enforce=restricted
        # make ct runs `kubectl delete crds --all` when CT_CLEANUP=true, which would drop the Flux CRDs.
        if [[ "$dir" = "ace-installer" ]] || [[ "$dir" = "akp-installer" ]] || [[ "$dir" = "akp-installer-certified" ]]; then
            applyFluxCRDs
            ct_cleanup=false
        fi
        if [[ "$dir" = "akp-prereqs" ]]; then
            kubectl delete crds --all
            applyGatewayAPICRDs
            ct_cleanup=false
        fi
        if [[ "$dir" = "service-gateway" ]]; then
            kubectl delete crds --all
            bash ./hack/scripts/install-gateway-crds.sh
            ct_cleanup=false
        fi
        if [[ "$dir" = "casdoor" ]]; then
            kubectl apply -n $ns -f hack/kubernetes/ct-postgres.yaml
        fi
        if [[ "$dir" = "akp-installer-certified" ]]; then
            helm install -n $ns akp-installer-certified-crds charts/akp-installer-certified-crds
        fi
        make ct TEST_CHARTS=charts/$dir KUBE_NAMESPACE=$ns CT_CLEANUP=$ct_cleanup
        kubectl patch $(kubectl get gatewayclass -o name) -p '{"metadata":{"finalizers":null}}' --type=merge || true
        kubectl delete gatewayclass -A --all || true
        kubectl delete ns $ns || true
    fi
done
