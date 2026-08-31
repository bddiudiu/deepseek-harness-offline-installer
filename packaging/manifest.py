"""Pinned release inputs and supported bundle platforms."""

from __future__ import annotations

import platform
import sys
from dataclasses import dataclass


PROJECT_VERSION = "0.1.0"
DSH_VERSION = "0.1.2-alpha.2"
DSH_UPSTREAM_REF = f"dsh-v{DSH_VERSION}"
DSH_UPSTREAM_COMMIT = "0a53fb55bea101816fa226bb964ae2bed71c343b"
SOURCE_DATE_EPOCH = 1788097073
NODE_VERSION = "24.20.0"
PNPM_VERSION = "11.7.0"
ALLOWED_INSTALL_SCRIPTS = {
    "@deepseek-ai/dsh-subprocess-local@0.1.2-alpha.2": True,
    "@google/genai@1.52.0": True,
    "koffi@3.1.6": True,
    "node-pty@1.2.0-beta.15": True,
    "protobufjs@7.6.6": True,
}


@dataclass(frozen=True)
class PlatformSpec:
    """One supported native runtime target."""

    name: str
    node_archive: str
    node_sha256: str
    node_executable: str
    archive_format: str

    @property
    def node_url(self) -> str:
        return f"https://nodejs.org/dist/v{NODE_VERSION}/{self.node_archive}"


PLATFORMS = {
    "win-x64": PlatformSpec(
        name="win-x64",
        node_archive=f"node-v{NODE_VERSION}-win-x64.zip",
        node_sha256="6cac9ffbca8f6a47091e4b5c772e0606049c3871cb67d900c0cedde630e545ba",
        node_executable="node.exe",
        archive_format="zip",
    ),
    "linux-x64": PlatformSpec(
        name="linux-x64",
        node_archive=f"node-v{NODE_VERSION}-linux-x64.tar.xz",
        node_sha256="2f2c0da162318f0de47665410c7c8c2ed3d36c8f3105de4bbc61176c70a7cbf2",
        node_executable="bin/node",
        archive_format="tar.xz",
    ),
    "mac-x64": PlatformSpec(
        name="mac-x64",
        node_archive=f"node-v{NODE_VERSION}-darwin-x64.tar.gz",
        node_sha256="9e5b2644cf107befb6aefca676b96d3296bc10138096f022ed378d6233ed81f4",
        node_executable="bin/node",
        archive_format="tar.gz",
    ),
    "mac-arm64": PlatformSpec(
        name="mac-arm64",
        node_archive=f"node-v{NODE_VERSION}-darwin-arm64.tar.gz",
        node_sha256="40e5607e5ecb3db9192723776da2d75d966260fc74a7a9e731c1bd67dda96bc8",
        node_executable="bin/node",
        archive_format="tar.gz",
    ),
}


def host_platform() -> str:
    """Return the packaging platform name for the current host."""

    machine = platform.machine().lower()
    is_x64 = machine in {"amd64", "x86_64", "x64"}
    is_arm64 = machine in {"arm64", "aarch64"}
    if sys.platform == "win32" and is_x64:
        return "win-x64"
    if sys.platform.startswith("linux") and is_x64:
        return "linux-x64"
    if sys.platform == "darwin" and is_x64:
        return "mac-x64"
    if sys.platform == "darwin" and is_arm64:
        return "mac-arm64"
    raise RuntimeError(f"unsupported build host: sys.platform={sys.platform!r}, machine={machine!r}")
