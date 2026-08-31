#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common_unix.sh
source "$SCRIPT_DIR/common_unix.sh"
remove_home=0
[[ "${1:-}" != --remove-home ]] || remove_home=1
case "${DSH_UNINSTALL_REMOVE_HOME:-}" in 1|true|TRUE|yes|YES|on|ON) remove_home=1 ;; esac
dsh_read_state
install_home="$(dsh_assert_safe_path "$DSH_STATE_INSTALL_HOME")"
removable_home=''
if [[ $remove_home -eq 1 ]]; then
  removable_home="$(dsh_assert_removable_home "$DSH_STATE_DSH_HOME")"
fi
if [[ "$DSH_STATE_PORTABLE" != 1 ]]; then
  [[ -f "$install_home/manifest.json" ]] || { printf 'Refusing to remove install root without manifest: %s\n' "$install_home" >&2; exit 1; }
fi
if dsh_stop_server; then
  :
else
  stop_status=$?
  [[ $stop_status -ne 2 ]] || exit "$stop_status"
fi
if [[ "$DSH_STATE_PORTABLE" == 1 ]]; then
  rm -rf -- "$install_home/bin"
  rm -f -- "$DSH_STATE_PATH"
  printf 'Portable launchers removed; extracted payload preserved.\n'
else
  if [[ -L "$HOME/.local/bin/dsh" && "$(readlink "$HOME/.local/bin/dsh")" == "$install_home/bin/dsh" ]]; then
    rm -f "$HOME/.local/bin/dsh"
  fi
  rm -rf -- "$install_home"
  rm -f -- "$DSH_STATE_PATH"
  printf 'Runtime removed: %s\n' "$install_home"
fi
if [[ $remove_home -eq 1 ]]; then
  rm -rf -- "$removable_home"
  printf 'User data removed: %s\n' "$removable_home"
else
  printf 'User data preserved: %s\n' "$DSH_STATE_DSH_HOME"
fi
