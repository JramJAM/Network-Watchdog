# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Linux desktop integrations. Only the monitor decides when to request an action."""
import json
import os
from pathlib import Path
import signal
import stat
import sys
import tempfile

from gi.repository import Gio, GLib


_LOGIN = "org.freedesktop.login1"
_MANAGER = "/org/freedesktop/login1"
_PROC = Path("/proc")
_ERRORS = (OSError, ValueError, GLib.Error)


def _call(method, args=None, path=_MANAGER, interface=_LOGIN + ".Manager"):
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    reply = bus.call_sync(_LOGIN, path, interface, method, args, None,
                          Gio.DBusCallFlags.NO_AUTO_START, 2000, None)
    return reply.unpack()


def _session():
    """Require a local graphical login, including for systemd user-launched apps."""
    if (os.getuid() == 0 or os.getuid() != os.geteuid()
            or "microsoft" in os.uname().release.lower()
            or "WSL_INTEROP" in os.environ or "WSL_DISTRO_NAME" in os.environ
            or not (os.getenv("WAYLAND_DISPLAY") or os.getenv("DISPLAY"))):
        return None
    sid = os.getenv("XDG_SESSION_ID")
    path = (_call("GetSession", GLib.Variant("(s)", (sid,)))[0] if sid
            else _MANAGER + "/session/auto")
    info, = _call("GetAll", GLib.Variant("(s)", (_LOGIN + ".Session",)),
                  path, "org.freedesktop.DBus.Properties")
    if (info.get("Id") and info.get("User", (None,))[0] == os.getuid()
            and info.get("Class") == "user" and info.get("Active") is True
            and info.get("Remote") is False and info.get("Type") in ("x11", "wayland")
            and (not sid or info["Id"] == sid)):
        return info
    return None


def _pidfds_available():
    if not hasattr(os, "pidfd_open") or not hasattr(signal, "pidfd_send_signal"):
        return False
    try:
        os.close(os.pidfd_open(os.getpid()))
        return True
    except OSError:
        return False


def capabilities() -> dict[str, bool]:
    result = dict(lock=False, shutdown=False, apps=False)
    try:
        info = _session()
        if info:
            # Older logind versions do not expose CanLock. LockSession itself
            # acknowledges the request, not whether the desktop locked.
            result["lock"] = info.get("CanLock", True) is True
            result["apps"] = _pidfds_available()
            result["shutdown"] = _call("CanPowerOff") == ("yes",)
    except _ERRORS:
        pass
    return result


def _request(command):
    info = _session()
    if not info:
        return False
    if command == "lock" and info.get("CanLock", True) is True:
        return _call("LockSession", GLib.Variant("(s)", (info["Id"],))) == ()
    if command == "shutdown" and _call("CanPowerOff") == ("yes",):
        return _call("PowerOff", GLib.Variant("(b)", (False,))) == ()
    return False


# Never target the monitor, shared scripting hosts, login services or desktop
# infrastructure, even when their names are entered manually.
_PROTECTED = {
    "pwsh", "dotnet", "sh", "bash", "dash", "zsh", "fish", "systemd", "init",
    "X", "Xorg", "Xwayland", "gdm", "lightdm", "sddm", "gnome-shell", "mutter",
    "plasmashell", "ksmserver", "kscreenlocker_greet", "xfwm4", "cinnamon",
    "marco", "mate-panel", "openbox", "sway", "Hyprland", "i3", "weston",
    "pipewire", "wireplumber", "pulseaudio", "ssh-agent", "gnome-keyring-daemon",
    "gnome-screensaver", "xscreensaver", "xss-lock", "swaylock", "i3lock",
}


def allowed_name(name):
    return (isinstance(name, str) and name.isprintable() and name.strip() == name
            and name not in ("", ".", "..") and "/" not in name and len(name.encode()) <= 255
            and name not in _PROTECTED and not name.startswith((
                "python", "systemd-", "dbus-", "kwin", "kded", "gnome-session",
                "xfce4-", "mate-session", "cinnamon-", "xdg-", "polkit-", "gdm-")))


def _ancestors():
    pid = os.getpid()
    protected = {0, 1}
    while pid not in protected:
        protected.add(pid)
        status = (_PROC / str(pid) / "status").read_bytes().splitlines()
        parent = next((line for line in status if line.startswith(b"PPid:")), b"")
        pid = int(parent.partition(b":")[2])
    return protected


