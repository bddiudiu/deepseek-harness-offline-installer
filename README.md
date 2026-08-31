# DeepSeek Harness Offline Installer

[简体中文](README.zh-CN.md)

This project builds one-click, offline-installable bundles for the official
[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) `dsh` CLI.
It follows the official npm launch contract while packaging the complete npm
runtime closure, pnpm, and a portable Node.js runtime. End users do not need to
install Node.js, pnpm, Git, or contact npm/GitHub during installation.

The installer project is independent from DeepSeek AI. DeepSeek Harness is a
developer preview and can make compatibility-breaking changes. The pinned
release is `@deepseek-ai/dsh@0.1.2-alpha.2` from upstream tag
`dsh-v0.1.2-alpha.2` and commit
`0a53fb55bea101816fa226bb964ae2bed71c343b`.

## Bundle contents

- Official `@deepseek-ai/dsh` package and its locked production dependency
  closure.
- Portable Node.js `24.20.0`, verified against the checksum published by
  nodejs.org.
- pnpm `11.7.0` on the private runtime `PATH`, so `dsh plugin` works without a
  global pnpm installation. Installing a registry plugin still needs network
  access; the base Harness install does not.
- Install, launch, shutdown, repair, uninstall, and verification helpers.
- The exact upstream DeepSeek Harness license, safety notice, and third-party
  notices from the pinned commit.

## Install

### Windows x64

Extract `deepseek-harness-offline-installer-win-x64.zip`, then double-click or
run:

```cmd
install.cmd
```

The default runtime is `C:\Program Files\StarSoftComm\ZhanClaw\Deepseek`, and
Harness data defaults to `C:\ProgramData\SSC\Deepseek`. The default install
requires administrator rights. `install.cmd` requests UAC elevation, grants the
local standard Users group modify access to the Harness data directory, and adds
only its `bin` directory to the initiating user's `Path`. It validates
`dsh --version` and starts the Web UI at `http://127.0.0.1:3080`. Repair or
upgrade preserves locations recorded by an existing installation.

Portable mode keeps the runtime, generated launchers, and `.dsh` data in the
extracted directory and does not change environment variables or `Path`:

```cmd
install.cmd -Portable
```

Helpers:

```cmd
launch.cmd
shutdown.cmd
verify.cmd
repair.cmd
uninstall.cmd
```

Use `uninstall.cmd -RemoveHome` only when the Harness settings, credentials,
sessions, logs, and other data under `DSH_HOME` should also be deleted. Ordinary
uninstall preserves that directory.

#### Environment variables and silent install

No directory chooser is used. Set `DSH_INSTALL_HOME` for the runtime and
`DSH_HOME` for Harness user data; the two directories must be separate and
must not contain one another:

```cmd
set "DSH_INSTALL_HOME=D:\Apps\DeepSeek Harness"
set "DSH_HOME=D:\Data\DeepSeek Harness"
install-silent.cmd -StatusFile "D:\Logs\dsh-install.json" -LogFile "D:\Logs\dsh-install.log"
```

`install-silent.cmd` is non-interactive, never pauses or opens a browser, never
shows a UAC prompt, and does not start Harness by default. Invoke it from an already
elevated CMD, PowerShell, or deployment system when using the default locations;
insufficient privileges produce a failed status and non-zero exit code. Custom
locations that are both writable by the current user do not require elevation.
Exit code `0` means success. Use `-NoPath` to leave the user `Path` unchanged,
`-Portable` for portable mode,
`-StatusFile <path>` for atomic machine-readable status JSON, and
`-LogFile <path>` for the complete install log. If only `-StatusFile` is set,
the log uses the same base name with a `.log` extension. To start the service
without opening a browser afterwards, run `launch.cmd -NoOpen`.

A successful non-portable install persists the resolved `DSH_INSTALL_HOME` and
`DSH_HOME` as current-user environment variables. Explicit process environment
variables take precedence over the previous installer state during repair or
upgrade.

