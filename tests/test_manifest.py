from __future__ import annotations

import json
import unittest
from pathlib import Path

from packaging.manifest import ALLOWED_INSTALL_SCRIPTS, DSH_VERSION, NODE_VERSION, PLATFORMS, PNPM_VERSION


ROOT = Path(__file__).resolve().parents[1]


class ManifestTests(unittest.TestCase):
    def test_runtime_package_and_lock_match_pins(self) -> None:
        package = json.loads((ROOT / "runtime-package" / "package.json").read_text(encoding="utf-8"))
        lock = json.loads((ROOT / "runtime-package" / "package-lock.json").read_text(encoding="utf-8"))
        expected = {"@deepseek-ai/dsh": DSH_VERSION, "pnpm": PNPM_VERSION}
        self.assertEqual(package["dependencies"], expected)
        self.assertEqual(package["allowScripts"], ALLOWED_INSTALL_SCRIPTS)
        self.assertEqual(lock["packages"][""]["dependencies"], expected)
        self.assertEqual(lock["packages"]["node_modules/@deepseek-ai/dsh"]["version"], DSH_VERSION)
        self.assertEqual(lock["packages"]["node_modules/pnpm"]["version"], PNPM_VERSION)
        install_script_packages = {
            f"{path.rsplit('node_modules/', 1)[1]}@{metadata['version']}": True
            for path, metadata in lock["packages"].items()
            if path and metadata.get("hasInstallScript") is True
        }
        self.assertEqual(install_script_packages, ALLOWED_INSTALL_SCRIPTS)

    def test_supported_platforms_pin_node_checksums(self) -> None:
        self.assertEqual(set(PLATFORMS), {"win-x64", "linux-x64", "mac-x64", "mac-arm64"})
        for name, spec in PLATFORMS.items():
            with self.subTest(platform=name):
                self.assertIn(NODE_VERSION, spec.node_archive)
                self.assertRegex(spec.node_sha256, r"^[0-9a-f]{64}$")
                self.assertTrue(spec.node_url.startswith("https://nodejs.org/dist/"))


if __name__ == "__main__":
    unittest.main()
