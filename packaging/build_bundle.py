#!/usr/bin/env python3
"""Build a native, self-contained DeepSeek Harness installer archive."""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import os
import shutil
import stat
import subprocess
import tarfile
import tempfile
import urllib.request
import urllib.error
import zipfile
from datetime import datetime, timezone
from pathlib import Path

try:
    from .manifest import (
        DSH_UPSTREAM_COMMIT,
        DSH_UPSTREAM_REF,
        DSH_VERSION,
        NODE_VERSION,
        PLATFORMS,
        PNPM_VERSION,
        PROJECT_VERSION,
        SOURCE_DATE_EPOCH,
        PlatformSpec,
        ALLOWED_INSTALL_SCRIPTS,
        host_platform,
    )
except ImportError:
    from manifest import (
        DSH_UPSTREAM_COMMIT,
        DSH_UPSTREAM_REF,
        DSH_VERSION,
        NODE_VERSION,
        PLATFORMS,
        PNPM_VERSION,
        PROJECT_VERSION,
        SOURCE_DATE_EPOCH,
        PlatformSpec,
        ALLOWED_INSTALL_SCRIPTS,
        host_platform,
    )


ROOT = Path(__file__).resolve().parents[1]
RUNTIME_PACKAGE = ROOT / "runtime-package"
BUNDLE_PREFIX = "deepseek-harness-offline-installer"
UPSTREAM_RAW = f"https://raw.githubusercontent.com/deepseek-ai/deepseek-harness/{DSH_UPSTREAM_COMMIT}"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def run(command: list[str], *, cwd: Path, env: dict[str, str] | None = None) -> str:
    print("+", " ".join(command))
    completed = subprocess.run(
        command,
        cwd=cwd,
        env=env,
        check=True,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    if completed.stdout.strip():
        print(completed.stdout.rstrip())
    return completed.stdout.strip()


def required_command(name: str) -> str:
    """Resolve commands explicitly so Windows can launch npm.cmd via CreateProcess."""

    executable = shutil.which(name)
    if executable is None:
        raise RuntimeError(f"required build command is not available on PATH: {name}")
    return executable


def verify_runtime_lock() -> None:
    manifest_path = RUNTIME_PACKAGE / "package.json"
    lock_path = RUNTIME_PACKAGE / "package-lock.json"
    if not lock_path.is_file():
        raise RuntimeError("runtime-package/package-lock.json is missing; run packaging/update_runtime_lock.py")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    dependencies = manifest.get("dependencies")
    expected = {"@deepseek-ai/dsh": DSH_VERSION, "pnpm": PNPM_VERSION}
    if dependencies != expected:
            raise RuntimeError(f"runtime dependency pins must be exactly {expected!r}; found {dependencies!r}")
    if manifest.get("allowScripts") != ALLOWED_INSTALL_SCRIPTS:
        raise RuntimeError("runtime install-script allowlist does not match packaging/manifest.py")
    lock = json.loads(lock_path.read_text(encoding="utf-8"))
    root_package = lock.get("packages", {}).get("", {})
    if root_package.get("dependencies") != expected:
        raise RuntimeError("package-lock root dependencies do not match package.json; refresh the lock")
    dsh_package = lock.get("packages", {}).get("node_modules/@deepseek-ai/dsh", {})
    pnpm_package = lock.get("packages", {}).get("node_modules/pnpm", {})
    if dsh_package.get("version") != DSH_VERSION or pnpm_package.get("version") != PNPM_VERSION:
        raise RuntimeError("package-lock does not pin the expected dsh and pnpm versions")


def prepare_runtime_app(destination: Path) -> None:
    verify_runtime_lock()
    destination.mkdir(parents=True)
    shutil.copy2(RUNTIME_PACKAGE / "package.json", destination / "package.json")
    shutil.copy2(RUNTIME_PACKAGE / "package-lock.json", destination / "package-lock.json")
    environment = os.environ.copy()
    environment.update(
        {
            "npm_config_audit": "false",
            "npm_config_fund": "false",
            "npm_config_update_notifier": "false",
        }
    )
    npm = required_command("npm")
    node = required_command("node")
    run(
        [
            npm,
            "ci",
            "--omit=dev",
            "--include=optional",
            "--strict-allow-scripts",
            "--no-audit",
            "--no-fund",
        ],
        cwd=destination,
        env=environment,
    )
    dsh_bin = destination / "node_modules" / "@deepseek-ai" / "dsh" / "lib" / "bin.js"
    pnpm_bin = destination / "node_modules" / "pnpm" / "bin" / "pnpm.mjs"
    if not dsh_bin.is_file() or not pnpm_bin.is_file():
        raise RuntimeError("npm runtime closure is missing the dsh or pnpm entrypoint")
    native_probe = (
        "Promise.all([import('koffi'),import('node-pty'),"
        "import('@deepseek-ai/dsh-subprocess-local')])"
        ".then(()=>console.log('native runtime imports passed'))"
    )
    run([node, "--input-type=module", "--eval", native_probe], cwd=destination, env=environment)
    (destination / ".dsh-runtime-platform").write_text(f"{host_platform()}\n", encoding="utf-8")


def fetch_url(url: str, destination: Path) -> None:
    """Download with verified TLS, falling back to the host curl CA store."""

    partial = destination.with_name(f"{destination.name}.partial")
    partial.unlink(missing_ok=True)
    try:
        with urllib.request.urlopen(url) as response, partial.open("wb") as output:
            shutil.copyfileobj(response, output)
    except (urllib.error.URLError, OSError) as error:
        curl = shutil.which("curl")
        if curl is None:
            raise RuntimeError(f"failed to download {url}: {error}") from error
        print(f"Python TLS download failed ({error}); retrying with curl")
        subprocess.run(
            [curl, "--fail", "--location", "--retry", "3", "--output", str(partial), url],
            check=True,
        )
    partial.replace(destination)


def download_node(spec: PlatformSpec, cache_dir: Path, supplied: Path | None) -> Path:
    if supplied is not None:
        archive = supplied.resolve()
        if not archive.is_file():
            raise RuntimeError(f"Node archive does not exist: {archive}")
    else:
        cache_dir.mkdir(parents=True, exist_ok=True)
        archive = cache_dir / spec.node_archive
        if not archive.is_file() or sha256(archive) != spec.node_sha256:
            archive.unlink(missing_ok=True)
            print(f"downloading {spec.node_url}")
            fetch_url(spec.node_url, archive)
    actual = sha256(archive)
    if actual != spec.node_sha256:
        raise RuntimeError(
            f"Node archive checksum mismatch for {archive.name}: expected {spec.node_sha256}, found {actual}"
        )
    return archive


def safe_extract_zip(archive: Path, destination: Path) -> None:
    root = destination.resolve()
    with zipfile.ZipFile(archive) as source:
        for member in source.infolist():
            mode = member.external_attr >> 16
            if stat.S_ISLNK(mode):
                raise RuntimeError(f"zip symlink members are not allowed: {member.filename}")
            target = (destination / member.filename).resolve()
            if root != target and root not in target.parents:
                raise RuntimeError(f"unsafe zip member: {member.filename}")
        source.extractall(destination)


def safe_extract_tar(archive: Path, destination: Path) -> None:
    root = destination.resolve()
    with tarfile.open(archive) as source:
        for member in source.getmembers():
            target = (destination / member.name).resolve()
            if root != target and root not in target.parents:
                raise RuntimeError(f"unsafe tar member: {member.name}")
        source.extractall(destination, filter="data")


def extract_node(archive: Path, spec: PlatformSpec, destination: Path) -> None:
    with tempfile.TemporaryDirectory(prefix="dsh-node-") as raw_temp:
        raw = Path(raw_temp)
        if spec.archive_format == "zip":
            safe_extract_zip(archive, raw)
        else:
            safe_extract_tar(archive, raw)
        entries = list(raw.iterdir())
        if len(entries) != 1 or not entries[0].is_dir():
            raise RuntimeError(f"unexpected Node archive layout in {archive}")
        shutil.copytree(entries[0], destination, symlinks=True)
    executable = destination / spec.node_executable
    if not executable.is_file():
        raise RuntimeError(f"Node executable missing after extraction: {executable}")


def copy_upstream_notices(bundle_root: Path, upstream_source: Path | None) -> None:
    notice_dir = bundle_root / "licenses" / "deepseek-harness"
    notice_dir.mkdir(parents=True)
    for name in ("LICENSE", "SAFETY.md", "THIRD_PARTY_NOTICES.md"):
        destination = notice_dir / name
        if upstream_source is not None:
            source = upstream_source / name
            if not source.is_file():
                raise RuntimeError(f"pinned upstream source is missing {source}")
            shutil.copy2(source, destination)
        else:
            url = f"{UPSTREAM_RAW}/{name}"
            print(f"downloading {url}")
            fetch_url(url, destination)


def copy_installer_files(bundle_root: Path, target: str) -> None:
    common_files = [
        "README.md",
        "README.zh-CN.md",
        "LICENSE",
        "THIRD_PARTY_NOTICES.md",
    ]
    for name in common_files:
        shutil.copy2(ROOT / name, bundle_root / name)
    shutil.copytree(ROOT / "templates", bundle_root / "templates")
    shutil.copytree(ROOT / "installers", bundle_root / "installers")
    shutil.copytree(ROOT / "scripts", bundle_root / "scripts")
    if target.startswith("win-"):
        for name in (
            "install.cmd",
            "install-silent.cmd",
            "launch.cmd",
            "shutdown.cmd",
            "repair.cmd",
            "uninstall.cmd",
            "verify.cmd",
        ):
            shutil.copy2(ROOT / name, bundle_root / name)
    else:
        for name in ("install.sh", "launch.sh", "shutdown.sh", "repair.sh", "uninstall.sh", "verify.sh"):
            target_path = bundle_root / name
            shutil.copy2(ROOT / name, target_path)
            target_path.chmod(target_path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        for script in (bundle_root / "installers").glob("*.sh"):
            script.chmod(script.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        for script in (bundle_root / "scripts").glob("*.sh"):
            script.chmod(script.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def probe_runtime(bundle_root: Path, spec: PlatformSpec, target: str) -> str:
    if host_platform() != target:
        return "skipped-cross-platform"
    node = bundle_root / "runtime" / "node" / spec.node_executable
    dsh = bundle_root / "runtime" / "app" / "node_modules" / "@deepseek-ai" / "dsh" / "lib" / "bin.js"
    with tempfile.TemporaryDirectory(prefix="dsh-probe-home-") as dsh_home:
        environment = os.environ.copy()
        environment.update({"DSH_HOME": dsh_home, "DSH_TELEMETRY_DISABLED": "1"})
        version = run([str(node), str(dsh), "--version"], cwd=bundle_root, env=environment)
    if version.splitlines()[-1] != DSH_VERSION:
        raise RuntimeError(f"dsh version probe reported {version!r}; expected {DSH_VERSION!r}")
    return "passed"


def payload_entries(bundle_root: Path) -> dict[str, dict[str, str]]:
    """Describe every payload file and symlink except the self-referential indexes."""

    excluded = {"manifest.json", "payload-sha256.json"}
    entries: dict[str, dict[str, str]] = {}
    for path in sorted(bundle_root.rglob("*")):
        relative = path.relative_to(bundle_root).as_posix()
        if relative in excluded:
            continue
        if path.is_symlink():
            entries[relative] = {"type": "symlink", "target": os.readlink(path)}
        elif path.is_file():
            entries[relative] = {"type": "file", "sha256": sha256(path)}
        elif not path.is_dir():
            raise RuntimeError(f"unsupported special payload entry: {relative}")
    return entries


def write_payload_index(bundle_root: Path) -> Path:
    index = bundle_root / "payload-sha256.json"
    index.write_text(json.dumps(payload_entries(bundle_root), indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return index


def write_manifest(bundle_root: Path, target: str, spec: PlatformSpec, probe: str, payload_index: Path) -> None:
    app = bundle_root / "runtime" / "app"
    node_root = bundle_root / "runtime" / "node"
    payload = {
        "schema_version": 1,
        "project": "deepseek-harness-offline-installer",
        "project_version": PROJECT_VERSION,
        "platform": target,
        "created_at": datetime.fromtimestamp(SOURCE_DATE_EPOCH, timezone.utc).isoformat(),
        "deepseek_harness": {
            "package": "@deepseek-ai/dsh",
            "version": DSH_VERSION,
            "upstream_ref": DSH_UPSTREAM_REF,
            "upstream_commit": DSH_UPSTREAM_COMMIT,
        },
        "node": {
            "version": NODE_VERSION,
            "archive": spec.node_archive,
            "archive_sha256": spec.node_sha256,
        },
        "pnpm_version": PNPM_VERSION,
        "offline_install": True,
        "runtime_probe": probe,
        "payload_index": {
            "path": payload_index.name,
            "sha256": sha256(payload_index),
            "entries": len(json.loads(payload_index.read_text(encoding="utf-8"))),
        },
        "checksums": {
            "runtime/app/package-lock.json": sha256(app / "package-lock.json"),
            "runtime/app/node_modules/@deepseek-ai/dsh/lib/bin.js": sha256(
                app / "node_modules" / "@deepseek-ai" / "dsh" / "lib" / "bin.js"
            ),
            f"runtime/node/{spec.node_executable}": sha256(node_root / spec.node_executable),
        },
    }
    (bundle_root / "manifest.json").write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")


def normalize_tree(bundle_root: Path) -> None:
    """Normalize modes and timestamps before deterministic archive creation."""

    timestamp = (SOURCE_DATE_EPOCH, SOURCE_DATE_EPOCH)
    for path in [bundle_root, *sorted(bundle_root.rglob("*"))]:
        if path.is_symlink():
            try:
                os.utime(path, timestamp, follow_symlinks=False)
            except (NotImplementedError, OSError):
                pass
            continue
        current_mode = stat.S_IMODE(path.stat().st_mode)
        if path.is_dir():
            path.chmod(0o755)
        elif path.is_file():
            path.chmod(0o755 if current_mode & 0o111 else 0o644)
        os.utime(path, timestamp)


def deterministic_zip(bundle_root: Path, archive: Path) -> None:
    timestamp = datetime.fromtimestamp(SOURCE_DATE_EPOCH, timezone.utc).timetuple()[:6]
    with zipfile.ZipFile(archive, "w") as output:
        for path in [bundle_root, *sorted(bundle_root.rglob("*"))]:
            relative = path.relative_to(bundle_root.parent).as_posix()
            if path.is_symlink():
                raise RuntimeError(f"Windows bundle unexpectedly contains a symlink: {relative}")
            is_directory = path.is_dir()
            name = f"{relative}/" if is_directory else relative
            info = zipfile.ZipInfo(name, date_time=timestamp)
            info.create_system = 3
            mode = 0o755 if is_directory or stat.S_IMODE(path.stat().st_mode) & 0o111 else 0o644
            info.external_attr = ((stat.S_IFDIR if is_directory else stat.S_IFREG) | mode) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            data = b"" if is_directory else path.read_bytes()
            output.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)


def create_archive(bundle_root: Path, output_dir: Path, target: str) -> Path:
    output_dir.mkdir(parents=True, exist_ok=True)
    normalize_tree(bundle_root)
    if target.startswith("win-"):
        archive = output_dir / f"{bundle_root.name}.zip"
        archive.unlink(missing_ok=True)
        deterministic_zip(bundle_root, archive)
    else:
        archive = output_dir / f"{bundle_root.name}.tar.gz"
        archive.unlink(missing_ok=True)
        with archive.open("wb") as raw:
            with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=SOURCE_DATE_EPOCH) as compressed:
                with tarfile.open(fileobj=compressed, mode="w") as output:
                    def canonical(info: tarfile.TarInfo) -> tarfile.TarInfo:
                        info.uid = 0
                        info.gid = 0
                        info.uname = ""
                        info.gname = ""
                        info.mtime = SOURCE_DATE_EPOCH
                        return info

                    for path in [bundle_root, *sorted(bundle_root.rglob("*"))]:
                        relative = path.relative_to(bundle_root.parent).as_posix()
                        output.add(path, arcname=relative, recursive=False, filter=canonical)
    checksum = sha256(archive)
    (output_dir / f"{archive.name}.sha256").write_text(f"{checksum}  {archive.name}\n", encoding="utf-8")
    return archive


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=sorted(PLATFORMS), default=host_platform())
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    parser.add_argument("--cache", type=Path, default=ROOT / "build" / "cache")
    parser.add_argument("--node-archive", type=Path)
    parser.add_argument(
        "--runtime-app",
        type=Path,
        help="prebuilt platform-native runtime app; skips npm ci and permits cross-host assembly",
    )
    parser.add_argument(
        "--upstream-source",
        type=Path,
        help="pinned DeepSeek Harness source checkout used for license/notice files",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    target: str = args.platform
    spec = PLATFORMS[target]
    current = host_platform()
    if args.runtime_app is None and current != target:
        raise RuntimeError(
            f"native npm dependencies must be prepared on the target platform: host={current}, target={target}; "
            "build on a native runner or supply --runtime-app"
        )
    upstream_source = args.upstream_source.resolve() if args.upstream_source else None
    if upstream_source is not None:
        actual_commit = run(["git", "rev-parse", "HEAD"], cwd=upstream_source)
        if actual_commit != DSH_UPSTREAM_COMMIT:
            raise RuntimeError(
                f"upstream source commit mismatch: expected {DSH_UPSTREAM_COMMIT}, found {actual_commit}"
            )

    with tempfile.TemporaryDirectory(prefix="dsh-bundle-") as temp_name:
        temp = Path(temp_name)
        bundle_root = temp / f"{BUNDLE_PREFIX}-{target}"
        runtime_root = bundle_root / "runtime"
        app_root = runtime_root / "app"
        runtime_root.mkdir(parents=True)

        if args.runtime_app is None:
            prepare_runtime_app(app_root)
        else:
            source_app = args.runtime_app.resolve()
            if not (source_app / "node_modules" / "@deepseek-ai" / "dsh" / "lib" / "bin.js").is_file():
                raise RuntimeError(f"prepared runtime app is incomplete: {source_app}")
            runtime_platform = source_app / ".dsh-runtime-platform"
            if not runtime_platform.is_file() or runtime_platform.read_text(encoding="utf-8").strip() != target:
                raise RuntimeError(f"prepared runtime app has no matching platform marker for {target}: {source_app}")
            shutil.copytree(source_app, app_root, symlinks=True)
            verify_runtime_lock()

        node_archive = download_node(spec, args.cache.resolve(), args.node_archive)
        extract_node(node_archive, spec, runtime_root / "node")
        copy_installer_files(bundle_root, target)
        copy_upstream_notices(bundle_root, upstream_source)
        probe = probe_runtime(bundle_root, spec, target)
        payload_index = write_payload_index(bundle_root)
        write_manifest(bundle_root, target, spec, probe, payload_index)
        archive = create_archive(bundle_root, args.output.resolve(), target)
        print(f"created {archive}")
        print(f"sha256 {sha256(archive)}")


if __name__ == "__main__":
    main()
