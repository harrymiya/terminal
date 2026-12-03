#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/apk-build-info.sh"
apk_load_build "${1:-}"
TOKEN_FILE="${APK_RELEASE_TOKEN_FILE:-$PROJECT_ROOT/config/app-release-upload.token}"
TOKEN="${APK_RELEASE_TOKEN:-}"
UPDATE_LOG="${APK_RELEASE_UPDATE_LOG:-Remote Dev Terminal ${VERSION_NAME}}"

fail() { printf '[terminal-apk] ERROR: %s\n' "$*" >&2; exit 1; }
[[ -s "$APK_PATH" ]] || fail "APK not found: $APK (run scripts/build-apk.sh first)"
if [[ -z "$TOKEN" && -s "$TOKEN_FILE" ]]; then
  TOKEN="$(tr -d ' \t\r\n' < "$TOKEN_FILE")"
fi
[[ -n "$TOKEN" ]] || fail "set APK_RELEASE_TOKEN or create $TOKEN_FILE"

JOB_DIR="$(mktemp -d)"
trap 'rm -f -- "$JOB_DIR/upload.token" "$JOB_DIR/status.json" "$JOB_DIR/status.tmp"; rmdir -- "$JOB_DIR"' EXIT
printf '%s' "$TOKEN" > "$JOB_DIR/upload.token"
unset TOKEN

printf '[terminal-apk] Checking APP Test upload for %s (code %s)\n' "$VERSION_NAME" "$VERSION_CODE"
python3 "$SCRIPT_DIR/wish-apk-background-task.py" --job-dir "$JOB_DIR" management-upload \
  --apk "$APK_PATH" --token-file "$JOB_DIR/upload.token" \
  --version-code "$VERSION_CODE" --sha256 "$APK_SHA256" --update-log "$UPDATE_LOG"
cat "$JOB_DIR/status.json"
printf '\n'
