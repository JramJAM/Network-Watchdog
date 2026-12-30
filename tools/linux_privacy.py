"""Offline privacy check for the staged Watchdog tree or every outgoing commit."""
import argparse
from functools import lru_cache
import json
import os
from pathlib import Path
import re
import subprocess
import sys

OWNER = "JramJAM <49222146+JramJAM@users.noreply.github.com>"
PICTURES = {
    "docs/screenshots/windows-color-themes.png": "852299486869e90d8655310f5c6b7a2cdb8faafb",
    "docs/screenshots/windows-event-history.png": "4dc20d180469a4c81fe4a72212309114cc5168a5",
    "docs/screenshots/windows-failure-response.png": "3e4b7d93bb48d04afe4d83fe39c217676bd9a951",
    "docs/screenshots/windows-monitoring.png": "494b2bc8d9b217d929ff3c829a959c4c809d2d30",
    "docs/screenshots/windows-recovery-response.png": "9ba9789800a18f9ad1d7cfadfbcab12373865271",
    "docs/screenshots/linux-monitoring.png": "53c6748b329c3bfa2fbedbc2ff25481a151b8dcb",
    "docs/screenshots/theme-gallery.png": "bee650cfa937551ba8546284cbfaac2a9d3e58d8",
    "docs/screenshots/watchdog-monitoring.png": "eea74f86f07e0f76ab843d27278383e628214c4c",
    "docs/screenshots/watchdog-failure-response.png": "b337616c56bef6e7f8adcdb82b33d090c96c0936",
    "docs/screenshots/watchdog-event-history.png": "e4d4ead96651311c6f6431ea39a7a7bc764c7582",
    "docs/screenshots/watchdog-themes.png": "01c1c1130cfd697f75811e9f86f86fb32ed385ef",
    "docs/screenshots/settings-event-history.png": "092308482a6859122f2cacb02ac9e78d3786c30c",
    "docs/screenshots/settings-failure-response.png": "84cbdee856077315b639caca369cb4d1589669be",
    "docs/screenshots/settings-monitoring.png": "08b507b2812263be1313294b5bc20750d2dcf2cb",
    "docs/screenshots/event-history.png": "5fd347350ad9e99a8b3ff9feb6d422ac7a1418f2",
    "docs/screenshots/failure-response.png": "c77e1ad965f1597d61cd0f769ed586f2dfb7e0cf",
    "docs/screenshots/monitoring.png": "c4ee102b9c0ab34a63cdc0b646f2a17b537c9ac9",
}
REVIEWED_UPDATES = {
    ("docs/screenshots/windows-color-themes.png", "e08b73a0dcaae7c7d31cfc0800f4690bb75d4832"),
    ("docs/screenshots/linux-color-themes.png", "0285f63e5b364751e5b406597f66645374adac84"),
    ("docs/screenshots/linux-color-themes.png", "26521db8367985303e6a3f39aea99ed38b7107ba"),
    ("docs/screenshots/windows-color-themes.png", "6b4b4fc9cb23018337916275c8fba2a517e74ec2"),
    ("docs/screenshots/linux-monitoring.png", "7f6700f18a3db2cad5bf9bb124e995c4ba4a492e"),
    ("docs/screenshots/windows-color-themes.png", "da26f9fef272fc2ac4668aed8133cfc0dd37e85d"),
    ("docs/screenshots/windows-event-history.png", "c912d2d70204a401f00e6019bf8ea4254bad2e6c"),
    ("docs/screenshots/windows-failure-response.png", "6a525db78c9485fd40c1e79802eef918ef5927b6"),
    ("docs/screenshots/windows-monitoring.png", "7424973ce2d3f0fc1c2387965c5674b1c4d1e291"),
    ("docs/screenshots/windows-recovery-response.png", "1ef4c97da6d2dee341b6139b524742f05ceba2ed"),
}
EXCLUDED = re.compile(
    r"(^|/)(?:\.env|credentials|secrets|id_rsa|id_ed25519|NetworkWatchdog|monitor-session-|"
    r"settings\.json|legacy-apps\.json|default-targets\.txt|appearance\.txt|state\.xml|"
    r"response\.pending|(?:worker|session)\.pid|watchdog-(?:cmd-runtime|runtime|supervisor)\.ps1)"
    r"|\.(?:key|pem|p12|pfx|p8|ppk|local|zip|7z|rar|tar|gz|exe|dll|bak|tmp|mdmp|dmp|log)(?:\.|$)",
    re.I)
SENSITIVE = re.compile(
    r'["\x27](?:TARGETS|REQUIRED_HOSTS|CLOSE_APPS)["\x27]\s*:|'
    r"\b(?:10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])|192\.168|169\.254)\.\d{1,3}\.\d{1,3}\b|"
    r"\b(?:f[cd][a-f0-9]{2}|fe[89ab][a-f0-9]):[a-f0-9:]*:|[a-z]:[\\/]+Users[\\/]+|"
    r"/(?:home/[^/\s]+/|root/)|gh[pousr]_[a-z0-9]{20,}|github_pat_[a-z0-9_]{20,}|"
    r"AKIA[A-Z0-9]{16}|-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|https?://[^\s/@]+@|"
    r"\x00|\ufffd", re.I)


