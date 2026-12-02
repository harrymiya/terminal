# Remote Dev Terminal

Kotlin Android app for opening SSH development sessions and running remote CLI agents.

## Build

```bash
bash scripts/build-apk.sh
```

The app package is `dev.remote.terminal`. The build script writes the debug APK
and a matching `.apk.json` record to `dist/`. The record contains the version,
UTC build time, file size and SHA-256. Use `bash scripts/build-apk.sh --bump` to
advance the Android patch version and version code, synchronize desktop version
files and build the new release. Publishing scripts read the APK's build record
and verify its bytes before upload.

## Build and upload to APP test

Set `APK_RELEASE_TOKEN` or store the token in the ignored file
`config/app-release-upload.token`, then run:

```bash
APK_RELEASE_UPDATE_LOG="Remote Dev Terminal update" bash scripts/release-test.sh
```

The upload creates a non-forced draft on the APP test management endpoint. Publishing remains a separate step in Wish Admin. See
[`remote-dev-terminal-apk`](.agents/skills/remote-dev-terminal-apk/SKILL.md)
for the full packaging workflow.

## OSS release and Android self-update

Copy `config/app-update-oss.env.example` to the ignored `config/app-update-oss.env` and set the fixed bucket and Wish download host. The Wish deployment container provides the shared storage client and `WISH_HEALTH_OSS_ACCESS_KEY_ID` / `WISH_HEALTH_OSS_ACCESS_KEY_SECRET`; credentials never belong in this repository. Build with `bash scripts/build-apk.sh`, then publish with `APK_RELEASE_UPDATE_LOG="release notes" bash scripts/release-oss.sh`.

Release and management uploads are staged to the Wish deployment container and run as detached background tasks in `dfp-wish-app1-ddd`. These scripts do not implement OSS requests. The Wish worker publishes the fixed objects `remote-dev-terminal/android/stable/RemoteDevTerminal.apk` and `remote-dev-terminal/android/stable/version.json`, then downloads the APK through Wish HTTPS and checks the full SHA-256 and byte range. The Android app checks and downloads through `https://rxapp.ruixinjiankang.com.cn/downloads/remote-dev-terminal/` only; no CDN or direct phone-to-OSS access is used. The in-app updater verifies the SHA-256 and opens Android's package installer, which still requires the device owner's install confirmation.

To verify an already published version through the same Wish backend path, run `bash scripts/verify-apk-update.sh`. Bucket provisioning and legacy custom OSS-domain setup are handled by Wish operations; the old terminal-side OSS provisioning tools have been removed.

## Included

- Local SSH host, project directory, and agent configuration with editable names and emoji icons.
- Password encryption backed by Android Keystore and first-connection SSH host-key confirmation.
- Interactive SSH PTY with reconnect attempts and a separate tmux session for every task.
- Multiple task tabs with horizontal swipe, output activity, unread indicators, and approval-prompt notices.
- Termux-style fixed two-row key strip, transparent terminal input, double-width CJK rendering, and a keyboard toggle.

# 桌面版

桌面版本分别位于 [Omarchy](omarchy/README.md)、[Ubuntu](ubuntu/README.md) 和 [Windows](windows/README.md) 目录。Windows 版本通过 WSLg 运行，需要 WSL 2 和 Ubuntu。

各端使用相同的版本号，以 `android/app/build.gradle.kts` 的 `versionName` 为准。修改版本后运行 `python3 scripts/sync-desktop-versions.py`，提交各桌面目录生成的 `version.py`；使用 `python3 scripts/sync-desktop-versions.py --check` 检查是否一致。Android 的 `versionCode` 仍需在发布时单独递增。

跨设备共享会话的服务、frp 示例及客户端配置见 [同步服务说明](backend/README.md)。

## Web 客户端

启动同步服务后，打开 `/reader/` 使用 [Kindle 阅读页](kindle-reader/README.md)。启动时加上 `--enable-web-terminal` 即可打开 `/web/` 使用 [Remote Dev Terminal Web](web-terminal/README.md)。
