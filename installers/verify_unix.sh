#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common_unix.sh
source "$SCRIPT_DIR/common_unix.sh"
dsh_read_state
dsh_assert_runtime
dsh_set_runtime_env
probe_home="$(mktemp -d "${TMPDIR:-/tmp}/dsh-verify.XXXXXX")"
trap 'rm -rf -- "$probe_home"' EXIT
export DSH_HOME="$probe_home"
export DSH_TELEMETRY_DISABLED=1
version="$("$(dsh_node_path)" "$(dsh_bin_path)" --version)"
[[ "$version" == "$DSH_STATE_VERSION" ]] || { printf 'Version mismatch: state=%s runtime=%s\n' "$DSH_STATE_VERSION" "$version" >&2; exit 1; }
help_file="$probe_home/web-help.txt"
"$(dsh_node_path)" "$(dsh_bin_path)" web --help > "$help_file"
grep -q -- '--port' "$help_file"
printf 'Verification passed: DeepSeek Harness %s at %s\n' "$version" "$DSH_STATE_INSTALL_HOME"
