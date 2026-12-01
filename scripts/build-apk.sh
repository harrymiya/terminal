#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

UPDATE_CONFIG="$PROJECT_ROOT/config/app-update-oss.env"
if [[ -f "$UPDATE_CONFIG" ]]; then
  # shellcheck disable=SC1090
  source "$UPDATE_CONFIG"
fi
UPDATE_DOWNLOAD_HOST="${APK_WISH_DOWNLOAD_HOST:-rxapp.ruixinjiankang.com.cn}"
[[ "$UPDATE_DOWNLOAD_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { printf '[terminal-apk] ERROR: invalid APK_WISH_DOWNLOAD_HOST\n' >&2; exit 1; }

case "${1:-}" in
  --bump)
    python3 "$SCRIPT_DIR/apk-build-info.py" bump >/dev/null
    python3 "$SCRIPT_DIR/sync-desktop-versions.py"
    ;;
  --path) exec python3 "$SCRIPT_DIR/apk-build-info.py" path ;;
  "") ;;
  *) printf 'Usage: %s [--bump|--path]\n' "$0" >&2; exit 2 ;;
esac
VERSION="$(python3 "$SCRIPT_DIR/apk-build-info.py" version)"
IFS=$'\t' read -r VERSION_CODE VERSION_NAME <<< "$VERSION"
BUILD_TIME="$(python3 "$SCRIPT_DIR/apk-build-info.py" time)"

cd "$PROJECT_ROOT/android"
if [[ "${APK_BUILD_OFFLINE:-true}" == "true" ]]; then
  ./gradlew --offline "-PappUpdateDownloadHost=$UPDATE_DOWNLOAD_HOST" "-PapkBuildTime=$BUILD_TIME" :app:assembleDebug
else
  ./gradlew "-PappUpdateDownloadHost=$UPDATE_DOWNLOAD_HOST" "-PapkBuildTime=$BUILD_TIME" :app:assembleDebug
fi

SOURCE_APK="$PROJECT_ROOT/android/app/build/outputs/apk/debug/app-debug.apk"
OUTPUT_APK="$PROJECT_ROOT/dist/RemoteDevTerminal-${VERSION_NAME}-debug.apk"
[[ -s "$SOURCE_APK" ]] || { printf '[terminal-apk] ERROR: build output is missing: %s\n' "$SOURCE_APK" >&2; exit 1; }
mkdir -p "$PROJECT_ROOT/dist"
cp "$SOURCE_APK" "$OUTPUT_APK"
python3 "$SCRIPT_DIR/apk-build-info.py" record "$OUTPUT_APK" "$BUILD_TIME"

printf '[terminal-apk] Built version %s (code %s)\n' "$VERSION_NAME" "$VERSION_CODE"
printf '[terminal-apk] APK: %s\n' "$OUTPUT_APK"
sha256sum "$OUTPUT_APK"
