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

# Runs the OLM bundle of this checkout on a kind cluster and takes the sample
# CR through install, upgrade and uninstall with the RBAC the bundle ships.
#
#   kind create cluster --name akp-olm
#   KIND_CLUSTER=akp-olm OPERATOR_SDK=/path/to/operator-sdk ./hack/scripts/olm-e2e.sh
#
# The installer renders Flux HelmRepository and HelmRelease objects. Only the
# Flux CRDs are applied, so the HelmReleases are not reconciled. No license is
# needed for that.

set -eou pipefail

KIND_CLUSTER=${KIND_CLUSTER:-akp-olm}
OPERATOR_SDK=${OPERATOR_SDK:-operator-sdk}
FLUX2_CHART_VERSION=${FLUX2_CHART_VERSION:-2.19.1}
OPERATOR_NS=akp-installer-system
APP_NS=akp-e2e
CR=akpinstaller-sample
REGISTRY=$KIND_CLUSTER-registry
OPERATOR_IMG=localhost/akp-installer:e2e

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
WORKDIR=$(mktemp -d)
export KUBECONFIG=$WORKDIR/kubeconfig

# only the JSON and klog lines, without anything that looks like key material.
# client-go reports denied list and watch calls in klog lines.
operator_logs() {
    kubectl logs -n $OPERATOR_NS deployment/akp-installer-controller-manager -c manager |
        { grep -E '^([{]|[IWEF][0-9]{4} )' || true; } | sed -E 's#[A-Za-z0-9+/=]{64,}#<redacted>#g'
}

cleanup() {
    rc=$?
    if [ $rc -ne 0 ] && [ -s "$KUBECONFIG" ]; then
        set +e
        kubectl get akpinstallers $CR -n $APP_NS -o jsonpath='{.status.conditions}{"\n"}'
        kubectl get csv,installplan -n $OPERATOR_NS
        kubectl get pods -A
        kubectl get events -n $APP_NS --sort-by=.lastTimestamp
        kubectl logs -n $APP_NS -l "app.kubernetes.io/instance=$CR" --all-containers --tail=50
        operator_logs | tail -n 100
    fi
    docker rm -f "$REGISTRY" >/dev/null 2>&1
    rm -rf "$WORKDIR"
    exit $rc
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

condition() {
    kubectl get akpinstallers $CR -n $APP_NS -o jsonpath="{.status.conditions[?(@.type=='$1')].$2}"
}

# waits for the Deployed condition to get the given reason, stops on RBAC errors
wait_release() {
    for _ in $(seq 120); do
        [ "$(condition Deployed reason)" != "$1" ] || return 0
        if condition ReleaseFailed message | grep forbidden ||
            condition Irreconcilable message | grep forbidden; then
            break
        fi
        sleep 5
    done
    fail "release did not reach $1"
}

wait_available() {
    kubectl wait -n $APP_NS deployment --for=condition=Available --timeout=5m \
        -l "app.kubernetes.io/instance=$CR,app.kubernetes.io/name=$1"
}

check_forbidden() {
    # not a pipeline into grep -m: with pipefail a SIGPIPE would hide the match
    found=$(operator_logs | { grep forbidden || true; })
    [ -z "$found" ] || fail "forbidden errors in the operator log: $(head -n5 <<<"$found")"
}

has_release() {
    [ -n "$(kubectl get helmreleases.helm.toolkit.fluxcd.io -n $APP_NS -o name --field-selector metadata.name="$1")" ]
}

kind get kubeconfig --name "$KIND_CLUSTER" >"$KUBECONFIG"

# the operator image, built from this checkout
helm dependency update charts/akp-installer
docker build -t $OPERATOR_IMG .
kind load docker-image $OPERATOR_IMG --name "$KIND_CLUSTER"

# a throwaway registry for the bundle image
docker run -d --name "$REGISTRY" --network kind -p 127.0.0.1::5000 registry:2.8.3 >/dev/null
addr=$(docker inspect -f '{{.NetworkSettings.Networks.kind.IPAddress}}' "$REGISTRY"):5000
push_addr=$(docker port "$REGISTRY" 5000/tcp)
for node in $(kind get nodes --name "$KIND_CLUSTER"); do
    docker exec "$node" mkdir -p "/etc/containerd/certs.d/$addr"
    echo "[host.\"http://$addr\"]" | docker exec -i "$node" cp /dev/stdin "/etc/containerd/certs.d/$addr/hosts.toml"
done

# the checked in bundle, pointed at the image built above
cp -r bundle bundle.Dockerfile "$WORKDIR"
csv=$WORKDIR/bundle/manifests/akp-installer.clusterserviceversion.yaml
sed -i "s#image: ghcr.io/appscode/akp-installer:.*#image: $OPERATOR_IMG#" "$csv"
grep -q "image: $OPERATOR_IMG" "$csv" || fail "operator image not found in the CSV"
docker build -q -f "$WORKDIR/bundle.Dockerfile" -t "$push_addr/bundle:e2e" "$WORKDIR"
docker push -q "$push_addr/bundle:e2e"

"$OPERATOR_SDK" olm install --version v0.46.0 --timeout 5m
kubectl create namespace $OPERATOR_NS
"$OPERATOR_SDK" run bundle "$addr/bundle:e2e" --use-http -n $OPERATOR_NS --timeout 10m
kubectl wait -n $OPERATOR_NS deployment --all --for=condition=Available --timeout=5m

# a prerequisite of the chart, which does not ship the Flux CRDs
helm template flux2 oci://ghcr.io/appscode-charts/flux2 \
    --version "$FLUX2_CHART_VERSION" \
    --show-only templates/helm-controller.crds.yaml \
    --show-only templates/source-controller.crds.yaml |
    kubectl apply --server-side -f -

kubectl create namespace $APP_NS
kubectl apply -n $APP_NS --dry-run=server -f config/samples/installer_v1_akpinstaller.yaml
kubectl apply -n $APP_NS -f config/samples/installer_v1_akpinstaller.yaml

echo "install"
wait_release InstallSuccessful
wait_available regcache
check_forbidden
has_release reloader || fail "HelmRelease reloader was not created"
! has_release stash-presets || fail "HelmRelease stash-presets exists before it is enabled"

echo "upgrade: removes one HelmRelease, adds another and runs the hooks again"
kubectl patch akpinstallers $CR -n $APP_NS --type=merge \
    -p '{"spec":{"helm":{"releases":{"reloader":{"enabled":false},"stash-presets":{"enabled":true}}}}}'
wait_release UpgradeSuccessful
wait_available regcache
check_forbidden
# Helm does not report a delete that fails during an upgrade, so look at the objects
! has_release reloader || fail "HelmRelease reloader was not removed"
has_release stash-presets || fail "HelmRelease stash-presets was not created"

echo "uninstall"
kubectl delete akpinstallers $CR -n $APP_NS --timeout=5m
check_forbidden
# the claim stays in Terminating until the regcache pod is gone
kubectl wait -n $APP_NS persistentvolumeclaims -l app.kubernetes.io/instance=$CR --for=delete --timeout=2m
left=$(
    kubectl get helmreleases.helm.toolkit.fluxcd.io,helmrepositories.source.toolkit.fluxcd.io,clusterchartpresets -A -o name
    kubectl get deployments,services,secrets,configmaps,persistentvolumeclaims,jobs,serviceaccounts,clusterroles,clusterrolebindings \
        -A -o name -l app.kubernetes.io/instance=$CR
    kubectl get secrets -n $APP_NS -o name -l owner=helm,name=$CR
)
[ -z "$left" ] || fail "left after uninstall: $left"

echo "PASS"
