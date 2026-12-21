#!/bin/sh
# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
set -eu
umask 077
root=$(dirname -- "$(readlink -f -- "$0")")
exec /usr/bin/python3 -I -B "$root/app/watchdog.py" "$@"