### macOS and Linux

Extract the matching archive and run:

```sh
./install.sh
```

The default runtime is `${XDG_DATA_HOME:-$HOME/.local/share}/deepseek-harness`;
user data stays at `${DSH_HOME:-$HOME/.dsh}`. A `dsh` symlink is created under
`$HOME/.local/bin` when that path is free. The installer never edits shell
startup files.

Portable mode and helpers:

```sh
./install.sh --portable
./launch.sh
./shutdown.sh
./verify.sh
./repair.sh
./uninstall.sh
```

## Configure a model

Open the Web UI and use **Settings → Models**. The installer does not request,
read, print, or persist API keys. DeepSeek Harness stores UI-entered credentials
in `$DSH_HOME/.credentials.yaml`; settings keep only a credential reference.
Environment-based deployment can use `DEEPSEEK_API_KEY` and optionally
`DEEPSEEK_BASE_URL`. See `templates/dsh.env.example`.

## Build

Bundle creation requires network access to resolve the locked npm closure and
download the pinned Node archive; end-user installation is offline. The
dependency lock is committed. Build on the same native operating system and
CPU as the target because the npm closure contains native packages:

```sh
python3 packaging/build_bundle.py \
  --platform mac-arm64 \
  --upstream-source /path/to/deepseek-harness \
  --output dist
```

Supported targets are `win-x64`, `linux-x64`, `mac-x64`, and `mac-arm64`.
GitHub Actions currently builds Windows x64 as the primary release artifact;
the other targets use the same native-runner build contract.

Manually running the `Build DeepSeek Harness Offline Installer` workflow creates
a `v<DeepSeek Harness version>-<Actions run number>` GitHub Release with the ZIP
and SHA-256 sidecar. It then uploads those files under
`${ALIYUN_OSS_PREFIX:-deepseek-harness}/<version>-<run number>/` and refreshes
`${ALIYUN_OSS_PREFIX:-deepseek-harness}/latest.json` with the public Windows ZIP
and checksum URLs.

OSS publishing requires the repository secrets `ALIYUN_OSS_BUCKET`,
`ALIYUN_OSS_ENDPOINT`, `ALIYUN_OSS_ACCESS_KEY_ID`,
`ALIYUN_OSS_ACCESS_KEY_SECRET`, and `ALIYUN_OSS_PUBLIC_BASE_URL`. The optional
repository variable `ALIYUN_OSS_PREFIX` overrides the default prefix.

To intentionally update upstream versions:

1. Review the new DeepSeek Harness release, safety notice, license, Node engine,
   native dependencies, and migration notes.
2. Update the pins and Node checksums in `packaging/manifest.py`.
3. Update exact dependencies in `runtime-package/package.json`.
4. Run `python3 packaging/update_runtime_lock.py`.
5. Run the complete validation and build a native bundle.

## Validation

```sh
python3 -m unittest discover -s tests -v
python3 -m compileall -q packaging scripts tests
bash -n install.sh launch.sh shutdown.sh repair.sh uninstall.sh verify.sh installers/*.sh scripts/*.sh
python3 packaging/build_bundle.py --platform <native-platform> --output dist
python3 scripts/verify_archive.py dist/deepseek-harness-offline-installer-<platform>.*
```

Windows CI additionally parses every PowerShell file, performs a portable
install, runs `verify.cmd`, starts the Web UI without opening a browser, probes
HTTP readiness, shuts it down, and uninstalls the portable launchers.

## Security and scope

DeepSeek Harness can execute model-generated code and commands, load plugins,
and access files, processes, credentials, and networks available to it. Its
sandbox and approval controls reduce risk but are not absolute isolation. Use
least privilege, keep backups, review plugins and proposed commands, and prefer
a disposable environment for untrusted workloads. Generated bundles include
the complete upstream `SAFETY.md`.

The Web UI binds to loopback by default. This installer does not expose it on a
LAN or the public Internet, does not configure a service or startup task, and
does not change firewall rules.
