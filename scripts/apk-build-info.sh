#!/usr/bin/env bash
# Load the version and build time from the APK's verified build record.
apk_load_build() {
  APK_PATH="${1:-$(python3 "$SCRIPT_DIR/apk-build-info.py" path)}"
  local record
  record="$(python3 "$SCRIPT_DIR/apk-build-info.py" verify "$APK_PATH")"
  IFS=$'\t' read -r VERSION_CODE VERSION_NAME BUILD_TIME APK_SHA256 <<< "$record"
}
