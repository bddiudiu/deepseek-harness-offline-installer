#!/usr/bin/env python3
"""Refresh the pinned npm lock after intentionally changing package.json."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

try:
    from .manifest import ALLOWED_INSTALL_SCRIPTS, DSH_VERSION, PNPM_VERSION
except ImportError:
    from manifest import ALLOWED_INSTALL_SCRIPTS, DSH_VERSION, PNPM_VERSION


ROOT = Path(__file__).resolve().parents[1]
RUNTIME_PACKAGE = ROOT / "runtime-package"


def main() -> None:
    manifest = json.loads((RUNTIME_PACKAGE / "package.json").read_text(encoding="utf-8"))
    expected = {
        "@deepseek-ai/dsh": DSH_VERSION,
        "pnpm": PNPM_VERSION,
    }
    if manifest.get("dependencies") != expected:
        raise SystemExit(
            "runtime-package/package.json does not match packaging/manifest.py; "
            "update both pins before refreshing the lock"
        )
    if manifest.get("allowScripts") != ALLOWED_INSTALL_SCRIPTS:
        raise SystemExit("runtime-package/package.json allowScripts does not match packaging/manifest.py")
    npm = shutil.which("npm")
    if npm is None:
        raise SystemExit("npm is not available on PATH")
    subprocess.run(
        [
            npm,
            "install",
            "--package-lock-only",
            "--ignore-scripts",
            "--no-audit",
            "--no-fund",
        ],
        cwd=RUNTIME_PACKAGE,
        check=True,
    )
    print(f"updated {RUNTIME_PACKAGE / 'package-lock.json'}")


if __name__ == "__main__":
    main()