def _candidate(process, info, selected=None):
    if process.stat().st_uid != os.getuid():
        return None
    name = (process / "exe").readlink().name
    if selected is not None and name not in selected:
        return None
    if not allowed_name(name) or name.endswith(" (deleted)"):
        return None
    groups = (process / "cgroup").read_text().splitlines()
    for group in groups:
        unit = group.rsplit("/", 1)[-1]
        if info.get("Scope") and unit == info["Scope"]:
            return name
        # Graphical apps can be in a user-manager scope outside the login
        # scope. Exclude services and verify the app belongs to this desktop.
        if "/app.slice/" in group and unit.startswith("app-") and unit.endswith(".scope"):
            env = (process / "environ").read_bytes().split(b"\0")
            if any(key.startswith(b"XDG_SESSION_ID=") for key in env):
                return name if b"XDG_SESSION_ID=" + info["Id"].encode() in env else None
            key = "WAYLAND_DISPLAY" if os.getenv("WAYLAND_DISPLAY") else "DISPLAY"
            if os.getenv(key) and os.fsencode(key + "=" + os.environ[key]) in env:
                return name
    return None


def _processes(info, selected=None):
    protected = _ancestors()
    protected.add(info.get("Leader"))
    for process in _PROC.iterdir():
        if process.name.isdecimal() and int(process.name) not in protected:
            try:
                name = _candidate(process, info, selected)
                if name:
                    yield process, name
            except (OSError, UnicodeError):
                continue  # Missing, unreadable or already gone.


def running_apps() -> list[str]:
    try:
        info = _session()
        if info and _pidfds_available():
            return sorted({name for _, name in _processes(info)})
    except _ERRORS:
        pass
    return []


def _close_apps(names):
    if not isinstance(names, list) or not all(isinstance(name, str) for name in names):
        raise ValueError("Invalid application list.")
    try:
        info = _session()
        if not info or not _pidfds_available():
            return [-1] * len(names)
        counts = {name: 0 if allowed_name(name) else -1 for name in names}
        for process, name in _processes(info, counts):
            try:
                handle = os.pidfd_open(int(process.name))
                try:
                    # Recheck after pinning the PID. Never fall back to kill(pid).
                    if _candidate(process, info) != name:
                        continue
                    signal.pidfd_send_signal(handle, signal.SIGTERM)
                    if counts[name] >= 0:
                        counts[name] += 1
                finally:
                    os.close(handle)
            except (FileNotFoundError, ProcessLookupError):
                continue
            except OSError:
                counts[name] = -1
        return [counts[name] for name in names]
    except _ERRORS:
        return [-1] * len(names)


def _startup_file():
    config = os.getenv("XDG_CONFIG_HOME")
    root = Path(config) if config else Path.home() / ".config"
    folder = root / "autostart"
    try:
        resolved = folder.resolve()
    except RuntimeError as error:
        raise ValueError("Cannot resolve the Startup folder.") from error
    if not folder.is_absolute() or resolved != folder:
        raise ValueError("Use an absolute, unlinked Startup folder.")
    if folder.exists():
        metadata = folder.lstat()
        if (not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.getuid()
                or metadata.st_mode & 0o022):
            raise OSError("The Startup folder is not private.")
    return folder / "jam-network-watchdog.desktop"


def _entry(launcher):
    path = str(launcher)
    if not launcher.is_absolute() or not path.isprintable() or "=" in path:
        raise ValueError("Unsupported Startup launcher path.")
    # Desktop Entry quoting is applied after key-file unescaping.
    quoted = "".join(("\\" if c in '"$`\\' else "") + c for c in path)
    quoted = quoted.replace("\\", "\\\\").replace("%", "%%")
    return ("[Desktop Entry]\nType=Application\nName=JAM Network Watchdog\n"
            f'Exec="{quoted}" --monitor\nTerminal=false\n').encode()


def startup_state(launcher: Path) -> bool:
    expected = _entry(launcher)
    target = _startup_file()
    try:
        handle = os.open(target, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return False
    with os.fdopen(handle, "rb") as stream:
        metadata = os.fstat(handle)
        if (not stat.S_ISREG(metadata.st_mode) or metadata.st_nlink != 1
                or metadata.st_uid != os.getuid() or metadata.st_mode & 0o022
                or stream.read(len(expected) + 1) != expected
                or not os.path.samestat(metadata, target.lstat())):
            raise OSError("Another or modified Startup entry is present.")
    return True


def set_startup(launcher: Path, enabled: bool):
    if type(enabled) is not bool:
        raise ValueError("Startup must be enabled or disabled.")
    if enabled and (not launcher.is_file() or launcher.is_symlink()
                    or not os.access(launcher, os.X_OK)):
        raise ValueError("Choose an executable Watchdog launcher.")
    target = _startup_file()
    if startup_state(launcher) == enabled:
        return
    if not enabled:
        target.unlink()
        return
    target.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=target.parent) as stream:
        stream.write(_entry(launcher))
        stream.flush()
        os.fsync(stream.fileno())
        # Publish a complete entry without replacing any concurrent creation.
        os.link(stream.name, target)


def main(argv):
    try:
        if argv == ["capabilities"]:
            print(json.dumps(capabilities()))
        elif argv == ["apps"]:
            print(json.dumps(_close_apps(json.load(sys.stdin))))
        elif argv in (["lock"], ["shutdown"]):
            return 0 if _request(argv[0]) else 1
        else:
            return 2
        return 0
    except (*_ERRORS, RecursionError):
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
