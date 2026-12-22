#!/bin/bash
# Build the Flatpak into an unsigned OSTree repository with flatpak-builder.
#
# Usage: scripts/build.sh [REPO_DIR [BUILD_DIR]]
#
# Extra flatpak-builder options can be passed in FLATPAK_BUILDER_ARGS, e.g.
# FLATPAK_BUILDER_ARGS=--user for a local build.
set -euo pipefail

cd "$(dirname "$0")/.."

repo=${1:-repo}
builddir=${2:-builddir}

# shellcheck disable=SC2086 # deliberately split into separate options
flatpak-builder \
    --force-clean \
    --disable-rofiles-fuse \
    --install-deps-from=flathub \
    --arch=x86_64 \
    --repo="$repo" \
    ${FLATPAK_BUILDER_ARGS:-} \
    "$builddir" \
    org.andbible.AndBible.yml
