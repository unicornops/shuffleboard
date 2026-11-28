#!/usr/bin/env bash
# Checks that every place naming the Sparkle version agrees (#209):
#   - the project's package requirement (exactVersion in project.pbxproj),
#   - the lockfile Xcode builds from (Package.resolved, committed; builds use -disableAutomaticPackageResolution),
#   - SPARKLE_VERSION in release-please.yml, whose sign_update signs the update for the appcast.
# Dependabot updates the first two; SPARKLE_VERSION and SPARKLE_SHA256 have to be updated by hand in the same PR.
#
#   scripts/check-sparkle-version.sh            the versions only (no network)
#   scripts/check-sparkle-version.sh --online   also that the pinned revision is the upstream tag's commit, and that
#                                               SPARKLE_SHA256 is the checksum of that version's release tarball
set -euo pipefail

cd "$(dirname "$0")/.."
PBXPROJ=Shuffleboard.xcodeproj/project.pbxproj
RESOLVED=Shuffleboard.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
WORKFLOW=.github/workflows/release-please.yml
REPO=https://github.com/sparkle-project/Sparkle

failed=0
fail() {
    echo "::error::$*" >&2
    failed=1
}

# The requirement in the XCRemoteSwiftPackageReference "Sparkle" block.
project_kind=$(sed -n '/XCRemoteSwiftPackageReference "Sparkle" \*\/ = {/,/};/s/^[[:space:]]*kind = \([^;]*\);/\1/p' "$PBXPROJ")
project_version=$(sed -n '/XCRemoteSwiftPackageReference "Sparkle" \*\/ = {/,/};/s/^[[:space:]]*version = \([^;]*\);/\1/p' "$PBXPROJ")
[ "$project_kind" = exactVersion ] || fail "$PBXPROJ: Sparkle's requirement is \"${project_kind:-missing}\", expected exactVersion"

[ -f "$RESOLVED" ] || {
    echo "::error::$RESOLVED is missing: resolve the packages in Xcode (File > Packages > Resolve Package Versions) and commit it" >&2
    exit 1
}
resolved_version=$(jq -r '.pins[] | select(.identity == "sparkle") | .state.version // empty' "$RESOLVED")
resolved_revision=$(jq -r '.pins[] | select(.identity == "sparkle") | .state.revision // empty' "$RESOLVED")
other_pins=$(jq -r '[.pins[] | select(.identity != "sparkle") | .identity] | join(", ")' "$RESOLVED")
[ -z "$other_pins" ] || fail "$RESOLVED pins packages other than Sparkle ($other_pins): update this check"

workflow_version=$(sed -n 's/^[[:space:]]*SPARKLE_VERSION:[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$WORKFLOW")
workflow_sha256=$(sed -n 's/^[[:space:]]*SPARKLE_SHA256:[[:space:]]*\([0-9a-f]*\).*/\1/p' "$WORKFLOW")

echo "Sparkle in $PBXPROJ:  ${project_version:-missing}"
echo "Sparkle in $RESOLVED: ${resolved_version:-missing} (${resolved_revision:-no revision})"
echo "Sparkle in $WORKFLOW: ${workflow_version:-missing}"

[ -n "$project_version" ] || fail "No Sparkle version in $PBXPROJ"
[ -n "$resolved_version" ] || fail "No Sparkle version in $RESOLVED"
[ -n "$resolved_revision" ] || fail "No Sparkle revision in $RESOLVED"
[ -n "$workflow_version" ] || fail "No SPARKLE_VERSION in $WORKFLOW"
[ -n "$workflow_sha256" ] || fail "No SPARKLE_SHA256 in $WORKFLOW"
if [ "$project_version" != "$resolved_version" ]; then
    fail "$PBXPROJ requires Sparkle $project_version but $RESOLVED has $resolved_version: resolve the packages in Xcode and commit $RESOLVED"
fi
if [ "$workflow_version" != "$resolved_version" ]; then
    fail "SPARKLE_VERSION in $WORKFLOW is $workflow_version but $RESOLVED has $resolved_version: update SPARKLE_VERSION and SPARKLE_SHA256 (sha256 of Sparkle-$resolved_version.tar.xz)"
fi
[ "$failed" = 0 ] || exit 1

if [ "${1:-}" = --online ]; then
    # A tag may be annotated: its ^{} line is the commit. Sparkle's are lightweight, so there's only the one.
    tag_commit=$(git ls-remote "$REPO" "refs/tags/$resolved_version" "refs/tags/$resolved_version^{}" |
        awk '{ commit = $1 } $2 ~ /\^\{\}$/ { peeled = $1 } END { print (peeled != "" ? peeled : commit) }')
    echo "Sparkle's tag $resolved_version upstream: ${tag_commit:-missing}"
    if [ "$tag_commit" != "$resolved_revision" ]; then
        fail "$RESOLVED pins Sparkle $resolved_version at $resolved_revision, but the upstream tag is at ${tag_commit:-nothing}"
    fi

    tarball=$(mktemp)
    trap 'rm -f "$tarball"' EXIT
    curl -fsSL --retry 3 --retry-all-errors -o "$tarball" \
        "$REPO/releases/download/$resolved_version/Sparkle-$resolved_version.tar.xz"
    if command -v sha256sum >/dev/null; then
        actual_sha256=$(sha256sum "$tarball" | cut -d' ' -f1)
    else
        actual_sha256=$(shasum -a 256 "$tarball" | cut -d' ' -f1)
    fi
    echo "Sparkle-$resolved_version.tar.xz: sha256 $actual_sha256"
    if [ "$actual_sha256" != "$workflow_sha256" ]; then
        fail "SPARKLE_SHA256 in $WORKFLOW is $workflow_sha256, but Sparkle-$resolved_version.tar.xz's is $actual_sha256"
    fi
    [ "$failed" = 0 ] || exit 1
fi

echo "Sparkle versions agree"