def git(*args):
    return subprocess.check_output(["git", "--no-replace-objects", *args], stderr=subprocess.PIPE)


def require(ok):
    if not ok:
        raise ValueError()


def read(path):
    try:
        return path.read_text(encoding="utf-8-sig")
    except FileNotFoundError:
        return None


def local_values():
    roots = {Path(os.getenv("XDG_CONFIG_HOME") or Path.home() / ".config"),
             Path(os.getenv("XDG_DATA_HOME") or Path.home() / ".local/share")}
    if os.getenv("LOCALAPPDATA"):
        roots.add(Path(os.environ["LOCALAPPDATA"]))
    values = set()
    for root in roots:
        require(root.is_absolute())
        directory = root / "NetworkWatchdog"
        raw = read(directory / "settings.json")
        if raw is not None:
            settings = {k.upper(): v for k, v in json.loads(raw).items()}
            values.update(settings["TARGETS"].split())
            values.update(settings.get("REQUIRED_HOSTS", "").split())
            for app in settings.get("CLOSE_APPS", []):
                values.add(app if isinstance(app, str) else {k.lower(): v for k, v in app.items()}["image"])
        values.update((read(directory / "default-targets.txt") or "").split())
        raw = read(directory / "legacy-apps.json")
        if raw is not None:
            for group, apps in json.loads(raw).items():
                values.add(group)
                values.update(apps if isinstance(apps, list) else [apps])
    values = {v.casefold() for v in values if v} - {"127.0.0.1", "localhost", "::1"}
    return values | {v[:-4] for v in values if v.endswith(".exe")}


def check(text, private):
    require(not SENSITIVE.search(text))
    normalized = text.casefold()
    require(not any(item in normalized for item in private))


def defaults(text):
    section = re.findall(r"^# BEGIN WATCHDOG CONFIGURATION\n(.*?)^# END WATCHDOG CONFIGURATION$",
                         text.replace("\r\n", "\n"), re.M | re.S)
    require(len(section) == 1)
    require(not re.search(r"""[^'"\s]\.exe['"]|\$watchdogDefaults\.(TARGETS|REQUIRED_HOSTS|CLOSE_APPS|DRY_RUN)\s*=""",
                          section[0], re.I))
    blocks = re.findall(r"^\$watchdogDefaults = \[ordered\]@\{(.*?)^\}", section[0], re.M | re.S)
    require(len(blocks) == 1)
    for line in ("TARGETS = '127.0.0.1'", "REQUIRED_HOSTS = ''", "CLOSE_APPS = @()", "DRY_RUN = $true"):
        require(line in [s.strip() for s in blocks[0].splitlines()])


@lru_cache(maxsize=128)
def blob(oid):
    return git("cat-file", "blob", oid).decode("utf-8-sig")


def snapshot(tree, private):
    launcher = None
    for entry in git("ls-tree", "-rz", tree).rstrip(b"\0").split(b"\0"):
        header, path = entry.decode().split("\t", 1)
        mode, kind, oid = header.split()
        require(kind == "blob" and mode in {"100644", "100755"})
        require(not EXCLUDED.search(path) and not any(ord(c) < 32 for c in path))
        check(path, private)
        if path.lower().endswith(".png"):
            require(PICTURES.get(path) == oid or (path, oid) in REVIEWED_UPDATES)
            continue
        content = blob(oid)
        check(content, private)
        if path.casefold() == "watchdog.bat":
            require(oid in {"ec128bffdfdd0beb1a28be5a9d4ace3b3a55a32c", "410e317a89baa2a77e28ee64f255a1c59d3fbbfa"})
        if path == "JAM Network Watchdog.bat" or path.casefold() == "watchdog.bat":
            require(launcher is None)
            launcher = content
    defaults(launcher)


def main():
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--staged", action="store_true")
    group.add_argument("--range")
    group.add_argument("--message")
    args = parser.parse_args()
    private = local_values()
    if args.message:
        check(Path(args.message).read_text(encoding="utf-8-sig"), private)
    elif args.staged:
        for role in ("GIT_AUTHOR_IDENT", "GIT_COMMITTER_IDENT"):
            require(git("var", role).decode().startswith(OWNER + " "))
        snapshot(git("write-tree").decode().strip(), private)
    else:
        require(re.fullmatch(r"(?:[0-9a-f]{40}\.\.)?(?:HEAD|[0-9a-f]{40})", args.range))
        for commit in git("rev-list", args.range).decode().splitlines():
            raw = git("cat-file", "commit", commit).decode()
            check(raw, private)
            for role in ("author", "committer"):
                require(re.search("^" + role + " " + re.escape(OWNER) + " ", raw.split("\n\n")[0], re.M))
            snapshot(commit, private)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit("Watchdog privacy check blocked Git. Review profile data, identities, defaults and files privately.")
