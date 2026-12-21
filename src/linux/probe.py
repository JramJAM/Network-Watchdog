# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Bound name resolution and the reply wait. Never invoke a shell."""
import os
import subprocess
import sys


def reply(host):
    try:
        probe = subprocess.run(
            ["/usr/bin/ping", "-n", "-c", "1", "-W", "5", "--", host],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE, env=dict(os.environ, LC_ALL="C"), timeout=10)
    except subprocess.TimeoutExpired:
        return False
    # iputils can also report a routing outage as a local connect error.
    # Never treat a missing tool or denied socket as an outage.
    if probe.returncode == 2 and any(message in probe.stderr for message in
                                     (b"Network is unreachable", b"No route to host",
                                      b"Temporary failure in name resolution")):
        return False
    if probe.returncode not in (0, 1):
        raise OSError("Check ping permissions and the host name.")
    return probe.returncode == 0


if __name__ == "__main__":
    try:
        sys.exit(0 if reply(sys.stdin.read().strip()) else 1)
    except OSError:
        sys.exit(2)
