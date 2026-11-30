#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
CONFIG="$PROJECT_ROOT/config/app-update-oss.env"
if [[ -f "$CONFIG" ]]; then
  # shellcheck disable=SC1090
  source "$CONFIG"
fi

VERSION_CODE="$(awk '/^[[:space:]]*versionCode[[:space:]]*=/ { gsub(/[^0-9]/, "", $0); print; exit }' "$PROJECT_ROOT/android/app/build.gradle.kts")"
VERSION_NAME="$(awk -F'"' '/^[[:space:]]*versionName[[:space:]]*=/ { print $2; exit }' "$PROJECT_ROOT/android/app/build.gradle.kts")"
APK_PATH="${1:-$PROJECT_ROOT/dist/RemoteDevTerminal-${VERSION_NAME}-debug.apk}"
BUCKET="${APK_OSS_BUCKET:-ruixinjiankang-remote-dev-terminal}"
ENDPOINT="${APK_OSS_ENDPOINT:-oss-cn-wulanchabu.aliyuncs.com}"
REGION="${APK_OSS_REGION:-oss-cn-wulanchabu}"
CDN_BASE="${APK_CDN_BASE_URL:-https://download.ruixinjiankang.com.cn}"
UPDATE_CDN_BASE="${APK_UPDATE_CDN_BASE_URL:-$CDN_BASE}"
REMOTE_TARGET="${APK_OSS_REMOTE_TARGET:-app1}"
REMOTE_CONTAINER="${APK_OSS_REMOTE_CONTAINER:-dfp-wish-app1-ddd}"
REMOTE_TMP="/tmp/remote-dev-terminal-upload-$$.apk"
UPDATE_LOG="${APK_RELEASE_UPDATE_LOG:-Remote Dev Terminal ${VERSION_NAME}}"

fail() { printf '[terminal-apk] ERROR: %s\n' "$*" >&2; exit 1; }
[[ -s "$APK_PATH" ]] || fail "APK not found: $APK_PATH (run scripts/build-apk.sh first)"
[[ "$BUCKET" =~ ^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$ ]] || fail "invalid APK_OSS_BUCKET"
[[ "$ENDPOINT" =~ ^oss-[a-z0-9-]+\.aliyuncs\.com$ ]] || fail "invalid APK_OSS_ENDPOINT"
[[ "$CDN_BASE" =~ ^https://[A-Za-z0-9.-]+$ ]] || fail "APK_CDN_BASE_URL must be an HTTPS origin"
[[ "$UPDATE_CDN_BASE" == "$CDN_BASE" ]] || fail "APK_UPDATE_CDN_BASE_URL must match APK_CDN_BASE_URL"
[[ "$VERSION_CODE" =~ ^[0-9]+$ && -n "$VERSION_NAME" ]] || fail "cannot read Android version"

printf '[terminal-apk] Sending built APK to Wish deployment container for fixed-key OSS upload\n'
printf '[terminal-apk] APK: %s\n' "$APK_PATH"
printf -v copy_command '%q ' sudo -n docker exec -i "$REMOTE_CONTAINER" sh -c "cat > '$REMOTE_TMP'"
ssh -o BatchMode=yes "$REMOTE_TARGET" "$copy_command" < "$APK_PATH"

printf -v publish_command '%q ' sudo -n docker exec -i "$REMOTE_CONTAINER" \
  /opt/venvs/ddd/bin/python - "$REMOTE_TMP" \
  --bucket "$BUCKET" --endpoint "$ENDPOINT" --region "$REGION" --cdn-base "$CDN_BASE" \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME" --update-log "$UPDATE_LOG" \
  --create-bucket --delete-apk
ssh -o BatchMode=yes "$REMOTE_TARGET" "$publish_command" < "$SCRIPT_DIR/publish-apk-oss.py"
