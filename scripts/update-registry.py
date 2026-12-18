#!/usr/bin/env python3
"""Pins every package in dicts/registry.json to its latest upstream version.

    python3 scripts/update-registry.py           # update the pins, downloading each new file to hash it
    python3 scripts/update-registry.py --check   # only report; exit 1 when a pin is behind

The library installs the newest upstream version once it has been public for three days
(PackageUpstream in RimeLingoCore). The pins are the version a release was tested with:
what the app bundles (rime-ice), and what an install falls back to when GitHub cannot be
asked, nothing newer has been public that long, or the newest version no longer ships a
listed schema. release.sh runs --check and refuses to publish while a pin is behind. After
an update, install and deploy each changed package in a scratch workspace before
committing:

    rimelingo package install <id> --pinned --user-dir <scratch> && rimelingo deploy --user-dir <scratch>

Latest means the newest versioned, non-prerelease GitHub release for `github-release`
packages (rolling releases such as "nightly" replace their files, so they cannot be
pinned; installs may still get one when the repository marks it as its latest), and the
latest commit that changed the file for `raw` files on raw.githubusercontent.com. As for
installs, only a version public for three days counts (a release from its publication and
its asset's last upload), and a pin never moves back.
GITHUB_TOKEN, when set, raises GitHub's rate limit; nothing else is sent.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# The copy bundled into the apps; dicts/registry.json links to it.
REGISTRY = ROOT / "Packages/RimeLingoKit/Sources/RimeLingoCore/Resources/registry.json"
# Local only (not in git): its table names the pinned version next to each upstream repository.
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"
RAW = re.compile(r"^https://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([0-9a-f]{40})/(.+)$")
# Like installs (PackageUpstream), pins take a version only once it has been public this
# long: time for a poisoned release to be noticed and taken down.
MINIMUM_AGE = datetime.timedelta(days=3)


def request(url, accept="application/vnd.github+json"):
    headers = {"Accept": accept, "User-Agent": "rimelingo-registry-update"}
    token = os.environ.get("GITHUB_TOKEN")
    if token and urllib.parse.urlparse(url).hostname == "api.github.com":
        headers["Authorization"] = f"Bearer {token}"
    try:
        return urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=120)
    except urllib.error.URLError as error:
        hint = " (rate limited? set GITHUB_TOKEN)" if getattr(error, "code", None) in (403, 429) else ""
        raise SystemExit(f"cannot read {url}: {getattr(error, 'reason', error)}{hint}") from None


def api(path):
    with request(f"https://api.github.com/{path}") as response:
        return json.load(response)


def download(url, folder):
    """Downloads url into folder; returns (path, SHA-256, size)."""
    path = Path(folder) / "download"
    sha, size = hashlib.sha256(), 0
    with request(url, accept="application/octet-stream") as response, path.open("wb") as out:
        while chunk := response.read(1 << 20):
            sha.update(chunk)
            size += len(chunk)
            out.write(chunk)
    return path, sha.hexdigest(), size


def missing_schemas(package, archive):
    """Schemas the registry lists for package that the new archive does not ship.

    Upstream may rename schemas between versions; "schemas" then has to be changed by hand,
    with the old ids added to "formerSchemas" so that installs move enabled ones over.
    """
    if not package.get("schemas"):
        return [], []
    with zipfile.ZipFile(archive) as bundle:
        shipped = sorted({Path(name).name[: -len(".schema.yaml")] for name in bundle.namelist()
                          if name.endswith(".schema.yaml")})
    return [schema for schema in package["schemas"] if schema not in shipped], shipped


def has_waited(*timestamps):
    """Whether the latest of these GitHub timestamps ("2026-12-14T05:29:35Z") is MINIMUM_AGE ago."""
    times = [datetime.datetime.fromisoformat(t.replace("Z", "+00:00")) for t in timestamps if t]
    return bool(times) and datetime.datetime.now(datetime.timezone.utc) - max(times) >= MINIMUM_AGE


def newest_versioned_release(package, releases):
    """(release, asset) of the newest published release whose tag names a version and that has
    been public for MINIMUM_AGE, or of the pinned release when nothing after it has.

    Rolling releases ("nightly", "tools") are skipped: their assets are replaced in place,
    so a pinned SHA-256 would stop matching. GitHub's own "latest" may point at one of them
    (rime-ice marks its nightly build as latest), so it is not used.
    """
    source, repo = package["source"], package["source"]["repo"]
    if repo not in releases:
        releases[repo] = sorted((r for r in api(f"repos/{repo}/releases?per_page=50")
                                 if not r["draft"] and not r["prerelease"] and re.search(r"\d", r["tag_name"])),
                                key=lambda r: r["published_at"], reverse=True)
    for release in releases[repo]:
        asset = next((a for a in release["assets"] if a["name"] == source["asset"]), None)
        pinned = release["tag_name"] == source.get("tag")
        if not pinned and not has_waited(release["published_at"]):
            continue
        if asset is None:
            raise SystemExit(f"{package['id']}: release {release['tag_name']} of {repo} has no asset {source['asset']}")
        # A replaced asset waits from its upload.
        if pinned or has_waited(asset["updated_at"]):
            return release, asset
    raise SystemExit(f"{package['id']}: {repo} has no versioned release public for {MINIMUM_AGE.days} days")


def latest(package, releases):
    """(version label, download URL, source changes) of the newest upstream version."""
    source = package["source"]
    if source["type"] == "github-release":
        release, asset = newest_versioned_release(package, releases)
        return release["tag_name"], asset["browser_download_url"], {"tag": release["tag_name"]}
    if source["type"] == "raw":
        match = RAW.match(source.get("url", ""))
        if not match:
            raise SystemExit(f"{package['id']}: raw URL is not a raw.githubusercontent.com commit URL")
        owner, repo, pinned, path = match.groups()
        # Newest first: the pinned commit, or one after it that has waited. A commit date is set
        # by whoever commits; the only raw package is a word list.
        commits = api(f"repos/{owner}/{repo}/commits?path={urllib.parse.quote(path)}&per_page=30")
        sha = next((c["sha"] for c in commits
                    if c["sha"] == pinned or has_waited((c["commit"].get("committer") or {}).get("date"))), None)
        if sha is None:
            raise SystemExit(f"{package['id']}: no commit of {path} public for {MINIMUM_AGE.days} days")
        url = f"https://raw.githubusercontent.com/{owner}/{repo}/{sha}/{path}"
        return sha[:7], url, {"url": url, "tag": sha[:7]}
    raise SystemExit(f"{package['id']}: source type {source['type']} is not supported")


def update_notices(changed):
    """Puts the new version into the THIRD_PARTY_NOTICES.md row of each changed repository.

    changed: [(repo, old version, new version)]. A row names the repository as "[owner/repo]".
    Returns whether the file is there to update.
    """
    if not NOTICES.is_file():
        return False
    lines = NOTICES.read_text().splitlines(keepends=True)
    for repo, old, new in changed:
        lines = [line.replace(f" {old} ", f" {new} ") if f"[{repo}]" in line else line for line in lines]
    NOTICES.write_text("".join(lines))
    return True


def current(package):
    return package["source"].get("tag") or package["sha256"][:7]


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="only report; exit 1 when a pin is behind")
    args = parser.parse_args()

    registry = json.loads(REGISTRY.read_text())
    releases, behind, problems, changed = {}, [], [], []
    for package in registry["packages"]:
        version, url, changes = latest(package, releases)
        if version == current(package):
            print(f"  ok      {package['id']} {version}")
            continue
        behind.append(package["id"])
        print(f"  behind  {package['id']} {current(package)} -> {version}")
        if args.check:
            continue
        with tempfile.TemporaryDirectory(prefix="rimelingo-registry-") as folder:
            archive, sha256, size = download(url, folder)
            missing, shipped = missing_schemas(package, archive)
        if missing:
            problems.append(f"{package['id']} {version} no longer ships {', '.join(missing)} "
                            f"(it ships {', '.join(shipped)}): fix its \"schemas\" (old ids go into \"formerSchemas\") and run this again")
            continue
        if package["source"]["type"] == "github-release":
            changed.append((package["source"]["repo"], current(package), version))
        package["source"].update(changes)
        package["sha256"], package["size"] = sha256, size
        print(f"          sha256 {sha256}, {size} bytes")

    if args.check:
        return 1 if behind else 0
    if problems:
        print("\n".join(["nothing written:"] + problems), file=sys.stderr)
        return 1
    if behind:
        registry["updated"] = datetime.date.today().isoformat()
        text = json.dumps(registry, ensure_ascii=False, indent=2) + "\n"
        REGISTRY.write_text(text)
        notices = "; THIRD_PARTY_NOTICES.md follows" if update_notices(changed) else ""
        print(f"updated {len(behind)} package(s): {', '.join(behind)}{notices}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
