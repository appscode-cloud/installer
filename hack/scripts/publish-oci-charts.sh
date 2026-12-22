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

# Packages every chart in charts/ and publishes it to an OCI registry.
#
# Usage: publish-oci-charts.sh <release-version>
#
#   REGISTRY      OCI registry to push to (required), e.g. oci://ghcr.io/appscode-charts
#   DIGESTS_FILE  where to write one line per chart (default: chart-digests.txt in the
#                 current directory):
#                 "<chart> <version> <registry>/<chart>:<version>@<digest> <status>"
#   PLAIN_HTTP    true: talk plain HTTP to the registry (local testing only)
#
# What happens to a chart depends on what the registry has for its <chart>:<version>:
#   nothing                                    pushed            status "new"
#   the same files                             left alone        status "unchanged"
#   other files, version is <release-version>  pushed over it    status "replaces <old digest>"
#   other files, any other version             left alone        status "not-bumped"
# A release tag may be moved and published again, so the charts of the release are
# overwritten if their files changed. Charts that were not bumped for it never are.
#
# Every chart is looked up, and compared if it is published, before any is pushed; if that
# fails for one chart, the run fails with nothing pushed. DIGESTS_FILE gets each chart as
# soon as it is pushed, so that a run that fails half-way still says what it published;
# running it again finishes the release.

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
HELM_FLAGS=()
if [ "${PLAIN_HTTP:-false}" = "true" ]; then
    HELM_FLAGS+=(--plain-http)
fi

OCI_DIR=$(mktemp -d)
# http://redsymbol.net/articles/bash-exit-traps/
function cleanup() {
    rm -rf "$OCI_DIR"
    if [ -f "$DIGESTS_FILE" ]; then
        sort -o "$DIGESTS_FILE" "$DIGESTS_FILE"
    fi
}
trap cleanup EXIT
# never leave the list of an earlier run behind
rm -f "$DIGESTS_FILE"

# Succeeds only if a failed "helm show chart" output is the registry saying that
# <chart>:<version> does not exist. Anything else (local errors, network, auth) is not
# "not published", so that a failed lookup can never lead to a push.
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

# Prints "same" or "different": the files of the packaged chart against those of the
# published <chart>:<version>. Fails if they cannot be compared, so that a failed pull never
# leads to a push. The .tgz files are not compared byte for byte: not every helm build
# packages reproducibly, and "helm dependency update" stamps a new "generated:" time into a
# Chart.lock that it has to rewrite, so that line is ignored.
function compareWithPublished() {
    local file=$1
    local chart=$2
    local version=$3
    local tmp="$OCI_DIR/compare"
    local out rc=0
    rm -rf "$tmp"
    mkdir -p "$tmp/local" "$tmp/published" "$tmp/pull" || return 1
    if ! out=$(helm pull "$REGISTRY/$chart" --version "$version" -d "$tmp/pull" "${HELM_FLAGS[@]}" 2>&1); then
        echo "failed to pull $REGISTRY/$chart:$version to compare it: $out" >&2
        return 1
    fi
    tar -xzf "$file" -C "$tmp/local" &&
        tar -xzf "$tmp"/pull/*.tgz -C "$tmp/published" &&
        find "$tmp" -name Chart.lock -exec sed -i '/^generated: /d' {} + || return 1
    diff -r -q "$tmp/local" "$tmp/published" >/dev/null || rc=$?
    case $rc in
        0) echo same ;;
        1) echo different ;;
        *) return 1 ;;
    esac
}

for dir in "$SCRIPT_ROOT"/charts/*/; do
    helm package "$dir" -d "$OCI_DIR" >/dev/null
done

# Look up and compare every chart before pushing any, so that a failure publishes nothing.
to_push=()
kept=()
for file in "$OCI_DIR"/*.tgz; do
    meta=$(helm show chart "$file")
    chart=$(awk '/^name:/ { print $2; exit }' <<<"$meta")
    version=$(awk '/^version:/ { print $2; exit }' <<<"$meta")
    digest=$(publishedDigest "$chart" "$version")
    if [ -z "$digest" ]; then
        to_push+=("$file|$chart|$version|")
        continue
    fi
    state=$(compareWithPublished "$file" "$chart" "$version")
    if [ "$state" = same ]; then
        echo "$REGISTRY/$chart:$version is already published with the same files ($digest); leaving it"
        kept+=("$chart $version $REGISTRY/$chart:$version@$digest unchanged")
    elif [ "${version#v}" = "$RELEASE_VERSION" ]; then
        to_push+=("$file|$chart|$version|$digest")
    else
        echo "::warning::$REGISTRY/$chart:$version is already published ($digest) with different files; not pushing it, as $version is not the release version. Bump the chart version to publish the change."
        kept+=("$chart $version $REGISTRY/$chart:$version@$digest not-bumped")
    fi
done

: >"$DIGESTS_FILE"
for line in ${kept[@]+"${kept[@]}"}; do
    echo "$line" >>"$DIGESTS_FILE"
done

for item in ${to_push[@]+"${to_push[@]}"}; do
    IFS='|' read -r file chart version old <<<"$item"
    ref="$REGISTRY/$chart:$version"
    if ! digest=$(pushWithRetry "$file") || [ -z "$digest" ]; then
        echo "$chart $version $ref push-failed${old:+, was $old}" >>"$DIGESTS_FILE"
        echo "::error::could not publish $ref" >&2
        exit 1
    fi
    status=new
    if [ -n "$old" ]; then
        status="replaces $old"
        echo "published $ref again: $old -> $digest"
    fi
    echo "$chart $version $ref@$digest $status" >>"$DIGESTS_FILE"
done

echo "Wrote $(wc -l <"$DIGESTS_FILE") chart digests to $DIGESTS_FILE (${#to_push[@]} pushed by this run)"
