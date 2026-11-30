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

BUCKET="${APK_OSS_BUCKET:-ruixinjiankang-remote-dev-terminal}"
ENDPOINT="${APK_OSS_ENDPOINT:-oss-cn-wulanchabu.aliyuncs.com}"
REGION="${APK_OSS_REGION:-oss-cn-wulanchabu}"
DOWNLOAD_HOST="${APK_OSS_DOWNLOAD_HOST:-oss-download.ruixinjiankang.com.cn}"
REMOTE_TARGET="${APK_OSS_REMOTE_TARGET:-app1}"
REMOTE_CONTAINER="${APK_OSS_REMOTE_CONTAINER:-dfp-wish-app1-ddd}"

[[ "$BUCKET" =~ ^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$ ]] || { printf '[terminal-apk] ERROR: invalid APK_OSS_BUCKET\n' >&2; exit 1; }
[[ "$ENDPOINT" =~ ^oss-[a-z0-9-]+\.aliyuncs\.com$ ]] || { printf '[terminal-apk] ERROR: invalid APK_OSS_ENDPOINT\n' >&2; exit 1; }
[[ "$DOWNLOAD_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { printf '[terminal-apk] ERROR: invalid APK_OSS_DOWNLOAD_HOST\n' >&2; exit 1; }

printf -v configure_command '%q ' sudo -n docker exec -i "$REMOTE_CONTAINER" \
  /opt/venvs/ddd/bin/python - \
  --bucket "$BUCKET" --endpoint "$ENDPOINT" --region "$REGION" \
  --download-host "$DOWNLOAD_HOST" --setup-download-host-only
ssh -o BatchMode=yes "$REMOTE_TARGET" "$configure_command" < "$SCRIPT_DIR/publish-apk-oss.py"
