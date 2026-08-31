from __future__ import annotations

import tempfile
import unittest
import zipfile
import subprocess
from pathlib import Path

from packaging.build_bundle import safe_extract_zip
from packaging.manifest import host_platform


class PackagingTests(unittest.TestCase):
    def test_host_platform_is_supported(self) -> None:
        self.assertIn(host_platform(), {"win-x64", "linux-x64", "mac-x64", "mac-arm64"})

    def test_zip_traversal_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temp_name:
            root = Path(temp_name)
            archive = root / "bad.zip"
            with zipfile.ZipFile(archive, "w") as output:
                output.writestr("../escape.txt", "bad")
            with self.assertRaisesRegex(RuntimeError, "unsafe zip member"):
                safe_extract_zip(archive, root / "extract")

    def test_unix_state_round_trip_preserves_base64_padding(self) -> None:
        common = Path(__file__).resolve().parents[1] / "installers" / "common_unix.sh"
        with tempfile.TemporaryDirectory() as temp_name:
            bundle = Path(temp_name) / "bundle"
            bundle.mkdir()
            script = r'''
source "$1"
DSH_STATE_INSTALL_HOME=/tmp/install
DSH_STATE_DSH_HOME=/tmp/ab
DSH_STATE_PORTABLE=1
DSH_STATE_PLATFORM=mac-arm64
DSH_STATE_VERSION=0.1.2-alpha.2
dsh_write_state "$2/.dsh-installer-state.env"
DSH_PORTABLE_MODE=1 dsh_read_state "$2"
[[ "$DSH_STATE_DSH_HOME" == /tmp/ab ]]
'''
            subprocess.run(["bash", "-c", script, "_", str(common), str(bundle)], check=True)


if __name__ == "__main__":
    unittest.main()
