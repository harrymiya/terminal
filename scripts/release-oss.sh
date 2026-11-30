#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

bash "$SCRIPT_DIR/build-apk.sh"
APK_VERSION="$(awk -F'"' '/^[[:space:]]*versionName[[:space:]]*=/ { print $2; exit }' "$PROJECT_ROOT/android/app/build.gradle.kts")"
APK_PATH="$PROJECT_ROOT/dist/RemoteDevTerminal-${APK_VERSION}-debug.apk"
bash "$SCRIPT_DIR/publish-apk-oss.sh" "$APK_PATH"
