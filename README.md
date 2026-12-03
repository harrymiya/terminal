# Remote Dev Terminal

**切换设备，开发继续。** 把 Codex、OpenCode、Antigravity 或自定义 CLI 放进不同的远端工作区。任务在 Linux 开发机上运行，在 PC、Android 或 Web 上打开共享会话就能接着处理。

**远端开发机目前支持 Linux。** 开发机需要运行 SSH 服务，使用断线恢复和共享终端会话时需要安装 tmux。Windows 是 PC 客户端平台之一。

![Remote Dev Terminal 总览：Agent 与工作区自由组合，通过远端 tmux 持续运行，支持自动确认、多端同步和 Android Jarvis 语音助手](docs/screenshots/overview.svg)

## 核心能力

| 能力 | 实际用法 |
| --- | --- |
| **Agent × 工作区** | 给 API 项目配 Codex、给 Android 项目配 OpenCode，再开一个 Shell 排查部署。主机可各自维护工作区和命令预设。 |
| **持续工作** | SSH 断开或客户端离开时，远端 tmux 中仍存活的任务可以继续运行。回来后重连，或从共享会话和操作历史找回现场。 |
| **自动确认** | 可开启带延时的规则匹配，自动回应支持的肯定选项或回车提示。适合可信工作区的重复确认，高影响操作仍应保留人工判断。 |
| **多端同步** | 用同一个同步账号在 PC、Android 和 Web 查看主机、Agent、工作区和共享会话。Kindle 提供轻量会话阅读入口。 |
| **Jarvis 语音助手** | 在 Android 上通过语音发起或查询任务、听进度播报。监工模式可用响铃或震动提示，会议记录可做实时转写与要点纪要。 |

桌面与 Web 可用标签、平铺和浮动终端同时看多个任务。工作区支持浏览远端目录，终端可将图片和文件发给 Agent，操作历史可找回之前打开的会话。Android 提供双行快捷键、触屏输入、多任务切换和中文双宽字符渲染，并使用 Android Keystore 保护已保存的 SSH 密码。

## 界面预览

**PC · Omarchy 工作台**

在同一台演示主机上并排查看 Codex 的 API 测试和 OpenCode 的 Android 排障。

![Omarchy 工作台，左侧是主机、开发者和工作区，右侧是两个并排运行的演示终端](docs/screenshots/desktop.png)

<table>
  <tr>
    <th>Android · 移动开发</th>
    <th>Jarvis · 语音助手</th>
    <th>自动确认与额度</th>
  </tr>
  <tr>
    <td><img src="docs/screenshots/android.png" alt="Android 工作台中的演示主机、Agent 和工作区" width="245"></td>
    <td><img src="docs/screenshots/jarvis.png" alt="Android 的 Jarvis 设置，包含语音播报、会议记录和监工模式" width="245"></td>
    <td><img src="docs/screenshots/automation.png" alt="Android 的自动回车倒计时与开发者额度设置" width="245"></td>
  </tr>
</table>

PC 截自 Omarchy 工作台，Android 截自独立模拟器。主机和终端内容均为演示数据。

## PC 与 Web 的 Jarvis

左栏主机上方的 **助理Jarvis** 按钮会打开可拖动的悬浮对话框。可以指定主机、工作区和开发者派发任务，也可以问已有会话的进度。Jarvis 会给出任务及目标。新任务可先启动会话，开发者就绪后点击 **确认派发**。如果开发者的输入框未能识别，可用 **复制任务** 并在会话中提交。**查看进度** 显示对应会话的连接状态和最近输出。

在 **系统设置 → Jarvis 模型设置** 选择驱动。PC 的 CLI 模式默认使用已登录的本机 Codex CLI，也可配置其他可执行文件和 JSON 参数数组。自定义 CLI 从标准输入读取 JSON 消息数组，通过标准输出返回带 `reply` 和 `actions` 的 JSON 对象。API 模式填写兼容 Chat Completions 的完整地址、模型 ID 和 API Key。Web CLI 由服务管理员配置，Web API 由浏览器直接连接。[Web 配置说明](web-terminal/README.md)

## 选择客户端

| 客户端 | 使用入口 |
| --- | --- |
| Android | [构建与安装](android/README.md) |
| PC | [Omarchy](omarchy/README.md) · [Ubuntu](ubuntu/README.md) · [Windows 原生版](windows/README.md) |
| Web | 同步服务启动时加上 `--enable-web-terminal`，浏览器打开 `/web/`。[Web 使用说明](web-terminal/README.md) |
| Kindle | 浏览器打开同步服务的 `/reader/`。[Kindle 使用说明](kindle-reader/README.md) |

跨设备会话、账号和网络部署见[同步服务说明](backend/README.md)。

## 构建与发布

<details>
<summary>Android 打包、测试上传与 OSS 发布</summary>

### Build

```bash
bash scripts/build-apk.sh
```

The app package is `dev.remote.terminal`. The build script writes the debug APK
and a matching `.apk.json` record to `dist/`. The record contains the version,
UTC build time, file size and SHA-256. Use `bash scripts/build-apk.sh --bump` to
advance the Android patch version and version code, synchronize desktop version
files and build the new release. Publishing scripts read the APK's build record
and verify its bytes before upload.

### Build and upload to APP test

Set `APK_RELEASE_TOKEN` or store the token in the ignored file
`config/app-release-upload.token`, then run:

```bash
APK_RELEASE_UPDATE_LOG="Remote Dev Terminal update" bash scripts/release-test.sh
```

The upload creates a non-forced draft on the APP test management endpoint. Android update checks use the APP Test dev endpoint and select only `RemoteDevTerminal-*.apk` records, including drafts, so they do not offer another Android app's release. Publishing remains a separate step in Wish Admin. See
[`remote-dev-terminal-apk`](.agents/skills/remote-dev-terminal-apk/SKILL.md)
for the full packaging workflow.

### OSS release and Android self-update

Copy `config/app-update-oss.env.example` to the ignored `config/app-update-oss.env` and set the fixed bucket and Wish download host. The Wish deployment container provides the shared storage client and `WISH_HEALTH_OSS_ACCESS_KEY_ID` / `WISH_HEALTH_OSS_ACCESS_KEY_SECRET`; credentials never belong in this repository. Build with `bash scripts/build-apk.sh`, then publish with `APK_RELEASE_UPDATE_LOG="release notes" bash scripts/release-oss.sh`.

Release and management uploads are staged to the Wish deployment container and run as detached background tasks in `dfp-wish-app1-ddd`. These scripts do not implement OSS requests. The Wish worker publishes the fixed objects `remote-dev-terminal/android/stable/RemoteDevTerminal.apk` and `remote-dev-terminal/android/stable/version.json`, then downloads the APK through Wish HTTPS and checks the full SHA-256 and byte range. The Android app checks and downloads through `https://rxapp.ruixinjiankang.com.cn/downloads/remote-dev-terminal/` only; no CDN or direct phone-to-OSS access is used. The in-app updater verifies the SHA-256 and opens Android's package installer, which still requires the device owner's install confirmation.

To verify an already published version through the same Wish backend path, run `bash scripts/verify-apk-update.sh`. Wish operations handles bucket provisioning and legacy custom OSS domains.

</details>

桌面版本与 Android 的 `versionName` 对齐。改版后运行 `python3 scripts/sync-desktop-versions.py` 更新版本文件，或加上 `--check` 验证一致性。Android 发布时仍需单独递增 `versionCode`。
