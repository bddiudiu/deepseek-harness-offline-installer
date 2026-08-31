#!/usr/bin/env python3
"""Inspect a generated installer archive without trusting its file names."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
import re
import os
import stat
import tarfile
import tempfile
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from packaging.manifest import DSH_UPSTREAM_COMMIT, DSH_VERSION, NODE_VERSION, PNPM_VERSION  # noqa: E402


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def safe_target(root: Path, name: str) -> Path:
    target = (root / name).resolve()
    if target != root.resolve() and root.resolve() not in target.parents:
        raise RuntimeError(f"unsafe archive member: {name}")
    return target


def extract(archive: Path, destination: Path) -> None:
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive) as source:
            for member in source.infolist():
                mode = member.external_attr >> 16
                if stat.S_ISLNK(mode):
                    raise RuntimeError(f"zip symlink members are not allowed: {member.filename}")
                safe_target(destination, member.filename)
            source.extractall(destination)
    else:
        with tarfile.open(archive) as source:
            for member in source.getmembers():
                safe_target(destination, member.name)
                if not (member.isdir() or member.isfile() or member.issym()):
                    raise RuntimeError(f"unsupported tar member type: {member.name}")
            source.extractall(destination, filter="data")


def verify(archive: Path) -> None:
    sidecar = archive.with_name(f"{archive.name}.sha256")
    if not sidecar.is_file():
        raise RuntimeError(f"archive checksum sidecar is missing: {sidecar}")
    sidecar_text = sidecar.read_text(encoding="utf-8")
    match = re.fullmatch(r"([0-9a-f]{64})  ([^\r\n]+)\n", sidecar_text)
    if match is None or match.group(2) != archive.name:
        raise RuntimeError(f"invalid archive checksum sidecar: {sidecar}")
    expected = match.group(1)
    actual = sha256(archive)
    if actual != expected:
        raise RuntimeError(f"archive checksum mismatch: expected {expected}, found {actual}")

    with tempfile.TemporaryDirectory(prefix="dsh-archive-verify-") as temp_name:
        temp = Path(temp_name)
        extract(archive, temp)
        entries = list(temp.iterdir())
        if len(entries) != 1 or not entries[0].is_dir():
            raise RuntimeError("archive must contain exactly one root directory")
        bundle = entries[0]
        manifest = json.loads((bundle / "manifest.json").read_text(encoding="utf-8"))
        payload_index_relative = manifest["payload_index"]["path"]
        if payload_index_relative != "payload-sha256.json":
            raise RuntimeError(f"unexpected payload index path: {payload_index_relative!r}")
        payload_index_path = safe_target(bundle, payload_index_relative)
        if not payload_index_path.is_file() or payload_index_path.is_symlink():
            raise RuntimeError("payload index must be a regular file")
        if sha256(payload_index_path) != manifest["payload_index"]["sha256"]:
            raise RuntimeError("payload index checksum does not match manifest")
        indexed = json.loads(payload_index_path.read_text(encoding="utf-8"))
        actual_entries: dict[str, dict[str, str]] = {}
        for path in sorted(bundle.rglob("*")):
            relative = path.relative_to(bundle).as_posix()
            if relative in {"manifest.json", payload_index_relative}:
                continue
            if path.is_symlink():
                actual_entries[relative] = {"type": "symlink", "target": os.readlink(path)}
            elif path.is_file():
                actual_entries[relative] = {"type": "file", "sha256": sha256(path)}
            elif not path.is_dir():
                raise RuntimeError(f"unsupported special payload entry: {relative}")
        if actual_entries != indexed:
            missing = sorted(set(indexed) - set(actual_entries))[:10]
            extra = sorted(set(actual_entries) - set(indexed))[:10]
            changed = sorted(
                key for key in set(indexed) & set(actual_entries) if indexed[key] != actual_entries[key]
            )[:10]
            raise RuntimeError(f"payload index mismatch: missing={missing}, extra={extra}, changed={changed}")
        if manifest["payload_index"]["entries"] != len(indexed):
            raise RuntimeError("payload index entry count does not match manifest")
        expected_fields = {
            "deepseek_harness.version": (manifest["deepseek_harness"]["version"], DSH_VERSION),
            "deepseek_harness.upstream_commit": (
                manifest["deepseek_harness"]["upstream_commit"],
                DSH_UPSTREAM_COMMIT,
            ),
            "node.version": (manifest["node"]["version"], NODE_VERSION),
            "pnpm_version": (manifest["pnpm_version"], PNPM_VERSION),
            "offline_install": (manifest["offline_install"], True),
        }
        for label, (actual, expected) in expected_fields.items():
            if actual != expected:
                raise RuntimeError(f"{label}: expected {expected!r}, found {actual!r}")

        platform = manifest["platform"]
        node_executable = "runtime/node/node.exe" if platform == "win-x64" else "runtime/node/bin/node"
        required = [
            node_executable,
            "runtime/app/package-lock.json",
            "runtime/app/node_modules/@deepseek-ai/dsh/lib/bin.js",
            "runtime/app/node_modules/pnpm/bin/pnpm.mjs",
            "licenses/deepseek-harness/LICENSE",
            "licenses/deepseek-harness/SAFETY.md",
            "licenses/deepseek-harness/THIRD_PARTY_NOTICES.md",
        ]
        required.extend(
            ["install.cmd", "install-silent.cmd", "launch.cmd", "uninstall.cmd"]
            if platform == "win-x64"
            else ["install.sh", "launch.sh", "uninstall.sh"]
        )
        for relative in required:
            if not (bundle / relative).is_file():
                raise RuntimeError(f"required bundle file is missing: {relative}")
        for relative, expected in manifest["checksums"].items():
            checksum_path = safe_target(bundle, relative)
            if not checksum_path.is_file() or checksum_path.is_symlink():
                raise RuntimeError(f"checksum target must be a regular file: {relative}")
            actual = sha256(checksum_path)
            if actual != expected:
                raise RuntimeError(f"payload checksum mismatch for {relative}")
        forbidden = [
            path
            for path in (
                bundle / ".env",
                bundle / ".npmrc",
                bundle / "runtime" / "app" / ".env",
                bundle / "runtime" / "app" / ".npmrc",
            )
            if path.exists()
        ]
        if forbidden:
            raise RuntimeError(f"bundle contains environment/config secret candidates: {forbidden}")
        print(
            f"verified {archive.name}: platform={platform}, dsh={DSH_VERSION}, "
            f"node={NODE_VERSION}, pnpm={PNPM_VERSION}"
        )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    verify(args.archive.resolve())


if __name__ == "__main__":
    main()
