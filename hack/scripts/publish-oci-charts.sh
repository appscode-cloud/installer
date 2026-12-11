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

# Packages every chart in charts/ and pushes it to an OCI registry, without ever
# overwriting a chart version that is already in the registry.
#
# Usage: publish-oci-charts.sh <release-version>
#
#   REGISTRY       OCI registry to push to (required), e.g. oci://ghcr.io/appscode-charts
#   DIGESTS_FILE   where to write "<chart> <version> <registry>/<chart>:<version>@<digest>" lines
#                  (default: chart-digests.txt in the current directory)
#   SKIP_PUBLISHED true: skip charts of this release that are already published instead of
#                  failing (only to finish a release whose earlier run failed half-way)
#   PLAIN_HTTP     true: talk plain HTTP to the registry (local testing only)
#
# A chart whose version is not the release version (it was not bumped for this release)
# and that is already published is skipped (with a warning if its content changed). A chart whose version is the release version
# and that is already published fails the run before anything is pushed: published chart
# versions are immutable, so a moved or re-pushed tag must not publish different content
# under the same version. Every chart's registry digest is written to DIGESTS_FILE.

set -eou pipefail

SCRIPT_ROOT=$(realpath "$(dirname "${BASH_SOURCE[0]}")/../..")

if [ $# -ne 1 ] || [ -z "$1" ]; then
    echo "Correct usage: $(basename "${BASH_SOURCE[0]}") <release-version>" >&2
    exit 1
fi
RELEASE_VERSION=${1#v}

REGISTRY=${REGISTRY:?REGISTRY must be set, e.g. oci://ghcr.io/appscode-charts}
REGISTRY=${REGISTRY%/}
DIGESTS_FILE=$(realpath -m "${DIGESTS_FILE:-chart-digests.txt}")
SKIP_PUBLISHED=${SKIP_PUBLISHED:-false}
HELM_FLAGS=()
if [ "${PLAIN_HTTP:-false}" = "true" ]; then
    HELM_FLAGS+=(--plain-http)
fi

OCI_DIR=$(mktemp -d)
# http://redsymbol.net/articles/bash-exit-traps/
function cleanup() {
    rm -rf "$OCI_DIR"
}
trap cleanup EXIT

# Succeeds only if a failed "helm show chart" output is the registry saying that
# <chart>:<version> does not exist. Anything else (local errors, network, auth) is not
# "not published", so that it can never lead to overwriting a published version.
function notPublished() {
    local out=$3
    local ref="${REGISTRY#oci://}/$1:$2"
    local host="${REGISTRY#oci://}"
    host="${host%%/*}"
    # token scope of this chart's repository, URL-encoded: repository%3A<path>%2F<chart>%3Apull
    local repo="${REGISTRY#oci://"$host"}/$1"
    repo="${repo#/}"
    local scope="scope=repository%3A${repo//\//%2F}%3Apull"
    local line
    while IFS= read -r line; do
        case "$line" in
            # the tag is not in the registry: "Error: [failed to perform "FetchReference" on source: ]<ref>: not found"
            *" $ref: not found") return 0 ;;
            # registry error codes for a missing manifest or repository
            *"$ref"*": manifest unknown"* | *"$ref"*": name unknown"*) return 0 ;;
            # GHCR refuses the pull token for a package that does not exist yet (a new chart)
            *"https://$host/token?$scope&"*": response status code 403: denied: "*) return 0 ;;
            *"unexpected status from GET request to https://$host/token?$scope&"*": 403 Forbidden") return 0 ;;
        esac
    done <<<"$out"
    return 1
}

# Prints the digest of <chart>:<version> in the registry, or nothing if it is not there.
# Fails on any other error, so that a registry problem never looks like "not published".
function publishedDigest() {
    local chart=$1
    local version=$2
    local out digest
    if out=$(helm show chart "$REGISTRY/$chart" --version "$version" "${HELM_FLAGS[@]}" 2>&1); then
        digest=$(awk '/^Digest:/ { print $2; exit }' <<<"$out")
        if [ -z "$digest" ]; then
            echo "$REGISTRY/$chart:$version exists but helm did not report its digest" >&2
            return 1
        fi
        echo "$digest"
        return 0
    fi
    if notPublished "$chart" "$version" "$out"; then
        return 0
    fi
    echo "failed to look up $REGISTRY/$chart:$version: $out" >&2
    return 1
}

