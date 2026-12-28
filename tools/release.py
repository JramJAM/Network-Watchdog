# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Publish a new dated pair only. Existing releases require manual recovery."""
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile

REPO = "JramJAM/Network-Watchdog"
API = f"repos/{REPO}"
URL = f"https://github.com/{REPO}"


def require(condition):
    if not condition:
        raise SystemExit("Release verification failed. Inspect tag, draft and assets before retrying.")


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True).strip()


def api(path, *args):
    return json.loads(gh("api", API + path, *args))


def guard(tag, sha):
    require(re.fullmatch(r"[0-9]{8}", tag) and re.fullmatch(r"[a-f0-9]{40}", sha))
    datetime.strptime(tag, "%Y%m%d")
    repo = api("")
    require(repo["id"] == 1493947919 and repo["full_name"] == REPO and
            repo["visibility"] == "public" and repo["private"] is False and
            repo["default_branch"] == "main")
    require(api("/commits/main")["sha"] == sha == api("/commits/refs/tags/" + tag)["sha"])


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify(release, tag, expected, draft):
    require(release["tag_name"] == tag == release["name"] and release["draft"] is draft
            and not release["prerelease"] and len(release["assets"]) == len(expected))
    for asset in release["assets"]:
        name = asset["name"]
        require(name in expected and asset["state"] == "uploaded"
                and asset["digest"] == "sha256:" + expected[name])
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / name
            with path.open("wb") as stream:
                subprocess.run(["gh", "api", f"{API}/releases/assets/{asset['id']}",
                                "-H", "Accept: application/octet-stream"], stdout=stream, check=True)
            require(digest(path) == expected[name])


def check_sources(tag):
    for kind in ("zipball", "tarball"):
        with tempfile.TemporaryFile() as stream:
            subprocess.run(["gh", "api", f"{API}/{kind}/{tag}"], stdout=stream, check=True)
            stream.seek(0)
            if kind == "zipball":
                with zipfile.ZipFile(stream) as archive:
                    names = archive.namelist()
                    data = archive.read(next(n for n in names if re.fullmatch("[^/]+/LICENSE", n)))
            else:
                with tarfile.open(fileobj=stream) as archive:
                    data = archive.extractfile(next(n for n in archive
                                                    if re.fullmatch("[^/]+/LICENSE", n.name))).read()
            require(data == Path("LICENSE").read_bytes())


def main(mode):
    tag = os.environ["GITHUB_REF_NAME"]
    sha = os.environ["GITHUB_SHA"]
    require(os.environ["GITHUB_REF"] == "refs/tags/" + tag and
            subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip() == sha)
    guard(tag, sha)
    root = Path(os.environ["RUNNER_TEMP"])
    win = f"JAM.Network.Watchdog-Windows-{tag}.zip"
    linux = f"JAM.Network.Watchdog-Linux-{tag}.tar.gz"
    if mode == "stage":
        previous = api("/releases/latest")["tag_name"]
        require(re.fullmatch("[0-9]{8}", previous) and previous < tag)
        check_sources(tag)
        package, = (root / "portable").glob("*.zip")
        package = package.rename(root / win)
        checksum = digest(package)
        changes = api("/releases/generate-notes", "-f", "tag_name=" + tag,
                      "-f", "previous_tag_name=" + previous)["body"]
        notes = f"""Download **{win}** for Windows 11 or **{linux}** for x64 Linux.
Extract the entire archive to a new folder, keeping the old folder during upgrades.
On Windows open settings.bat. On Linux use tar -xzf and run JAM Network Watchdog
with Python 3, PyGObject, GTK 3 and iputils-ping installed. Review your settings
and apply again to update startup. See app/README.md and app/LICENSE.

[Source]({URL}/tree/{tag})

{changes}"""
        draft = api("/releases", "-f", "tag_name=" + tag, "-f", "name=" + tag,
                    "-f", "body=" + notes, "-F", "draft=true", "-f", "target_commitish=" + sha)
        require(draft["draft"] and not draft["assets"])
        gh("release", "upload", tag, str(package), "-R", REPO)
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            print(f"draft={draft['id']}\ndigest={checksum}", file=output)
    elif mode == "publish":
        path = "/releases/" + str(int(os.environ["DRAFT"]))
        expected = {win: os.environ["WINDOWS_SHA256"]}
        verify(api(path), tag, expected, True)
        package = (root / "linux.tar.gz").rename(root / linux)
        expected[linux] = digest(package)
        gh("release", "upload", tag, str(package), "-R", REPO)
        draft = api(path)
        verify(draft, tag, expected, True)
        notes = draft["body"] + "\n\n### SHA-256\n" + "".join(
            f"- `{value}`  {name}\n" for name, value in expected.items())
        guard(tag, sha)
        api(path, "-X", "PATCH", "-F", "draft=false", "-f", "body=" + notes)
        published = api("/releases/tags/" + tag)
        require(published["html_url"] == f"{URL}/releases/tag/{tag}" and published["id"] == draft["id"])
        verify(published, tag, expected, False)
        guard(tag, sha)
    else:
        raise SystemExit("Unknown phase")


if __name__ == "__main__":
    main(sys.argv[1])
