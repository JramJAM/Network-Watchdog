# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Private, per-window channel to the same PowerShell editor model as Windows."""
import json
import os
from pathlib import Path
import subprocess


APP = Path(__file__).resolve().parent


class Bridge:
    def __init__(self):
        try:
            self.child = subprocess.Popen(
                [os.environ["WATCHDOG_PWSH"], "-NoLogo", "-NoProfile", "-NonInteractive",
                 "-File", str(APP / "editor.ps1")],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                encoding="utf-8", umask=0o077,
            )
        except (KeyError, OSError) as error:
            raise ValueError("Start Settings with the Watchdog launcher and Linux PowerShell.") from error

    def request(self, op, **data):
        try:
            self.child.stdin.write(json.dumps(dict(op=op, **data)) + "\n")
            self.child.stdin.flush()
            response = json.loads(self.child.stdout.readline())
        except (OSError, json.JSONDecodeError) as error:
            raise ValueError("Settings could not communicate with Linux PowerShell. "
                             "Check the installation and reopen Settings.") from error
        if "error" in response:
            raise ValueError(response["error"])
        return response

    def close(self):
        try:
            self.child.stdin.close()
            self.child.wait(timeout=12)
        except (OSError, subprocess.TimeoutExpired):
            self.child.terminate()
            self.child.wait()
        finally:
            self.child.stdout.close()
