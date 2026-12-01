#!/usr/bin/env bash
# Shared launcher for APK tasks executed asynchronously inside dfp_wish.
set -euo pipefail
IFS=$'\n\t'
umask 077

WISH_JOB_SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WISH_JOB_PROJECT_ROOT="$(cd -- "$WISH_JOB_SCRIPT_DIR/.." && pwd)"
WISH_JOB_CONFIG="$WISH_JOB_PROJECT_ROOT/config/app-update-oss.env"
if [[ -f "$WISH_JOB_CONFIG" ]]; then
  # shellcheck disable=SC1090
  source "$WISH_JOB_CONFIG"
fi
WISH_JOB_TARGET="${APK_OSS_REMOTE_TARGET:-app1}"
WISH_JOB_CONTAINER="${APK_OSS_REMOTE_CONTAINER:-dfp-wish-app1-ddd}"
WISH_JOB_PYTHON="${APK_OSS_REMOTE_PYTHON:-/opt/venvs/ddd/bin/python}"
WISH_JOB_ID="rdt-apk-$(date +%s)-$$"
WISH_JOB_DIR="/tmp/$WISH_JOB_ID"

wish_remote() {
  ssh -o BatchMode=yes "$WISH_JOB_TARGET" "$*"
}
wish_stage_file() {
  local source_path="$1" destination_path="$2" copy_command transfer_log transfer_pid
  [[ -s "$source_path" ]] || { printf '[terminal-apk] ERROR: missing source file: %s\n' "$source_path" >&2; return 1; }
  printf -v copy_command '%q ' sudo -n docker exec -i "$WISH_JOB_CONTAINER" sh -c "cat > '$destination_path'"
  transfer_log="$(mktemp)"
  (wish_remote "$copy_command" < "$source_path") >"$transfer_log" 2>&1 &
  transfer_pid=$!
  printf '[terminal-apk] Wish backend is receiving %s in a background transfer\n' "$(basename -- "$source_path")"
  while kill -0 "$transfer_pid" 2>/dev/null; do sleep 2; done
  if ! wait "$transfer_pid"; then
    cat "$transfer_log" >&2
    rm -f "$transfer_log"
    return 1
  fi
  rm -f "$transfer_log"
}

wish_start_task() {
  local operation="$1"; shift
  local remote_command status="" started_at
  local -a remote_args=()
  remote_args=(sudo -n docker exec -d "$WISH_JOB_CONTAINER" sh "$WISH_JOB_DIR/launch.sh"
    "$WISH_JOB_DIR" "$WISH_JOB_PYTHON" "$WISH_JOB_DIR/wish-apk-background-task.py"
    --job-dir "$WISH_JOB_DIR" "$operation" "$@")
  printf -v remote_command '%q ' "${remote_args[@]}"
  wish_remote "$remote_command" >/dev/null
  printf '[terminal-apk] Started Wish background task %s (%s)\n' "$WISH_JOB_ID" "$operation"
  started_at="$(date +%s)"
  while :; do
    status="$(wish_remote "sudo -n docker exec $WISH_JOB_CONTAINER cat $WISH_JOB_DIR/status.json 2>/dev/null || true" 2>/dev/null || true)"
    if [[ "$status" == *'"status": "succeeded"'* || "$status" == *'"status":"succeeded"'* ]]; then
      printf '[terminal-apk] Wish background task %s succeeded\n%s\n' "$WISH_JOB_ID" "$status"
      break
    fi
    if [[ "$status" == *'"status": "failed"'* || "$status" == *'"status":"failed"'* ]]; then
      printf '[terminal-apk] Wish background task %s failed\n%s\n' "$WISH_JOB_ID" "$status" >&2
      wish_remote "sudo -n docker exec $WISH_JOB_CONTAINER cat $WISH_JOB_DIR/worker.log 2>/dev/null || true" >&2 || true
      return 1
    fi
    if (( $(date +%s) - started_at > 1800 )); then
      printf '[terminal-apk] ERROR: Wish background task timed out; job=%s\n' "$WISH_JOB_ID" >&2
      return 1
    fi
    sleep 5
  done
}

wish_cleanup() {
  wish_remote "sudo -n docker exec $WISH_JOB_CONTAINER rm -rf $WISH_JOB_DIR" >/dev/null
}

wish_prepare_worker() {
  local destination="$WISH_JOB_DIR/wish-apk-background-task.py"
  wish_remote "sudo -n docker exec $WISH_JOB_CONTAINER mkdir -p $WISH_JOB_DIR && sudo -n docker exec $WISH_JOB_CONTAINER chmod 700 $WISH_JOB_DIR"
  wish_stage_file "$WISH_JOB_SCRIPT_DIR/wish-apk-background-task.py" "$destination"
  wish_stage_file "$WISH_JOB_SCRIPT_DIR/wish-apk-launch.sh" "$WISH_JOB_DIR/launch.sh"
}