# GHCR intermittently fails the post-upload tag step with "not found"; retry with backoff.
# Prints the digest of the pushed chart.
function pushWithRetry() {
    local file=$1
    local maxAttempts=5
    local out
    for attempt in $(seq 1 $maxAttempts); do
        if out=$(helm push "$file" "$REGISTRY" "${HELM_FLAGS[@]}" 2>&1); then
            echo "$out" >&2
            awk '/^Digest:/ { print $2; exit }' <<<"$out"
            return 0
        fi
        echo "$out" >&2
        if [ "$attempt" -eq "$maxAttempts" ]; then
            echo "failed to push $file to $REGISTRY after $maxAttempts attempts" >&2
            return 1
        fi
        sleep $((attempt * 5))
    done
}

# Succeeds if the packaged chart's files differ from the published <chart>:<version>
# (or the published chart cannot be pulled to compare).
function contentDiffers() {
    local file=$1
    local chart=$2
    local version=$3
    local tmp
    tmp=$(mktemp -d)
    mkdir -p "$tmp/local" "$tmp/published" "$tmp/pull"
    tar -xzf "$file" -C "$tmp/local"
    if ! helm pull "$REGISTRY/$chart" --version "$version" -d "$tmp/pull" "${HELM_FLAGS[@]}" >/dev/null 2>&1; then
        rm -rf "$tmp"
        return 0
    fi
    tar -xzf "$tmp"/pull/*.tgz -C "$tmp/published"
    local rc=1
    if ! diff -r -q "$tmp/local" "$tmp/published" >/dev/null; then
        rc=0
    fi
    rm -rf "$tmp"
    return $rc
}

for dir in "$SCRIPT_ROOT"/charts/*/; do
    helm package "$dir" -d "$OCI_DIR" >/dev/null
done

# Check every chart before pushing any, so that a refused release publishes nothing.
to_push=()
digests=()
conflicts=()
for file in "$OCI_DIR"/*.tgz; do
    meta=$(helm show chart "$file")
    chart=$(awk '/^name:/ { print $2; exit }' <<<"$meta")
    version=$(awk '/^version:/ { print $2; exit }' <<<"$meta")
    digest=$(publishedDigest "$chart" "$version")
    if [ -z "$digest" ]; then
        to_push+=("$file|$chart|$version")
    elif [ "${version#v}" = "$RELEASE_VERSION" ] && [ "$SKIP_PUBLISHED" != "true" ]; then
        conflicts+=("$chart:$version")
    else
        if contentDiffers "$file" "$chart" "$version"; then
            echo "::warning::$REGISTRY/$chart:$version is already published ($digest) with different content; not pushing it again. Bump the chart version to publish the change."
        else
            echo "$REGISTRY/$chart:$version is already published ($digest); not pushing it again"
        fi
        digests+=("$chart $version $REGISTRY/$chart:$version@$digest")
    fi
done

if [ ${#conflicts[@]} -gt 0 ]; then
    for c in "${conflicts[@]}"; do
        echo "::error::$REGISTRY/$c is already published; a released chart version is never published again. Release a new version instead." >&2
    done
    exit 1
fi

for item in ${to_push[@]+"${to_push[@]}"}; do
    IFS='|' read -r file chart version <<<"$item"
    digest=$(pushWithRetry "$file")
    if [ -z "$digest" ]; then
        echo "helm push did not report a digest for $chart:$version" >&2
        exit 1
    fi
    digests+=("$chart $version $REGISTRY/$chart:$version@$digest")
done

printf '%s\n' "${digests[@]}" | sort >"$DIGESTS_FILE"
echo "Wrote ${#digests[@]} chart digests to $DIGESTS_FILE (${#to_push[@]} pushed by this run)"
