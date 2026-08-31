#!/usr/bin/env bash
set -euo pipefail

bundle_root="${1:?usage: smoke_web.sh <extracted bundle root>}"
bundle_root="$(cd "$bundle_root" && pwd)"
export DSH_NO_START=1
export DSH_TELEMETRY_DISABLED=1
"$bundle_root/install.sh" --portable --no-start
"$bundle_root/verify.sh"
port="$($bundle_root/runtime/node/bin/node -e "const s=require('node:net').createServer();s.listen(0,'127.0.0.1',()=>{process.stdout.write(String(s.address().port));s.close()})")"
"$bundle_root/launch.sh" --no-open --port "$port"
"$bundle_root/shutdown.sh"
"$bundle_root/uninstall.sh" --remove-home
