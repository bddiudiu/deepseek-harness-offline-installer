#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common_unix.sh
source "$SCRIPT_DIR/common_unix.sh"

portable=0
no_start=0
no_path_shim=0
for arg in "$@"; do
  case "$arg" in
    --portable) portable=1 ;;
    --no-start) no_start=1 ;;
    --no-path-shim) no_path_shim=1 ;;
    *) printf 'Unknown option: %s\n' "$arg" >&2; exit 2 ;;
  esac
done
case "${DSH_PORTABLE_MODE:-}" in 1|true|TRUE|yes|YES|on|ON) portable=1 ;; esac
case "${DSH_NO_START:-}" in 1|true|TRUE|yes|YES|on|ON) no_start=1 ;; esac

bundle_root="$(dsh_bundle_root)"
payload_runtime="$bundle_root/runtime"
[[ -x "$payload_runtime/node/bin/node" ]] || { printf 'This is not a Unix bundle.\n' >&2; exit 1; }
[[ -f "$bundle_root/manifest.json" ]] || { printf 'Bundle manifest is missing.\n' >&2; exit 1; }
version="$($payload_runtime/node/bin/node -e "const m=require(process.argv[1]);process.stdout.write(m.deepseek_harness.version)" "$bundle_root/manifest.json")"
platform="$($payload_runtime/node/bin/node -e "const m=require(process.argv[1]);process.stdout.write(m.platform)" "$bundle_root/manifest.json")"

if [[ $portable -eq 1 ]]; then
  install_home="$(dsh_assert_safe_path "$bundle_root")"
else
  install_home="$(dsh_assert_safe_path "${DSH_INSTALL_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/deepseek-harness}")"
fi
if [[ $portable -eq 1 && -z "${DSH_HOME:-}" ]]; then
  dsh_home="$bundle_root/.dsh"
else
  dsh_home="${DSH_HOME:-$HOME/.dsh}"
fi
dsh_home="$(dsh_assert_safe_path "$dsh_home")"
mkdir -p "$dsh_home"

stage=''
backup=''
swapped=0
committed=0
home_marker_created=0
old_service_stopped=0
old_install_home=''
old_portable=0
old_port=3080
state_path="$(dsh_global_state)"
[[ $portable -eq 0 ]] || state_path="$(dsh_portable_state "$bundle_root")"
previous_state="$state_path.previous.$$"
had_previous_state=0
if [[ -f "$state_path" ]]; then
  cp "$state_path" "$previous_state"
  had_previous_state=1
fi
rollback_on_exit() {
  status=$?
  if [[ $status -ne 0 && $committed -eq 0 ]]; then
    set +e
    if [[ $portable -eq 0 && $swapped -eq 1 && -n "$backup" && -d "$backup" ]]; then
      rm -rf -- "$install_home"
      mv "$backup" "$install_home"
    fi
    if [[ $had_previous_state -eq 1 ]]; then
      mkdir -p "$(dirname "$state_path")"
      mv -f "$previous_state" "$state_path"
    else
      rm -f -- "$state_path" "$previous_state"
    fi
    if [[ $home_marker_created -eq 1 ]]; then
      rm -f -- "$(dsh_home_marker "$dsh_home")"
    fi
    if [[ $old_service_stopped -eq 1 && -n "$old_install_home" ]]; then
      old_script_directory='installer'
      [[ $old_portable -eq 0 ]] || old_script_directory='installers'
      old_manager="$old_install_home/$old_script_directory/manage_unix.sh"
      if [[ -x "$old_manager" ]]; then
        DSH_PORTABLE_MODE="$old_portable" "$old_manager" launch --port "$old_port" --no-open >/dev/null 2>&1 || \
          printf 'Warning: the previous runtime was restored but its Web UI could not be restarted.\n' >&2
      fi
    fi
  else
    rm -f -- "$previous_state"
  fi
}
trap rollback_on_exit EXIT

if dsh_read_state "$bundle_root" 2>/dev/null; then
  old_install_home="$DSH_STATE_INSTALL_HOME"
  old_portable="$DSH_STATE_PORTABLE"
  old_pid_file="$(dsh_pid_file)"
  if [[ -f "$old_pid_file" ]]; then
    candidate_port="$(sed -n '2p' "$old_pid_file")"
    if [[ "$candidate_port" =~ ^[0-9]+$ ]] && (( candidate_port >= 1 && candidate_port <= 65535 )); then
      old_port="$candidate_port"
    fi
  fi
  if dsh_stop_server; then
    old_service_stopped=1
  else
    stop_status=$?
    [[ $stop_status -ne 2 ]] || exit "$stop_status"
  fi
