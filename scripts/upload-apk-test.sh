#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/wish-apk-background.sh"
VERSION_CODE="$(awk '/^[[:space:]]*versionCode[[:space:]]*=/ { gsub(/[^0-9]/, "", $0); print; exit }' "$PROJECT_ROOT/android/app/build.gradle.kts")"
VERSION_NAME="$(awk -F'"' '/^[[:space:]]*versionName[[:space:]]*=/ { print $2; exit }' "$PROJECT_ROOT/android/app/build.gradle.kts")"
[[ -n "$VERSION_CODE" && -n "$VERSION_NAME" ]] || { printf '[terminal-apk] ERROR: cannot read app version\n' >&2; exit 1; }

APK="${1:-$PROJECT_ROOT/dist/RemoteDevTerminal-${VERSION_NAME}-debug.apk}"
TOKEN_FILE="${APK_RELEASE_TOKEN_FILE:-$PROJECT_ROOT/config/app-release-upload.token}"
TOKEN="${APK_RELEASE_TOKEN:-}"
UPDATE_LOG="${APK_RELEASE_UPDATE_LOG:-Remote Dev Terminal ${VERSION_NAME}}"

fail() { printf '[terminal-apk] ERROR: %s\n' "$*" >&2; exit 1; }
[[ -s "$APK" ]] || fail "APK not found: $APK (run scripts/build-apk.sh first)"
if [[ -z "$TOKEN" && -s "$TOKEN_FILE" ]]; then
  TOKEN="$(tr -d ' \t\r\n' < "$TOKEN_FILE")"
fi
[[ -n "$TOKEN" ]] || fail "set APK_RELEASE_TOKEN or create $TOKEN_FILE"

TOKEN_TMP="$(mktemp)"
chmod 600 "$TOKEN_TMP"
printf '%s' "$TOKEN" > "$TOKEN_TMP"
unset TOKEN
cleanup() {
  rm -f "$TOKEN_TMP"
  wish_cleanup >/dev/null 2>&1 || true
}
trap cleanup EXIT

printf '[terminal-apk] Wish backend will upload %s to APP test management\n' "$APK"
printf '[terminal-apk] Version %s (code %s); status will be draft\n' "$VERSION_NAME" "$VERSION_CODE"
wish_prepare_worker
REMOTE_APK="$WISH_JOB_DIR/RemoteDevTerminal.apk"
REMOTE_TOKEN="$WISH_JOB_DIR/upload.token"
wish_stage_file "$APK" "$REMOTE_APK"
wish_stage_file "$TOKEN_TMP" "$REMOTE_TOKEN"
wish_start_task management-upload --apk "$REMOTE_APK" --token-file "$REMOTE_TOKEN" \
  --version-code "$VERSION_CODE" --update-log "$UPDATE_LOG"
