#!/bin/bash
# Turn an unsigned build into the signed, self-contained web site which is
# published on GitHub Pages: an OSTree repository holding just the
# application, the .flatpakrepo and .flatpakref descriptors and a landing
# page.
#
# Usage: scripts/make-site.sh BUILD_REPO SITE_DIR
#
# Environment:
#   GNUPGHOME          GnuPG home containing the secret signing key
#   FLATPAK_REPO_URL   public URL of the site, without a trailing slash
#   GITHUB_REPOSITORY  owner/name of the packaging repository
set -euo pipefail

app_id=org.andbible.AndBible
branch=stable
arch=x86_64
ref=app/$app_id/$arch/$branch
title='AndBible (unofficial Flatpak)'
comment='Unofficial Flatpak repository for AndBible'
description='The AndBible desktop application, repackaged as a Flatpak from the official Linux build.'

src=$(cd "$(dirname "$0")/.." && pwd)
build_repo=${1:?usage: make-site.sh BUILD_REPO SITE_DIR}
site=${2:?usage: make-site.sh BUILD_REPO SITE_DIR}
: "${GNUPGHOME:?GNUPGHOME must point to the signing keyring}"
: "${FLATPAK_REPO_URL:?FLATPAK_REPO_URL must be set}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be set}"
url=${FLATPAK_REPO_URL%/}

fingerprint_of() {
    awk -F: '$1 == "fpr" { print $10; exit }'
}

# Sign only with the key whose public half is committed in keys/, so that a
# wrong secret cannot silently lock existing users out of updates.
expected=$(gpg --batch --show-keys --with-colons "$src/keys/andbible-flatpak.asc" | fingerprint_of)
key=$(gpg --batch --list-secret-keys --with-colons | fingerprint_of)
if [ -z "$key" ] || [ "$key" != "$expected" ]; then
    echo "The signing key (${key:-none}) is not keys/andbible-flatpak.asc ($expected)." >&2
    exit 1
fi

rm -rf "$site"
mkdir -p "$site"
ostree init --repo="$site/repo" --mode=archive-z2

# Publish the application ref and nothing else from the build repository.
ostree pull-local --repo="$site/repo" "$build_repo" "$ref"
commit=$(ostree rev-parse --repo="$site/repo" "$ref")

flatpak build-sign --gpg-sign="$key" --gpg-homedir="$GNUPGHOME" \
    --arch="$arch" "$site/repo" "$app_id" "$branch"
detached=$(ostree show --repo="$site/repo" --list-detached-metadata-keys "$commit")
grep -qx 'ostree.gpgsigs' <<< "$detached"

# Static deltas would double the size of the site, which has to stay well
# below the 1 GB limit of GitHub Pages; the application is only a few
# hundred objects, so plain object downloads are fine.
flatpak build-update-repo --gpg-sign="$key" --gpg-homedir="$GNUPGHOME" \
    --title="$title" --comment="$comment" --description="$description" \
    --homepage="https://github.com/$GITHUB_REPOSITORY" \
    --icon="$url/icon.png" --default-branch="$branch" \
    "$site/repo"
ostree fsck --repo="$site/repo" --quiet
rm -rf "$site/repo/tmp/cache"

gpg --batch --export "$key" > "$site/andbible-flatpak.gpg"
gpg_key=$(base64 --wrap=0 < "$site/andbible-flatpak.gpg")
# The newest release comes first in the metainfo file.
release=$(grep -m 1 -o '<release version="[^"]*"' "$src/org.andbible.AndBible.metainfo.xml")
version=$(cut -d '"' -f 2 <<< "$release")
test -n "$version"
fingerprint=$(printf '%s' "$key" | sed 's/..../& /g; s/ $//')
updated=$(date -u +%Y-%m-%d)

expand() {
    # None of the values can contain "|" or "&": URLs, base64 and digits.
    sed -e "s|@FLATPAK_REPO_URL@|$url|g" \
        -e "s|@GITHUB_REPOSITORY@|$GITHUB_REPOSITORY|g" \
        -e "s|@GPG_KEY@|$gpg_key|g" \
        -e "s|@FINGERPRINT@|$fingerprint|g" \
        -e "s|@VERSION@|$version|g" \
        -e "s|@UPDATED@|$updated|g" \
        "$1" > "$2"
    if grep -q '@[A-Z_]*@' "$2"; then
        echo "Unexpanded placeholder in $2" >&2
        exit 1
    fi
}
expand "$src/andbible.flatpakrepo.in" "$site/andbible.flatpakrepo"
expand "$src/org.andbible.AndBible.flatpakref.in" "$site/$app_id.flatpakref"
expand "$src/site/index.html.in" "$site/index.html"

ostree cat --repo="$site/repo" "$ref" \
    "/files/share/icons/hicolor/512x512/apps/$app_id.png" > "$site/icon.png"
# Everything has to be world-readable for GitHub Pages; the lock file is of
# no use to HTTP clients.
rm -f "$site/repo/.lock"
chmod -R a+rX "$site"

test -s "$site/repo/summary"
test -s "$site/repo/summary.sig"
test -s "$site/icon.png"
if [ -n "$(find "$site" -type l -print -quit)" ]; then
    echo "The site must not contain symbolic links." >&2
    exit 1
fi

echo "Site for AndBible $version (commit $commit) is ready in $site:"
du -sh "$site"
