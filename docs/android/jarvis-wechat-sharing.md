# Jarvis 微信分享能力核实与方案

更新：2026-11-29

## 结论

当前无法实现“Jarvis 弹出微信好友列表、按昵称选中好友、回传所选联系人，再由用户确认发送”。微信 Android OpenSDK 6.8.0 没有向第三方应用开放好友列表或按昵称搜索接口，也没有用于把分享面板所选好友回传给应用的接口。

OpenSDK 的 `SendMessageToWX.Req` 有 `WXSceneSpecifiedContact` 场景和 `userOpenId` 字段。它表示调用方已经知道接收者的 OpenID 后，可把消息发起到指定联系人场景；它不是联系人选择器，不能从昵称解析出 OpenID。请求回调 `SendMessageToWX.Resp` 只继承通用结果字段，不包含被选择好友的昵称或联系人标识。SDK API 参考：[SendMessageToWX.Req](https://javadoc.io/static/com.tencent.mm.opensdk/wechat-sdk-android-without-mta/6.8.0/com/tencent/mm/opensdk/modelmsg/SendMessageToWX.Req.html)。本结论也通过健康 App 仓库中的 `wechat-sdk-android-6.8.0.aar` 检查 `SendMessageToWX.Req`、`SendMessageToWX.Resp`、`IWXAPI` 接口确认。

## 当前可运行方案

保留 Android 系统分享面板作为主路径：

1. Jarvis 调用 `manage_remote_files(action="share", path=远端绝对路径, recipient=好友称呼)`。
2. 客户端通过 SSH/SFTP 把文件先下载到手机 `Download/Remote Dev Terminal`，并校验收到字节数等于远端文件大小。
3. 完整下载后，手机使用 Android `ACTION_SEND` 与 `Intent.createChooser` 把本地 `content://` 文件 URI 交给微信。系统分享面板和微信负责选择会话；Jarvis 把好友称呼显示为面板提示，但不会声称已发送。
4. 用户在微信中选择好友并确认发送。该方案不会从服务器调用微信，也不需要复用健康 App 的 OpenSDK 身份。

纯文字使用 `send_wechat_message`，同样打开微信系统分享面板，预填文字并提示目标好友。Jarvis 能确认面板已拉起，不能确认用户最终发送或消息送达。

代码位置：

- Jarvis 工具定义：`android/app/src/main/java/dev/remote/terminal/jarvis/mcp/JarvisToolRegistry.kt`（`manage_remote_files`、`send_wechat_message`）。
- SFTP 绝对路径校验和远端文件属性：`android/app/src/main/java/dev/remote/terminal/ssh/RemoteDirectoryBrowser.kt`。
- 本地下载、完整性校验、预览及系统分享交接：`android/app/src/main/java/dev/remote/terminal/MainActivity.kt`（`downloadRemoteFileToPhone`、`manageRemoteFilesHandler`、`openWechatShare`）。
- Android 查询微信包名及 FileProvider：`android/app/src/main/AndroidManifest.xml`、`android/app/src/main/res/xml/file_share_paths.xml`。

## 健康 App 微信身份是否可复用

`jiankang_app_uniapp/config/app-release-lanes.json` 与 `jiankang_app_release/config/app-release-lanes.json` 的 dev/release 身份配置一致，但这些身份属于健康 App：

| 泳道 | Android 包名 | 微信 AppID | 签名配置 |
| --- | --- | --- | --- |
| dev/test | `com.ruixin.jiankang.test` | 已配置（尾号 `7b38`） | `test` 泳道签名 |
| release | `com.ruixin.jiankang` | 已配置（尾号 `876b`） | `release` 泳道签名 |

Remote Dev 的 `applicationId` 是 `dev.remote.terminal`，与两条健康 App 泳道都不同。OpenSDK AppID 的 Android 开发信息应与实际应用包名和签名对应；直接复制健康 App 的 AppID/签名/包名会造成身份不匹配，也会让 Android 包身份冲突。腾讯文档说明移动应用登记需要提交 Android 包名及应用签名：[移动应用开发参数说明](https://pay.wechatpay.cn/doc/v3/partner/4012089542)。

健康 App 的 `WXEntryActivity` 位于 `com.ruixin.jiankang.wxapi`，源码注释明确它锚定正式包名，test/demo 包不会收到该回调。Remote Dev 不能直接复用该 Activity 包路径。当前系统 `ACTION_SEND` 不依赖这段 OpenSDK 回调代码，因此现有手动转发路径不受影响。

## 若要为 Remote Dev 接入 OpenSDK

1. 由 Remote Dev 所属主体在微信开放平台注册/认证开发者账号，并在账号下创建独立的 Android 移动应用，按平台要求提交应用名称、简介、图标、应用官网/下载信息及审核材料；申请并通过应用审核以取得该应用自己的 AppID 和分享能力。微信分享申请与审核要求以开放平台当前后台为准。
2. 在该移动应用的 Android 开发信息里登记 `dev.remote.terminal` 及实际 APK 使用的签名。debug 和 release 若签名不同，应安排匹配的联调/正式身份或统一签名策略；不能把健康 App 的签名身份当作 Remote Dev 的身份。
3. 在 Remote Dev 内集成对应 OpenSDK、注册自己的 AppID，并在 `dev.remote.terminal.wxapi.WXEntryActivity` 实现 `IWXAPIEventHandler` 回调。微信移动应用登记要求包名与签名对应：[腾讯 Android 应用参数说明](https://pay.wechatpay.cn/doc/v3/partner/4054257714)。
4. 如果需要 SDK 的 `WXSceneSpecifiedContact`，还必须有接收者在该应用身份下可用的 `userOpenId`。微信 SDK 本身不提供好友列表/昵称查询；需要由用户授权产生的标识和合法的联系人映射来源。否则继续使用系统分享面板由用户自己选好友。

创建独立移动应用/AppID并不等同于申请微信支付；除非产品还需要支付，否则不应申请或绑定商户支付权限。

## 不变更项

健康 App 的配置、签名、包名、OpenSDK 与回调均未修改。大文件继续严格按“先 SFTP 下载到手机并校验完整，再由手机端系统分享面板交给微信”的顺序处理。
