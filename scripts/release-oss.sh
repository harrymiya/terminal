#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
bash "$SCRIPT_DIR/build-apk.sh" "$@"
bash "$SCRIPT_DIR/publish-apk-oss.sh" "$(bash "$SCRIPT_DIR/build-apk.sh" --path)"
