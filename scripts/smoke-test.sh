#!/bin/bash
# Install the application from a freshly built site directory, exactly as a
# user would (signed repository, published key), and check that the upstream
# launcher brings the JVM up inside the sandbox.
#
# Usage: scripts/smoke-test.sh SITE_DIR
set -euo pipefail

app_id=org.andbible.AndBible
src=$(cd "$(dirname "$0")/.." && pwd)
site=$(cd "${1:?usage: smoke-test.sh SITE_DIR}" && pwd)
remote=andbible-smoke-test

release=$(grep -m 1 -o '<release version="[^"]*"' "$src/$app_id.metainfo.xml")
version=$(cut -d '"' -f 2 <<< "$release")

flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak remote-delete --user --force "$remote" 2>/dev/null || true
flatpak remote-add --user --gpg-import="$site/andbible-flatpak.gpg" "$remote" "file://$site/repo"
flatpak install --user -y --noninteractive "$remote" "$app_id//stable"

# Without a display the application logs its version and then gives up; that
# is enough to prove that the launcher, the bundled Java runtime and the
# relocated class path work together.
log=$(flatpak run --nosocket=x11 --nosocket=wayland --command=sh "$app_id" -c '
    unset DISPLAY WAYLAND_DISPLAY
    timeout 120 andbible 2>&1
    echo "exit status: $?"' || true)
printf '%s\n' "$log" | grep -v '^Fontconfig' | tail -n 20
if ! grep -q "Startup: Version: $version\$" <<< "$log"; then
    echo "AndBible $version did not start inside the sandbox." >&2
    exit 1
fi

flatpak uninstall --user -y --noninteractive "$app_id"
flatpak remote-delete --user --force "$remote"
echo "Smoke test passed for AndBible $version."
