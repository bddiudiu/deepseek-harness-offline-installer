#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common_unix.sh
source "$SCRIPT_DIR/common_unix.sh"

action="${1:-}"
shift || true
case "$action" in
  launch|shutdown) ;;
  *) printf 'Usage: %s <launch|shutdown> [--port N] [--no-open] [--workspace DIR]\n' "$0" >&2; exit 2 ;;
esac
dsh_read_state
dsh_assert_runtime
dsh_set_runtime_env

if [[ "$action" == shutdown ]]; then
  if dsh_stop_server; then printf 'DeepSeek Harness Web UI stopped.\n'; else printf 'DeepSeek Harness Web UI is not running.\n'; fi
  exit 0
fi

port=3080
no_open=0
workspace="$PWD"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --port) port="${2:?--port needs a value}"; shift 2 ;;
    --no-open) no_open=1; shift ;;
    --workspace) workspace="${2:?--workspace needs a directory}"; shift 2 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
done
[[ "$port" =~ ^[0-9]+$ ]] && (( port >= 1 && port <= 65535 )) || { printf 'Invalid port: %s\n' "$port" >&2; exit 2; }
[[ -d "$workspace" ]] || { printf 'Workspace does not exist: %s\n' "$workspace" >&2; exit 1; }

pid_file="$(dsh_pid_file)"
mkdir -p "$(dirname "$pid_file")" "$DSH_STATE_DSH_HOME/logs"
lock_dir="$pid_file.lock"
if ! mkdir "$lock_dir" 2>/dev/null; then
  printf 'Another DeepSeek Harness launch is already in progress: %s\n' "$lock_dir" >&2
  exit 1
fi
trap 'rmdir "$lock_dir" 2>/dev/null || true' EXIT
if [[ -f "$pid_file" ]]; then
  pid="$(sed -n '1p' "$pid_file")"
  if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
    command="$(ps -p "$pid" -o command= 2>/dev/null || true)"
    expected="$(dsh_bin_path)"
    if [[ "$command" == *"$expected"* ]]; then
      recorded_port="$(sed -n '2p' "$pid_file")"
      [[ "$recorded_port" =~ ^[0-9]+$ ]] || recorded_port="$port"
      if "$(dsh_node_path)" -e "fetch('http://127.0.0.1:$recorded_port').then(r=>process.exit(r.status<500?0:1)).catch(()=>process.exit(1))"; then
        [[ $no_open -eq 1 ]] || open "http://127.0.0.1:$recorded_port" 2>/dev/null || xdg-open "http://127.0.0.1:$recorded_port" 2>/dev/null || true
        printf 'DeepSeek Harness is already running at http://127.0.0.1:%s\n' "$recorded_port"
        exit 0
      fi
      printf 'The recorded DeepSeek Harness process exists but is not ready on port %s.\n' "$recorded_port" >&2
      exit 1
    fi
  fi
  rm -f "$pid_file"
fi

args=("$(dsh_bin_path)" web --port "$port")
[[ $no_open -eq 0 ]] || args+=(--no-open)
(
  cd "$workspace"
  nohup "$(dsh_node_path)" "${args[@]}" \
    >> "$DSH_STATE_DSH_HOME/logs/dsh-web.out.log" \
    2>> "$DSH_STATE_DSH_HOME/logs/dsh-web.err.log" < /dev/null &
  umask 077
  printf '%s\n%s\n' "$!" "$port" > "$pid_file.tmp.$$"
  mv -f "$pid_file.tmp.$$" "$pid_file"
)
pid="$(sed -n '1p' "$pid_file")"
for _ in {1..60}; do
  kill -0 "$pid" 2>/dev/null || { printf 'DeepSeek Harness exited during startup. See %s/logs/dsh-web.err.log\n' "$DSH_STATE_DSH_HOME" >&2; exit 1; }
  if "$(dsh_node_path)" -e "fetch('http://127.0.0.1:$port').then(r=>process.exit(r.status<500?0:1)).catch(()=>process.exit(1))"; then
    printf 'DeepSeek Harness Web UI: http://127.0.0.1:%s\n' "$port"
    exit 0
  fi
  sleep 0.5
done
printf 'Server is still starting; see %s/logs/.\n' "$DSH_STATE_DSH_HOME" >&2
exit 1
