#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/wish-apk-background.sh"
trap 'wish_cleanup >/dev/null 2>&1 || true' EXIT

VERSION_CODE="$(awk '/^[[:space:]]*versionCode[[:space:]]*=/ { gsub(/[^0-9]/, "", $0); print; exit }' "$PROJECT_ROOT/android/app/build.gradle.kts")"
VERSION_NAME="$(awk -F'"' '/^[[:space:]]*versionName[[:space:]]*=/ { print $2; exit }' "$PROJECT_ROOT/android/app/build.gradle.kts")"
APK_PATH="${1:-$PROJECT_ROOT/dist/RemoteDevTerminal-${VERSION_NAME}-debug.apk}"
BUCKET="${APK_OSS_BUCKET:-ruixinjiankang-remote-dev-terminal}"
ENDPOINT="${APK_OSS_ENDPOINT:-oss-cn-wulanchabu.aliyuncs.com}"
DOWNLOAD_HOST="${APK_WISH_DOWNLOAD_HOST:-rxapp.ruixinjiankang.com.cn}"
UPDATE_LOG="${APK_RELEASE_UPDATE_LOG:-Remote Dev Terminal ${VERSION_NAME}}"

fail() { printf '[terminal-apk] ERROR: %s\n' "$*" >&2; exit 1; }
[[ -s "$APK_PATH" ]] || fail "APK not found: $APK_PATH (run scripts/build-apk.sh first)"
[[ "$BUCKET" =~ ^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$ ]] || fail "invalid APK_OSS_BUCKET"
[[ "$ENDPOINT" =~ ^oss-[a-z0-9-]+\.aliyuncs\.com$ ]] || fail "invalid APK_OSS_ENDPOINT"
[[ "$DOWNLOAD_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || fail "invalid APK_WISH_DOWNLOAD_HOST"
[[ "$VERSION_CODE" =~ ^[0-9]+$ && -n "$VERSION_NAME" ]] || fail "cannot read Android version"

printf '[terminal-apk] APK: %s\n' "$APK_PATH"
wish_prepare_worker
REMOTE_APK="$WISH_JOB_DIR/RemoteDevTerminal.apk"
wish_stage_file "$APK_PATH" "$REMOTE_APK"
wish_start_task publish \
  --apk "$REMOTE_APK" --bucket "$BUCKET" --endpoint "$ENDPOINT" \
  --download-host "$DOWNLOAD_HOST" --version-code "$VERSION_CODE" \
  --version-name "$VERSION_NAME" --update-log "$UPDATE_LOG"
wish_start_task verify --download-host "$DOWNLOAD_HOST" \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME"
printf '[terminal-apk] Fixed Wish HTTPS manifest: https://%s/downloads/remote-dev-terminal/version.json\n' "$DOWNLOAD_HOST"
printf '[terminal-apk] Fixed Wish HTTPS APK: https://%s/downloads/remote-dev-terminal/RemoteDevTerminal.apk\n' "$DOWNLOAD_HOST"
