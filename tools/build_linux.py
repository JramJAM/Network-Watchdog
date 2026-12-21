# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Stage the native Linux launcher and the same core used by Windows Startup."""
import argparse
from pathlib import Path
import re
import shutil
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PRODUCT = "JAM Network Watchdog"
BLOCKS = {
    PRODUCT + ".bat": ("DEFAULTS", "VALIDATION", "EVENTS", "PROBES", "MONITOR"),
    "src/watchdog-settings.ps1": ("HISTORY",),
    "src/watchdog-theme-library.ps1": ("THEMES",),
}
MODULES = ("watchdog.py", "profiles.py", "actions.py", "appearance.py",
           "editor.py", "apps.py", "probe.py", "runtime.ps1")


def shared_source():
    # Keep the batch file self-contained. Extract only explicitly portable
    # definitions, never execute the Windows supervisor or stage its adapters.
    chunks = []
    for relative, sections in BLOCKS.items():
        source = (ROOT / relative).read_text(encoding="utf-8")
        if not chunks:
            chunks.extend(line.replace("rem ", "# ", 1) + "\n"
                          for line in source.splitlines() if line.startswith("rem SPDX-"))
        for label in sections:
            start = f"# BEGIN PORTABLE {label}\n"
            end = f"# END PORTABLE {label}\n"
            if source.count(start) != 1 or source.count(end) != 1:
                raise ValueError(f"Missing or duplicate {label} section")
            block, found, _ = source.split(start)[1].partition(end)
            if not found or not block.strip() or "# BEGIN PORTABLE " in block:
                raise ValueError(f"Invalid {label} section")
            chunks.append(block + "\n")
    return "".join(chunks)


def build(output):
    target = output / PRODUCT
    output.mkdir(parents=True, exist_ok=True)
    if target.exists() or target.is_symlink():
        raise FileExistsError("Use a fresh output directory.")
    with tempfile.TemporaryDirectory(dir=output, prefix=".stage-") as name:
        staging = Path(name) / PRODUCT
        app = staging / "app"
        app.mkdir(parents=True)
        for module in MODULES:
            src = ROOT / "src/linux" / module
            (app / module).write_text(src.read_text(encoding="utf-8"), encoding="utf-8")
        (app / "shared.ps1").write_text(shared_source(), encoding="utf-8")
        shutil.copyfile(ROOT / "LICENSE", app / "LICENSE")
        manual = ROOT / "README.md"
        screenshots = re.findall(r"!\[[^\]]*\]\(([^)]+)\)", manual.read_text(encoding="utf-8"))
        if not screenshots:
            raise ValueError("Missing manual screenshots.")
        (app / "docs/screenshots").mkdir(parents=True)
        for path in screenshots:
            if not re.fullmatch(r"docs/screenshots/[A-Za-z0-9_-]+\.png", path):
                raise ValueError("Unexpected screenshot path.")
            shutil.copyfile(ROOT / path, app / path)
        shutil.copyfile(manual, app / "README.md")
        launcher = staging / PRODUCT
        launcher.write_text((ROOT / "src/linux/launch.sh").read_text(), encoding="utf-8")
        launcher.chmod(0o755)
        staging.rename(target)
    return target


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "dist/linux")
    print(build(parser.parse_args().output))
