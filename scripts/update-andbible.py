#!/usr/bin/python3
"""Point the Flatpak manifest at the latest stable AndBible release.

The script asks GitHub for the latest (non-prerelease) release of
AndBible, downloads its Linux x86-64 tarball to compute the checksum and to
read the version number from it, and then rewrites the archive source in
the manifest and adds a release entry to the metainfo file.

It prints what it did and, when run in GitHub Actions, sets the outputs
``changed``, ``version`` and ``tag``.  Only the standard library is used.
"""

import argparse
import hashlib
import json
import os
import re
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

UPSTREAM = "AndBible/and-bible"
ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "org.andbible.AndBible.yml"
METAINFO = ROOT / "org.andbible.AndBible.metainfo.xml"
CFG_MEMBER = "andbible/lib/app/andbible.cfg"
KEPT_RELEASES = 10

SOURCE_RE = re.compile(
    r"(?P<url>url: https://github\.com/AndBible/and-bible/releases/download/"
    r"production-(?P<build>\d+)/\S+)\n"
    r"(?P<indent>\s+)sha256: (?P<sha256>[0-9a-f]{64})"
)
RELEASE_RE = re.compile(r"^ {4}<release version=.*?</release>\n", re.M | re.S)


def api(path):
    request = urllib.request.Request(
        f"https://api.github.com/repos/{UPSTREAM}/{path}",
        headers={
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
        },
    )
    token = os.environ.get("GITHUB_TOKEN")
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.load(response)


def fetch(url, target):
    """Download url into the open file target, return the SHA-256 digest."""
    digest = hashlib.sha256()
    with urllib.request.urlopen(url, timeout=120) as response:
        while chunk := response.read(1 << 20):
            digest.update(chunk)
            target.write(chunk)
    target.flush()
    return digest.hexdigest()


def version_in_tarball(path):
    """Read the application version from the launcher configuration."""
    with tarfile.open(path, "r:gz") as archive:
        for member in archive:
            if member.name == CFG_MEMBER and member.isfile():
                cfg = archive.extractfile(member).read().decode("utf-8")
                break
        else:
            raise SystemExit(f"{CFG_MEMBER} is missing from the tarball")
    found = re.search(r"^java-options=-Dandbible\.version=(\d+(?:\.\d+)+)$", cfg, re.M)
    if not found:
        raise SystemExit("no andbible.version in the launcher configuration")
    return found.group(1)


def set_outputs(**outputs):
    path = os.environ.get("GITHUB_OUTPUT")
    if path:
        with open(path, "a", encoding="utf-8") as stream:
            for name, value in outputs.items():
                stream.write(f"{name}={value}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--tag",
        help="use this release tag (production-N) instead of the latest one",
    )
    args = parser.parse_args()

    manifest = MANIFEST.read_text(encoding="utf-8")
    sources = list(SOURCE_RE.finditer(manifest))
    if len(sources) != 1:
        raise SystemExit("cannot find the AndBible archive source in the manifest")
    current = sources[0]

    release = api(f"releases/tags/{args.tag}" if args.tag else "releases/latest")
    tag = release["tag_name"]
    tagged = re.fullmatch(r"production-(\d+)", tag)
    if not tagged or release.get("prerelease") or release.get("draft"):
        raise SystemExit(f"{tag} is not a stable AndBible release")
    build = int(tagged.group(1))

    if not args.tag and build <= int(current["build"]):
        print(f"Nothing to do, the manifest already has build {current['build']}.")
        set_outputs(changed="false")
        return

    name = f"andbible-desktop-{tag}-linux-x64.tar.gz"
    assets = [asset for asset in release["assets"] if asset["name"] == name]
    if len(assets) != 1:
        raise SystemExit(f"release {tag} has no asset called {name}")
    asset = assets[0]
    url = asset["browser_download_url"]
    if url != f"https://github.com/{UPSTREAM}/releases/download/{tag}/{name}":
        raise SystemExit(f"unexpected download URL: {url}")

    with tempfile.NamedTemporaryFile(suffix=".tar.gz") as tarball:
        print(f"Downloading {url} ...")
        sha256 = fetch(url, tarball)
        version = version_in_tarball(tarball.name)
    announced = asset.get("digest")
    if announced and announced != f"sha256:{sha256}":
        raise SystemExit(f"checksum mismatch: GitHub says {announced}, got {sha256}")
    if not version.endswith(f".{build}"):
        raise SystemExit(f"version {version} does not belong to {tag}")

    manifest = (
        manifest[: current.start()]
        + f"url: {url}\n{current['indent']}sha256: {sha256}"
        + manifest[current.end() :]
    )

    metainfo = METAINFO.read_text(encoding="utf-8")
    if f'<release version="{version}"' not in metainfo:
        entry = (
            f'    <release version="{version}" date="{release["published_at"][:10]}" type="stable">\n'
            f'      <url type="details">https://github.com/{UPSTREAM}/releases/tag/{tag}</url>\n'
            "    </release>\n"
        )
        releases = [entry] + RELEASE_RE.findall(metainfo)
        if len(releases) < 2 or "<releases>\n" not in metainfo:
            raise SystemExit("cannot find the releases in the metainfo file")
        metainfo = RELEASE_RE.sub("", metainfo).replace(
            "<releases>\n", "<releases>\n" + "".join(releases[:KEPT_RELEASES]), 1
        )

    changed = manifest != MANIFEST.read_text(encoding="utf-8")
    MANIFEST.write_text(manifest, encoding="utf-8")
    METAINFO.write_text(metainfo, encoding="utf-8")
    print(f"The manifest now packages AndBible {version} ({tag}).")
    set_outputs(changed=str(changed).lower(), version=version, tag=tag)


if __name__ == "__main__":
    sys.exit(main())
