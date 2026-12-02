#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/wish-apk-background.sh"
trap 'wish_cleanup >/dev/null 2>&1 || true' EXIT

VERSION="$(python3 "$SCRIPT_DIR/apk-build-info.py" version)"
IFS=$'\t' read -r VERSION_CODE VERSION_NAME <<< "$VERSION"
DOWNLOAD_HOST="${APK_WISH_DOWNLOAD_HOST:-rxapp.ruixinjiankang.com.cn}"
[[ "$DOWNLOAD_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { printf '[terminal-apk] ERROR: invalid APK_WISH_DOWNLOAD_HOST\n' >&2; exit 1; }

wish_prepare_worker
wish_start_task verify --download-host "$DOWNLOAD_HOST" \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME"