fi

if [[ $portable -eq 0 ]]; then
  parent="$(dirname "$install_home")"
  stage="$install_home.new-$$"
  backup="$install_home.backup-$$"
  mkdir -p "$parent"
  rm -rf -- "$stage" "$backup"
  mkdir -p "$stage"
  cp -R "$bundle_root/runtime" "$stage/runtime"
  cp -R "$bundle_root/installers" "$stage/installer"
  cp -R "$bundle_root/licenses" "$stage/licenses"
  cp "$bundle_root/manifest.json" "$bundle_root/README.md" "$bundle_root/README.zh-CN.md" \
    "$bundle_root/LICENSE" "$bundle_root/THIRD_PARTY_NOTICES.md" "$stage/"
  [[ ! -e "$install_home" ]] || mv "$install_home" "$backup"
  if ! mv "$stage" "$install_home"; then
    [[ ! -e "$backup" ]] || mv "$backup" "$install_home"
    exit 1
  fi
  swapped=1
fi

script_directory="installer"
[[ $portable -eq 0 ]] || script_directory="installers"
bin_home="$install_home/bin"
mkdir -p "$bin_home"
printf '%s\n' "$dsh_home" > "$install_home/.dsh-home"
chmod 600 "$install_home/.dsh-home"
cat > "$bin_home/dsh" <<'SHIM'
#!/usr/bin/env bash
set -euo pipefail
install_home="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -z "${DSH_HOME:-}" ]]; then IFS= read -r DSH_HOME < "$install_home/.dsh-home"; export DSH_HOME; fi
export DSH_INSTALL_HOME="$install_home"
export PATH="$install_home/runtime/app/node_modules/.bin:$install_home/runtime/node/bin:$PATH"
exec "$install_home/runtime/node/bin/node" "$install_home/runtime/app/node_modules/@deepseek-ai/dsh/lib/bin.js" "$@"
SHIM
cat > "$bin_home/dsh-launch" <<SHIM
#!/usr/bin/env bash
exec "$install_home/$script_directory/manage_unix.sh" launch "\$@"
SHIM
cat > "$bin_home/dsh-shutdown" <<SHIM
#!/usr/bin/env bash
exec "$install_home/$script_directory/manage_unix.sh" shutdown "\$@"
SHIM
cat > "$bin_home/dsh-verify" <<SHIM
#!/usr/bin/env bash
exec "$install_home/$script_directory/verify_unix.sh" "\$@"
SHIM
chmod +x "$bin_home/dsh" "$bin_home/dsh-launch" "$bin_home/dsh-shutdown" "$bin_home/dsh-verify"

DSH_STATE_INSTALL_HOME="$install_home"
DSH_STATE_DSH_HOME="$dsh_home"
DSH_STATE_PORTABLE="$portable"
DSH_STATE_PLATFORM="$platform"
DSH_STATE_VERSION="$version"
DSH_STATE_PATH="$state_path"
dsh_set_runtime_env
detected="$("$(dsh_node_path)" "$(dsh_bin_path)" --version)"
[[ "$detected" == "$version" ]] || { printf 'Version check failed: expected %s, got %s\n' "$version" "$detected" >&2; exit 1; }
home_marker="$(dsh_home_marker "$dsh_home")"
[[ -e "$home_marker" || -L "$home_marker" ]] || home_marker_created=1
dsh_mark_home "$dsh_home"
dsh_write_state "$state_path"

if [[ $portable -eq 0 && $no_path_shim -eq 0 ]]; then
  user_bin="$HOME/.local/bin"
  mkdir -p "$user_bin"
  if [[ -e "$user_bin/dsh" && ! -L "$user_bin/dsh" ]]; then
    printf 'Warning: existing regular file preserved: %s; use %s/bin/dsh directly.\n' "$user_bin/dsh" "$install_home" >&2
  else
    ln -sfn "$bin_home/dsh" "$user_bin/dsh"
  fi
fi
[[ $portable -eq 1 || ! -d "$backup" ]] || rm -rf -- "$backup"
committed=1

printf 'DeepSeek Harness %s installed successfully.\n' "$version"
printf 'Runtime: %s\nUser data: %s\n' "$install_home" "$dsh_home"
printf 'No API key was read or written. Configure it in Settings -> Models.\n'
if [[ $no_start -eq 0 ]]; then
  if ! "$install_home/$script_directory/manage_unix.sh" launch; then
    printf 'Warning: installation succeeded, but the Web UI did not start. Run dsh-launch to retry.\n' >&2
  fi
fi
trap - EXIT
rm -f -- "$previous_state"
