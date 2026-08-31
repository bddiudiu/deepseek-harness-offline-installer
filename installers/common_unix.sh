#!/usr/bin/env bash
set -euo pipefail

dsh_bundle_root() {
  cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd
}

dsh_state_dir() {
  printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/deepseek-harness"
}

dsh_global_state() {
  printf '%s/installer-state.env\n' "$(dsh_state_dir)"
}

dsh_portable_state() {
  printf '%s/.dsh-installer-state.env\n' "${1:-$(dsh_bundle_root)}"
}

dsh_assert_safe_path() {
  local requested="$1" parent leaf target
  [[ "$requested" == /* ]] || { printf 'Path must be absolute: %s\n' "$requested" >&2; return 1; }
  [[ ! -L "$requested" ]] || { printf 'Refusing a symbolic-link product path: %s\n' "$requested" >&2; return 1; }
  leaf="$(basename "$requested")"
  [[ "$leaf" != . && "$leaf" != .. ]] || { printf 'Refusing traversal path: %s\n' "$requested" >&2; return 1; }
  parent="$(dirname "$requested")"
  mkdir -p "$parent"
  parent="$(cd "$parent" && pwd -P)"
  target="$parent/$leaf"
  [[ ! -L "$target" ]] || { printf 'Refusing a symbolic-link product path: %s\n' "$target" >&2; return 1; }
  if [[ -e "$target" ]]; then
    [[ -d "$target" ]] || { printf 'Path exists but is not a directory: %s\n' "$target" >&2; return 1; }
    target="$(cd "$target" && pwd -P)"
  fi
  case "$target" in
    /|"$HOME"|"${XDG_DATA_HOME:-$HOME/.local/share}"|"${XDG_STATE_HOME:-$HOME/.local/state}")
      printf 'Refusing broad install path: %s\n' "$target" >&2
      return 1
      ;;
  esac
  if [[ "$HOME" == "$target"/* ]]; then
    printf 'Refusing a parent of the user home as a product path: %s\n' "$target" >&2
    return 1
  fi
  if [[ ${#target} -lt 8 ]]; then
    printf 'Install path is unexpectedly broad: %s\n' "$target" >&2
    return 1
  fi
  printf '%s\n' "$target"
}

dsh_b64_encode() {
  printf '%s' "$1" | base64 | tr -d '\r\n'
}

dsh_b64_decode() {
  if printf '' | base64 --decode >/dev/null 2>&1; then
    printf '%s' "$1" | base64 --decode
  else
    printf '%s' "$1" | base64 -D
  fi
}

dsh_decode_state_value() {
  local key="$1" encoded="$2" decoded
  [[ "$encoded" =~ ^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$ ]] || {
    printf 'Invalid base64 in installer state key: %s\n' "$key" >&2
    return 1
  }
  decoded="$(dsh_b64_decode "$encoded")" || {
    printf 'Unable to decode installer state key: %s\n' "$key" >&2
    return 1
  }
  [[ -n "$decoded" && "$decoded" != *$'\n'* && "$decoded" != *$'\r'* ]] || {
    printf 'Invalid decoded installer state value: %s\n' "$key" >&2
    return 1
  }
  printf '%s' "$decoded"
}

dsh_write_state() {
  local path="$1" temporary
  mkdir -p "$(dirname "$path")"
  temporary="$path.tmp.$$"
  umask 077
  {
    printf 'schema=1\n'
    printf 'install_home=%s\n' "$(dsh_b64_encode "$DSH_STATE_INSTALL_HOME")"
    printf 'dsh_home=%s\n' "$(dsh_b64_encode "$DSH_STATE_DSH_HOME")"
    printf 'portable=%s\n' "$(dsh_b64_encode "$DSH_STATE_PORTABLE")"
    printf 'platform=%s\n' "$(dsh_b64_encode "$DSH_STATE_PLATFORM")"
    printf 'version=%s\n' "$(dsh_b64_encode "$DSH_STATE_VERSION")"
  } > "$temporary"
  chmod 600 "$temporary"
  mv -f "$temporary" "$path"
}

dsh_read_state() {
  local bundle_root="${1:-$(dsh_bundle_root)}" local_state global_state state mode
  local line key value seen=''
  local_state="$(dsh_portable_state "$bundle_root")"
  global_state="$(dsh_global_state)"
  local require_portable=0
  case "${DSH_PORTABLE_MODE:-}" in 1|true|TRUE|yes|YES|on|ON) require_portable=1 ;; esac
  if [[ -f "$local_state" ]]; then
    state="$local_state"
  elif [[ $require_portable -eq 0 && -f "$global_state" ]]; then
    state="$global_state"
  else
    printf 'DeepSeek Harness is not installed. Run install.sh first.\n' >&2
    return 1
  fi
  [[ -O "$state" ]] || { printf 'Installer state is not owned by the current user: %s\n' "$state" >&2; return 1; }
  if mode="$(stat -f '%Lp' "$state" 2>/dev/null)"; then :; else mode="$(stat -c '%a' "$state")"; fi
  [[ "$mode" == 600 ]] || { printf 'Installer state permissions must be 600: %s has %s\n' "$state" "$mode" >&2; return 1; }
  unset DSH_STATE_SCHEMA DSH_STATE_INSTALL_HOME DSH_STATE_DSH_HOME DSH_STATE_PORTABLE DSH_STATE_PLATFORM DSH_STATE_VERSION
  while IFS= read -r line; do
    [[ "$line" == *=* ]] || { printf 'Invalid installer state line.\n' >&2; return 1; }
    key="${line%%=*}"
    value="${line#*=}"
    [[ -n "$key" && "$seen" != *"|$key|"* ]] || { printf 'Invalid or duplicate installer state key: %s\n' "$key" >&2; return 1; }
    seen="$seen|$key|"
    case "$key" in
      schema) DSH_STATE_SCHEMA="$value" ;;
      install_home) DSH_STATE_INSTALL_HOME="$(dsh_decode_state_value "$key" "$value")" ;;
      dsh_home) DSH_STATE_DSH_HOME="$(dsh_decode_state_value "$key" "$value")" ;;
      portable) DSH_STATE_PORTABLE="$(dsh_decode_state_value "$key" "$value")" ;;
      platform) DSH_STATE_PLATFORM="$(dsh_decode_state_value "$key" "$value")" ;;
      version) DSH_STATE_VERSION="$(dsh_decode_state_value "$key" "$value")" ;;
      *) printf 'Unknown installer state key: %s\n' "$key" >&2; return 1 ;;
    esac
  done < "$state"
  [[ "${DSH_STATE_SCHEMA:-}" == 1 ]] || { printf 'Unsupported installer state schema.\n' >&2; return 1; }
  : "${DSH_STATE_INSTALL_HOME:?invalid installer state}"
  : "${DSH_STATE_DSH_HOME:?invalid installer state}"
  [[ "$DSH_STATE_INSTALL_HOME" == /* && "$DSH_STATE_DSH_HOME" == /* ]] || {
    printf 'Installer state paths must be absolute.\n' >&2
    return 1
  }
  [[ "${DSH_STATE_PORTABLE:-}" == 0 || "${DSH_STATE_PORTABLE:-}" == 1 ]] || { printf 'Invalid portable state.\n' >&2; return 1; }
  [[ "${DSH_STATE_PLATFORM:-}" =~ ^(win-x64|linux-x64|mac-x64|mac-arm64)$ ]] || { printf 'Invalid platform state.\n' >&2; return 1; }
  [[ "${DSH_STATE_VERSION:-}" =~ ^[A-Za-z0-9._+-]+$ ]] || { printf 'Invalid version state.\n' >&2; return 1; }
  DSH_STATE_PATH="$state"
}

dsh_home_marker() {
  printf '%s/.deepseek-harness-home\n' "$1"
}

dsh_mark_home() {
  local home="$1" marker
  marker="$(dsh_home_marker "$home")"
  if [[ -e "$marker" || -L "$marker" ]]; then
    [[ -f "$marker" && ! -L "$marker" ]] || { printf 'Refusing an invalid DSH_HOME marker: %s\n' "$marker" >&2; return 1; }
    [[ "$(sed -n '1p' "$marker")" == 'deepseek-harness-offline-installer:1' ]] || {
      printf 'Refusing to overwrite an unknown DSH_HOME marker: %s\n' "$marker" >&2
      return 1
    }
    return 0
  fi
  printf 'deepseek-harness-offline-installer:1\n' > "$marker"
  chmod 600 "$marker"
}

dsh_assert_removable_home() {
  local home marker
  home="$(dsh_assert_safe_path "$1")"
  marker="$(dsh_home_marker "$home")"
  [[ -f "$marker" ]] || { printf 'Refusing to remove unmarked DSH_HOME: %s\n' "$home" >&2; return 1; }
  [[ "$(sed -n '1p' "$marker")" == 'deepseek-harness-offline-installer:1' ]] || {
    printf 'Refusing to remove DSH_HOME with an invalid marker: %s\n' "$home" >&2
    return 1
  }
  printf '%s\n' "$home"
}

dsh_node_path() {
  printf '%s/runtime/node/bin/node\n' "$DSH_STATE_INSTALL_HOME"
}

dsh_bin_path() {
  printf '%s/runtime/app/node_modules/@deepseek-ai/dsh/lib/bin.js\n' "$DSH_STATE_INSTALL_HOME"
}

dsh_set_runtime_env() {
  export DSH_HOME="$DSH_STATE_DSH_HOME"
  export DSH_INSTALL_HOME="$DSH_STATE_INSTALL_HOME"
  export PATH="$DSH_STATE_INSTALL_HOME/runtime/app/node_modules/.bin:$DSH_STATE_INSTALL_HOME/runtime/node/bin:$PATH"
}

dsh_assert_runtime() {
  [[ -x "$(dsh_node_path)" ]] || { printf 'Node runtime is missing: %s\n' "$(dsh_node_path)" >&2; return 1; }
  [[ -f "$(dsh_bin_path)" ]] || { printf 'dsh entrypoint is missing: %s\n' "$(dsh_bin_path)" >&2; return 1; }
  [[ -f "$DSH_STATE_INSTALL_HOME/manifest.json" ]] || { printf 'Bundle manifest is missing.\n' >&2; return 1; }
}

dsh_pid_file() {
  printf '%s/run/dsh-web.pid\n' "$DSH_STATE_DSH_HOME"
}

dsh_stop_server() {
  local pid_file pid command expected
  pid_file="$(dsh_pid_file)"
  [[ -f "$pid_file" ]] || return 1
  pid="$(sed -n '1p' "$pid_file")"
  if [[ ! "$pid" =~ ^[0-9]+$ ]] || ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$pid_file"
    return 1
  fi
  command="$(ps -p "$pid" -o command= 2>/dev/null || true)"
  expected="$(dsh_bin_path)"
  if [[ "$command" != *"$expected"* ]]; then
    printf 'PID file does not identify this installation; refusing to stop PID %s.\n' "$pid" >&2
    return 2
  fi
  kill "$pid"
  for _ in {1..50}; do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    command="$(ps -p "$pid" -o command= 2>/dev/null || true)"
    if [[ "$command" == *"$expected"* ]]; then
      kill -9 "$pid" 2>/dev/null || true
    else
      printf 'PID identity changed while stopping; refusing SIGKILL for PID %s.\n' "$pid" >&2
      return 2
    fi
  fi
  rm -f "$pid_file"
  return 0
}
