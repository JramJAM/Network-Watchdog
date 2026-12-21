# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Bridge to shared validation, private settings and bounded local history."""
import contextlib
from datetime import datetime, timedelta, timezone
import fcntl
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import uuid

APP = Path(__file__).resolve().parent
LAUNCHER = APP.parent / "JAM Network Watchdog"


def directory(variable, fallback):
    base = Path(os.getenv(variable, ""))
    folder = (base if base.is_absolute() else Path.home() / fallback) / "NetworkWatchdog"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = folder.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022:
        raise OSError("Watchdog needs a private profile directory.")
    return folder


def command(operation):
    local = Path.home() / ".local/share/jam-watchdog-runtime/powershell-7.6.11/pwsh"
    engine = local if local.is_file() else shutil.which("pwsh")
    if not engine:
        raise OSError("Install PowerShell 7.6 for Linux.")
    return [str(engine), "-NoLogo", "-NoProfile", "-NonInteractive",
            "-File", str(APP / "runtime.ps1"), operation]


def shared(operation, data=None):
    try:
        result = subprocess.run(command(operation), encoding="utf-8", capture_output=True,
                                input=data if operation == "hosts" else json.dumps(data, allow_nan=False),
                                timeout=20)
        response = json.loads(result.stdout)
    except (json.JSONDecodeError, subprocess.TimeoutExpired) as exc:
        raise ValueError("Could not run the shared validator. Check PowerShell 7.6.") from exc
    if result.returncode:
        raise ValueError(response.get("error", "Invalid settings."))
    return response


def validate_themes(document):
    return shared("themes", document)["themes"]


def unique_object(pairs):
    result = dict(pairs)
    if len({key.casefold() for key, _ in pairs}) != len(pairs):
        raise ValueError("A saved field is repeated.")
    return result


def decode_settings(content):
    """Distinguish a fresh profile from corrupt input, which must stay recoverable."""
    if content is None:
        return None
    try:
        raw = json.loads(content.decode("utf-8-sig"), object_pairs_hook=unique_object)
        json.dumps(raw, allow_nan=False)
        return raw if isinstance(raw, dict) else {}
    except (ValueError, RecursionError):
        return {}


def read(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_size > 8 << 20:
        raise OSError("Expected a regular Watchdog file.")
    return path.read_bytes()


def write(path, content, previous):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temp = Path(stream.name)
    try:
        with temp.open("wb") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        if read(temp) != content or read(path) != previous:
            raise OSError("The file changed. Reopen Settings.")
        if previous is None:
            os.link(temp, path)
        else:
            temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


@contextlib.contextmanager
def exclusive(path):
    fd = os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "rb+") as stream:
        fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield stream


def monitoring(folder):
    try:
        with exclusive(folder / "monitor.lock"):
            return False
    except BlockingIOError:
        return True


def request_stop(folder):
    if monitoring(folder):
        (folder / "stop.flag").touch(mode=0o600, exist_ok=True)


class Profile:
    def __init__(self):
        self.config = directory("XDG_CONFIG_HOME", ".config")
        self.data = directory("XDG_DATA_HOME", ".local/share")
        self.path = self.config / "settings.json"
        self.original = read(self.path)
        raw = decode_settings(self.original)
        self.schema = shared("schema", raw)
        validated = self.schema.pop("saved")
        self.damaged = self.original is not None and validated is None
        self.saved = self.merge(raw, validated) if validated else self.schema["defaults"]

    @staticmethod
    def validate(raw):
        return Profile.merge(raw, shared("validate", raw))

    @staticmethod
    def merge(raw, validated):
        # Keep additional fields for newer versions, including fields on
        # individual applications. The worker only sees validated fields.
        for app, old in zip(validated["CLOSE_APPS"], raw.get("CLOSE_APPS", [])):
            for key, value in old.items():
                app.setdefault(key, value)
        return {**raw, **validated}

    def save(self, validated):
        updated = json.dumps(validated, indent=2, allow_nan=False).encode()
        with exclusive(self.config / "save.lock"):
            if self.damaged:
                recovery = self.path.with_suffix(f".json.recovery-{uuid.uuid4().hex}.bak")
                write(recovery, self.original, None)
                if read(recovery) != self.original:
                    raise OSError("Could not verify the recovery copy.")
            write(self.path, updated, self.original)
        self.saved = validated
        self.original = updated
        self.damaged = False

    def history(self, opening=False):
        cutoff = datetime.now(timezone.utc) - timedelta(days=self.saved["HISTORY_DAYS"])
        recent = []
        with exclusive(self.data / "Events.lock"):
            for suffix in (".1", ""):
                path = self.data / ("watchdog-events.log" + suffix)
                original = read(path)
                if not original:
                    continue
                kept = []
                for line in original.decode("utf-8").splitlines(keepends=True):
                    try:
                        expired = datetime.strptime(line[:26], "%Y-%m-%d %H:%M:%S %z") < cutoff
                    except ValueError:
                        expired = False  # Preserve older unrecognized lines.
                    if not expired:
                        kept.append(line)
                filtered = "".join(kept).encode()
                if opening and not self.damaged and filtered != original:
                    write(path, filtered, original)
                recent.extend(kept)
        return "".join(recent[-250:])
