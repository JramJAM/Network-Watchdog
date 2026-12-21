# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Linux entry point. Settings, a foreground monitor, or one isolated check."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from profiles import command, decode_settings, directory, exclusive, monitoring, read, request_stop


def worker(data, operation, document, lock):
    # The child also keeps the lock so a dying parent can't leave a race
    # with a second monitor. The worker checks its parent before acting.
    env = dict(os.environ, JAM_WATCHDOG_PARENT=str(os.getpid()), JAM_WATCHDOG_DATA=str(data))
    process = subprocess.run(command(operation), env=env, pass_fds=(lock.fileno(),),
                             input=json.dumps(document).encode())
    return process.returncode


def monitor(data):
    with exclusive(data / "monitor.lock") as lock:
        (data / "stop.flag").unlink(missing_ok=True)
        config = directory("XDG_CONFIG_HOME", ".config")
        # Validate once inside the same PowerShell process that runs the loop.
        document = decode_settings(read(config / "settings.json"))
        return worker(data, "monitor", document, lock)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="check loopback once with isolated defaults")
    modes.add_argument("--monitor", action="store_true", help="run with the saved settings")
    modes.add_argument("--stop", action="store_true", help="request a clean monitor stop")
    modes.add_argument("--status", action="store_true", help="show whether a monitor is running")
    args = parser.parse_args()
    os.environ.update(POWERSHELL_TELEMETRY_OPTOUT="1", POWERSHELL_UPDATECHECK="Off")
    if args.check:
        with tempfile.TemporaryDirectory(prefix="jam-watchdog-") as name:
            folder = Path(name)
            with exclusive(folder / "monitor.lock") as lock:
                return worker(folder, "check", None, lock)
    if args.monitor or args.stop or args.status:
        folder = directory("XDG_DATA_HOME", ".local/share")
        if args.monitor:
            return monitor(folder)
        if args.stop:
            request_stop(folder)
        else:
            print("Running" if monitoring(folder) else "Stopped")
        return 0
    from editor import run
    return run()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except BlockingIOError:
        sys.exit("Watchdog is already running or the profile is busy.")
    except (OSError, ValueError, ImportError):
        sys.exit("Check the Watchdog profile permissions, GTK 3, Python GI and PowerShell 7.6.")
    except KeyboardInterrupt:
        sys.exit(130)
