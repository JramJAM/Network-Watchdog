# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Match the current user's native executable names without title or desktop APIs."""
import json
import os
from pathlib import Path
import signal
import sys


def candidates():
    # Exclude ourselves, the monitor and the calling terminal/session chain.
    protected = set()
    parent = os.getpid()
    while parent > 1 and parent not in protected:
        protected.add(parent)
        stat = Path(f"/proc/{parent}/stat").read_bytes()
        parent = int(stat.rsplit(b") ", 1)[1].split()[1])
    for proc in Path("/proc").iterdir():
        if not proc.name.isdecimal() or int(proc.name) < 2 or int(proc.name) in protected:
            continue
        try:
            if proc.stat().st_uid != os.getuid():
                continue
            name = Path(os.readlink(proc / "exe")).name
            if name and name.isprintable():
                yield proc, name
        except OSError:
            continue


def close_matches(target):
    if not target or "/" in target or os.geteuid() == 0:
        return 1
    matched = failed = False
    for proc, name in candidates():
        if name != target:
            continue
        matched = True
        try:
            # Pin before rechecking ownership and name. Never signal a reused PID.
            handle = os.pidfd_open(int(proc.name))
            try:
                if proc.stat().st_uid != os.getuid() or Path(os.readlink(proc / "exe")).name != target:
                    failed = True
                    continue
                signal.pidfd_send_signal(handle, signal.SIGKILL)
            finally:
                os.close(handle)
        except (OSError, AttributeError):
            failed = True
    return 1 if failed else (0 if matched else 3)


if __name__ == "__main__":
    if sys.argv[1:] == ["--list"]:
        for item in sorted({name for _, name in candidates()}):
            print(item)
    elif sys.argv[1:] == ["--close"]:
        # No private selections on the command line.
        sys.exit(close_matches(json.loads(sys.stdin.readline())))
    else:
        sys.exit(2)
