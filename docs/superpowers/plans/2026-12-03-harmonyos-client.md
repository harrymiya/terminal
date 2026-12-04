# HarmonyOS Native Client Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a native HarmonyOS 7.0+ phone and tablet client with feature parity to the current Android Remote Dev Terminal app.

**Architecture:** ArkTS/ArkUI Stage application with a shared domain, persistence, and sync layer; C++ N-API modules provide SSH PTY/SFTP and native offline speech integration. A TypeScript terminal state model and ArkUI Canvas renderer preserve Android terminal behavior. The existing backend `/v1` protocol remains the source for cross-device account and session data.

**Tech Stack:** DevEco Studio 26.0.1.450 with HarmonyOS SDK package 26.0.1.130 (compile/target 26.0.1, compatible floor 26.0.0 for HarmonyOS 7.0); ArkTS, ArkUI Stage, Hvigor, ohpm; C++17 N-API; libssh2 1.11.1 with OpenSSL 3.5.10; sherpa-onnx 2.0.2 HarmonyOS integration; HarmonyOS Preferences/RelationalStore and Universal Keystore Kit.

**Spec:** `docs/superpowers/specs/2026-12-03-harmonyos-client-design.md`

## Global Constraints

- Minimum supported OS is HarmonyOS 7.0 / API 26.0.0; phone and tablet are both supported.
- Use the native Stage model and ArkTS/ArkUI. Do not deliver an Android compatibility package or wrap the whole app in WebView.
- Preserve Android user-visible behavior across hosts, agents, workspaces, SSH/tmux sessions, terminal, file transfer, sync/history, quota, auto-confirm, Jarvis, meetings, monitoring, and settings.
- Auto layout follows Android's rule: Pad mode when smallest window width is at least 600 vp or current width is at least 840 vp; persist `auto`, `pad`, or `phone` override.
- Reuse the current sync service's `/v1` routes and revision semantics. Do not send SSH passwords, API keys, or private keys to that service.
- SSH trust is per device and explicit. An unknown or changed host key never connects until the user approves the displayed fingerprint.
- Background microphone and long-running work must be user-initiated, use HarmonyOS-supported task modes, and show system-visible status. Resume/reconnect on foreground return.
- First artifact is a developer/test HAP. AppGallery release and production signing remain outside this plan.
- Each completed implementation task is committed and pushed, as required by `AGENTS.md`; use a `codex/` feature branch and never force-push.
- Do not add APK packaging or upload behavior to the HarmonyOS build scripts.

## Review Focus

- LAN endpoint failure, invalid ports, and external fallback must preserve Android routing order and host identity (Task 4: build and manually follow both reachable and unreachable endpoint paths).
- Unknown or changed SSH fingerprints must block PTY, SFTP, and file operations until approval (Task 4: manually confirm, reject, then reconnect to a changed fingerprint).
- VT/ANSI input, CJK width, terminal resize, and selection must not corrupt output or turn a copy into SIGINT (Task 5: manually exercise selected-text copy and unselected Ctrl+C on phone and tablet).
- Background suspension and permission revocation must not report a live session or microphone task after it stopped (Tasks 7 and 10: manually background/lock, revoke or interrupt, resume, and inspect state/reconnect behavior).
- Rotation and window resizing must preserve session identity, terminal buffer, and editor input while changing between phone and Pad layouts (Task 6: manually resize/rotate with multiple live sessions).

---

### Task 1: Toolchain and Stage application scaffold

**Files:**
- Create: `harmony/AppScope/app.json5`, `harmony/AppScope/resources/base/element/string.json`, `harmony/AppScope/resources/base/media/app_icon.svg`
- Create: `harmony/build-profile.json5`, `harmony/hvigorfile.ts`, `harmony/oh-package.json5`, `harmony/hvigor/hvigor-config.json5`
- Create: `harmony/entry/build-profile.json5`, `harmony/entry/hvigorfile.ts`, `harmony/entry/oh-package.json5`
- Create: `harmony/entry/src/main/module.json5`
- Create: `harmony/entry/src/main/ets/entryability/EntryAbility.ets`
- Create: `harmony/entry/src/main/ets/pages/Index.ets`
- Create: `harmony/entry/src/main/resources/base/profile/main_pages.json`, `harmony/entry/src/main/resources/base/element/color.json`
- Create: `harmony/README.md`

**Interfaces:**
- Produces: bundle id `dev.remote.terminal.harmony`; module `entry`; product `default`; API floor 26.0.0.
- Consumes: the official DevEco Studio 26.0.1.450 / HarmonyOS SDK package 26.0.1.130 toolchain; compile target 26.0.1 and compatible floor 26.0.0.

- [x] Check available disk space and official DevEco/SDK locations; install DevEco Studio 26.0.1.450 and its bundled SDK package 26.0.1.130. Set `DEVECO_SDK_HOME` to the parent `sdk` directory containing `default/`.
- [x] Create the Stage project and one `UIAbility`; `Index.ets` renders the app shell and route container without Android or WebView dependencies.
- [x] Run `ohpm install` from `harmony/` and build with the DevEco-bundled `hvigorw.bat assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon`.
- [x] Confirm the command produces `harmony/entry/build/default/outputs/default/entry-default-unsigned.hap`. Local debug signing is deferred to Task 11 because no signing profile is configured. Commit and push the scaffold.

### Task 2: Domain models and account-scoped local storage

**Files:**
- Create: `harmony/entry/src/main/ets/model/Models.ets`
- Create: `harmony/entry/src/main/ets/storage/LocalStore.ets`
- Create: `harmony/entry/src/main/ets/storage/SecretVault.ets`
- Create: `harmony/entry/src/main/ets/storage/SessionStore.ets`

**Interfaces:**
- Consumes: Stage context and HarmonyOS Preferences/RelationalStore/Universal Keystore Kit.
- Produces: `LocalStore.initialize(context): Promise<void>`, `loadHosts(): Promise<HostProfile[]>`, `saveHosts(hosts): Promise<void>`, `loadAgents(): Promise<AgentPreset[]>`, `saveAgents(agents): Promise<void>`, `loadAccountSettings(account): Promise<AccountSettings>`, `saveAccountSettings(account, settings): Promise<void>`, `saveSecret(account, key, value): Promise<void>`, `loadSecret(account, key): Promise<string | undefined>`, `loadTasks(hosts, agents): Promise<TerminalTask[]>`, `saveTask(task): Promise<void>`, and `removeTask(id): Promise<void>`.
- Produces types matching Android `HostProfile`, `HostEndpoint`, `ProjectDirectory`, `AgentPreset`, `TerminalTask`, `QuotaWindow`, `OperationLogEntry`, `DownloadedFileRecord`, `WechatFriendOpenIdMapping`, and Jarvis settings.

- [x] Define the above model fields and stable JSON serialization for local migration and network payloads.
- [x] Implement account-scoped preferences and task/log tables; encrypt secrets using a device-kept key and authenticated encryption. Keep private SSH keys and passwords outside profile JSON.
- [x] Implement migration/version markers and deterministic account switching so one account's hosts, logs, Jarvis settings, and pending sync mutations cannot appear in another account.
- [x] Build the HAP with the Task 1 command and verify the storage types compile; commit and push.

### Task 3: Sync client and offline mutation queue

**Files:**
- Create: `harmony/entry/src/main/ets/sync/SyncClient.ets`
- Create: `harmony/entry/src/main/ets/sync/SyncCoordinator.ets`
- Create: `harmony/entry/src/main/ets/sync/SyncConflict.ets`
- Modify: `harmony/entry/src/main/ets/storage/LocalStore.ets`

**Interfaces:**
- Consumes: Task 2 models and persistent account-scoped mutation queue.
- Produces: `authenticate(url, action, username, password): Promise<SyncAuthResult>`, `listHosts(): Promise<HostProfile[]>`, `saveHost(host): Promise<RevisionResult>`, `deleteHost(id): Promise<void>`, `getHostState(id): Promise<HostState>`, `getWorkspaces(hostId): Promise<Revisioned<ProjectDirectory[]>>`, `saveWorkspaces(hostId, items, baseRevision): Promise<Revisioned<ProjectDirectory[]>>`, `getAgents(): Promise<Revisioned<AgentPreset[]>>`, `saveAgents(items, baseRevision): Promise<Revisioned<AgentPreset[]>>`, `syncSessions(hostId, username, mutations): Promise<SessionSyncBatch>`, `fetchOperationLogs(limit): Promise<OperationLogEntry[]>`, and `pushOperationLogs(items): Promise<OperationLogEntry[]>`.

- [x] Implement `POST /v1/auth/{action}`, `/v1/hosts`, `/v1/hosts/{id}`, `/v1/hosts/{id}/state`, `/v1/workspaces/{id}`, `/v1/agents/account`, `/v1/hosts/{id}/users/{username}/sessions`, and `/v1/operation-logs` with bearer auth and Android-compatible JSON fields.
- [x] Preserve HTTP 409 revision conflicts, exact username URL encoding, failed-request distinction from empty data, retryable queued PUT/DELETE mutations, legacy-host matching, and account switching.
- [x] Add manual sync, configurable 5–300 second polling, auto-sync, and offline-only state to the coordinator; secrets never enter sync requests.
- [x] Build the unsigned debug HAP and pass 14 local ArkTS tests; commit and push.
- [x] Defer device login/account-switch/conflict/offline-reconnect checks to Task 11 because this worktree has no connected `hdc` target or sync test credentials; the local ArkTS suite covers sync payload and queue behavior.

### Task 4: SSH native module, host trust, and SFTP primitives

**Files:**
- Create: `harmony/entry/src/main/cpp/CMakeLists.txt`
- Create: `harmony/entry/src/main/cpp/ssh/SshBridge.cpp`
- Create: `harmony/entry/src/main/cpp/ssh/SshConnection.cpp`
- Create: `harmony/entry/src/main/cpp/ssh/SftpOperations.cpp`
- Create: `harmony/entry/src/main/ets/ssh/SshNative.ets`
- Create: `harmony/entry/src/main/ets/ssh/HostRouteResolver.ets`
- Create: `harmony/entry/src/main/ets/ssh/HostKeyStore.ets`
- Modify: `harmony/entry/build-profile.json5`

**Interfaces:**
- Consumes: Task 2 secure storage and host models; API 26 N-API/CMake toolchain.
- Produces: `HostRouteResolver.resolve(host, force): Promise<HostRoute>`, `SshNative.connect(options, onHostKey): Promise<number>`, `openPty(connectionId, cols, rows, command): Promise<void>`, `write(connectionId, bytes): Promise<void>`, `resize(connectionId, cols, rows): Promise<void>`, `exec(connectionId, command, cwd, timeoutMs): Promise<CommandExecResult>`, `listFiles(connectionId, path): Promise<RemoteFileListing>`, `upload(connectionId, source, destination, onProgress): Promise<void>`, `download(connectionId, source, destination, onProgress): Promise<void>`, and `close(connectionId): Promise<void>`.

- [x] Vendor pinned libssh2 1.11.1 and OpenSSL 3.5.10 under `cpp/third_party/`; include upstream license notices. Build ARM64 and the DevEco emulator ABI from source.
- [x] Implement SSH password/public-key authentication, PTY allocation, terminal resize, command execution, SFTP list/stat/upload/download, bounded timeouts, cancellation, and deterministic native resource cleanup.
- [x] Validate host keys before authentication. Reject unknown/mismatched keys by default; return address, port, and SHA-256 fingerprint for UI confirmation; after approval, persist the fingerprint locally and require it on reconnect.
- [x] Implement Android-compatible LAN-first route probing and external fallback without changing host identity. Build the HAP and cover route and trust-store behavior with local ArkTS tests. Defer live endpoint and host-key accept/reject checks to Task 11 because no `hdc` target or SSH test host is available; commit and push.

### Task 5: Terminal state engine and touch/keyboard behavior

**Files:**
- Create: `harmony/entry/src/main/ets/terminal/TerminalBuffer.ets`
- Create: `harmony/entry/src/main/ets/terminal/TerminalTypes.ets`
- Create: `harmony/entry/src/main/ets/terminal/TerminalCanvas.ets`
- Create: `harmony/entry/src/main/ets/terminal/TerminalInputBar.ets`
- Create: `harmony/entry/src/main/ets/terminal/TerminalSelection.ets`

**Interfaces:**
- Consumes: SSH byte/text callbacks from Task 4.
- Produces: `TerminalBuffer.feed(text): void`, `resize(cols, rows): void`, `snapshot(): TerminalSnapshot`, `readScrollback(offset, limit): TerminalRow[]`; `TerminalSelection.begin(point)`, `update(point)`, `finish(): string`, `clear()`; `TerminalCanvas` renders a snapshot and emits cell coordinates.

- [x] Port Android `TerminalBuffer.kt` semantics: ANSI CSI/OSC, cursor and erase commands, alternate screen, scrollback, resize, color attributes, CJK double-width cells, and incomplete escape sequences across chunks.
- [x] Render cells with ArkUI Canvas using a monospace font and measured width; preserve scroll position while the viewport changes and keep buffer ownership outside the view.
- [x] Implement touch selection that remains after pointer release, copy/paste through Harmony clipboard, the two-row quick-key bar, IME toggle, and safe Ctrl+C: copy selected text; otherwise send byte `0x03` to the shell.
- [x] Build the HAP and pass local ArkTS tests; defer manual ANSI/CJK, touch, IME, clipboard permission, scrolling, and Ctrl+C checks on phone and tablet to Task 11 because no `hdc` target is connected; commit and push.

### Task 6: Session coordinator and adaptive phone/Pad workspace

**Files:**
- Create: `harmony/entry/src/main/ets/session/SessionCoordinator.ets`
- Create: `harmony/entry/src/main/ets/session/SessionCoordinatorRuntime.ets`
- Create: `harmony/entry/src/main/ets/session/SessionPolicy.ets`
- Create: `harmony/entry/src/main/ets/session/TerminalSessionState.ets`
- Create: `harmony/entry/src/main/ets/pages/HomePage.ets`
- Create: `harmony/entry/src/main/ets/pages/WorkspacePage.ets`
- Create: `harmony/entry/src/main/ets/components/PhoneWorkspace.ets`
- Create: `harmony/entry/src/main/ets/components/PadWorkspace.ets`
- Create: `harmony/entry/src/main/ets/components/SessionTabs.ets`
- Create: `harmony/entry/src/main/ets/components/TerminalTile.ets`
- Create: `harmony/entry/src/main/ets/components/WorkspaceCallbacks.ets`
- Modify: `harmony/entry/src/main/ets/pages/Index.ets`
- Modify: `harmony/entry/src/main/ets/entryability/EntryAbility.ets`
- Modify: `harmony/entry/src/main/ets/ssh/SshNative.ets`
- Modify: `harmony/entry/src/main/ets/terminal/TerminalCanvas.ets`
- Modify: `harmony/entry/src/main/module.json5`
- Modify: `harmony/entry/src/test/List.test.ets`
- Create: `harmony/entry/src/test/ets/test/SessionPolicy.test.ets`
- Create: `harmony/entry/src/test/ets/test/SessionCoordinator.test.ets`

**Interfaces:**
- Consumes: Tasks 2–5.
- Produces: `SessionCoordinator.openTask(host, directory, agent, initialCommand?): Promise<TerminalSessionState>`, `restoreTask(task): Promise<TerminalSessionState>`, `reconnect(id): Promise<void>`, `focus(id): void`, `rename(id, title): Promise<void>`, `close(id, terminateRemote): Promise<void>`, `send(id, data): Promise<void>`, `resize(id, cols, rows): Promise<void>`, and observable session list/active session state.

- [x] Create a session independently from its view; launch one tmux session per task, restore shared sessions, keep session title/source, mark unread/attention, reconnect on network recovery, and preserve Android close-versus-remote-terminate behavior.
- [x] Implement routes for Home, Manage, Terminal, Agents, Logs, Settings, and Sync Login; support multiple tabs, swipe on phone, and tile/multi-view on Pad.
- [x] Implement auto layout with Android's `smallest width >= 600 vp || width >= 840 vp` rule and persisted `auto`/`pad`/`phone` override. Adapt to rotation/window resizing without recreating active sessions.
- [x] Pass 39 local ArkTS tests and build the unsigned debug HAP. Defer manual phone/Pad resize, rotation, host-key, and live SSH/tmux recovery checks to Task 11 because `hdc list targets` is empty; commit and push.

### Task 7: Host/agent/workspace management and remote file workflows

**Files:**
- Create: `harmony/entry/src/main/ets/pages/ManagePage.ets`
- Create: `harmony/entry/src/main/ets/pages/AgentsPage.ets`
- Create: `harmony/entry/src/main/ets/components/HostEditor.ets`
- Create: `harmony/entry/src/main/ets/components/WorkspaceEditor.ets`
- Create: `harmony/entry/src/main/ets/components/AgentEditor.ets`
- Create: `harmony/entry/src/main/ets/files/RemoteFileBrowser.ets`
- Create: `harmony/entry/src/main/ets/files/RemoteFileTransfer.ets`
- Create: `harmony/entry/src/main/ets/files/FilePreview.ets`
- Create: `harmony/entry/src/main/ets/files/SystemShare.ets`
- Create: `harmony/entry/src/main/ets/management/ManagementPolicy.ets`
- Create: `harmony/entry/src/main/ets/files/RemoteFilePolicy.ets`
- Create: `harmony/entry/src/main/ets/sync/ManagementMutationQueue.ets`
- Create: `harmony/entry/src/main/ets/ssh/HostCredentials.ets`
- Modify: `harmony/entry/src/main/ets/sync/SyncCoordinator.ets`
- Modify: `harmony/entry/src/main/ets/storage/LocalStore.ets`
- Modify: `harmony/entry/src/main/ets/session/SessionCoordinator.ets`
- Modify: `harmony/entry/src/main/ets/pages/Index.ets`
- Modify: `harmony/entry/src/main/ets/components/TerminalTile.ets`

**Interfaces:**
- Consumes: Tasks 2–6 and Task 4 SFTP APIs.
- Produces: CRUD flows for `HostProfile`, `ProjectDirectory`, and `AgentPreset`; `RemoteFileBrowser.list(path)`, `RemoteFileTransfer.upload(localUri, onProgress)`, `download(remotePath, onProgress)`, and `FilePreview.open(record)`.

- [x] Implement host editor (LAN/external endpoint, ports, user, icon, sync identity, credential and key selection), agent/workspace CRUD and ordering, per-host/global agents, remote directory picker, and launch action.
- [x] Browse remote directories; upload image/files up to 20 MiB into `~/.remote-dev-terminal/` and send the remote path to the active session on the same host; download with byte-count verification and progress.
- [x] Implement preview for supported image, text, HTML, and PDF files; retain account-scoped download records; preserve WeChat friend/OpenID settings and hand text/files to the Harmony system share UI, which remains responsible for recipient selection and final send.
- [x] Build the unsigned debug HAP and run 53 local ArkTS tests (0 failures). Device checks for host editing, remote SFTP transfer, preview, and system share are deferred to Task 11 because `hdc list targets` is empty; commit and push this task.

### Task 8: History, quota, auto-confirm, settings, and updater

**Files:**
- Create: `harmony/entry/src/main/ets/pages/OperationLogsPage.ets`
- Create: `harmony/entry/src/main/ets/pages/SettingsPage.ets`
- Create: `harmony/entry/src/main/ets/settings/AutoConfirmEngine.ets`
- Create: `harmony/entry/src/main/ets/settings/QuotaReader.ets`
- Create: `harmony/entry/src/main/ets/update/AppUpdateClient.ets`
- Create: `harmony/entry/src/main/ets/update/AppUpdateController.ets`
- Modify: `harmony/entry/src/main/ets/storage/LocalStore.ets`

**Interfaces:**
- Consumes: Tasks 2–7 and the Android setting/model definitions.
- Produces: `AutoConfirmEngine.observe(sessionId, visibleScreen): void`, `cancel(sessionId): void`, `setEnabled(enabled, delaySeconds): Promise<void>`, `QuotaReader.read(session): Promise<QuotaWindow[] | undefined>`, and update controller operations `check()`, `download()`, `stop()`, and `status()`.

- [x] Port operation log merge/sync and restore-from-history; quota parsing for Codex, Claude, and Antigravity; polling period and visible quota windows/reset times.
- [x] Port auto-confirm prompt signatures, per-session countdown, cancel-on-user-input, account-scoped enable/delay, and a 200-entry decision history.
- [x] Port settings for sync/offline, local SSH key generation/public-key copy onboarding, layout/IME, auto-confirm, quota interval, Jarvis and audio, monitor alert, meeting, WeChat mapping, and app update.
- [x] Implement HAP update check/download/progress/stop against a Harmony-specific manifest/artifact path; published updates use the official AppGallery check and user-confirmed update dialog. Reject APK artifacts.
- [x] Run 67 local ArkTS tests and build the unsigned debug HAP; commit and push. Manual phone/Pad inspection of history restore, live quota, auto-confirm cancellation, and AppGallery dialogs is deferred to Task 11 because `hdc list targets` is empty.

### Task 9: Jarvis model client, conversation, memory, and MCP tools

**Files:**
- Create: `harmony/entry/src/main/ets/jarvis/JarvisCoordinator.ets`
- Create: `harmony/entry/src/main/ets/jarvis/JarvisAgent.ets`
- Create: `harmony/entry/src/main/ets/jarvis/JarvisConfig.ets`
- Create: `harmony/entry/src/main/ets/jarvis/ModelClient.ets`
- Create: `harmony/entry/src/main/ets/jarvis/RemoteCliModel.ets`
- Create: `harmony/entry/src/main/ets/jarvis/MemoryManager.ets`
- Create: `harmony/entry/src/main/ets/jarvis/mcp/McpTool.ets`
- Create: `harmony/entry/src/main/ets/jarvis/mcp/JarvisToolRegistry.ets`
- Create: `harmony/entry/src/main/ets/jarvis/ui/JarvisPanel.ets`

**Interfaces:**
- Consumes: Tasks 2–8 and configured model/API credentials.
- Produces: `JarvisCoordinator.start/stop/manualWake()`, `respond(text): Promise<JarvisReply>`, `executeTool(name, args): Promise<ToolOpResult>`, `MemoryManager.recall/record/summarize()`, and tool registration with the Android registry's names, parameters, safety/confirmation rules, and return semantics.

- [x] Port model API configuration (OpenAI-compatible URL/key/model), remote CLI invocation over an explicitly selected SSH host/agent, conversation context, speech-ready responses, and user-configurable target host/agent.
- [ ] Port all registered Android MCP tools and behaviors for app state, hosts/agents/workspaces, session dispatch/open/focus/close/reconnect/rename/scroll/input, remote command execution, SSH trust, sync, settings, logs, files, update state, monitoring, memory, and web search/fetch.
- [x] Port account-isolated short/long memory behavior and graceful fallback when model endpoints are unavailable; preserve confirmation for impactful operations.
- [ ] Build the HAP and manually verify voice/text tool dispatch against multiple hosts and same-name workspaces; commit and push.

Task 9 local implementation verification: 80 DevEco ArkTS tests passed, including Jarvis API endpoint policy, explicit host/path target resolution, account-isolated memory, all 46 registered Android MCP tool schemas, confirmation policy, remote CLI quoting/model routing, and bounded model-turn parsing. DevEco built `harmony/entry/build/default/outputs/default/entry-default-unsigned.hap`. Monitoring execution is completed in Task 10. Manual multi-host/same-name workspace and voice dispatch checks are deferred to Task 11 because `hdc list targets` is empty and no SSH acceptance host is configured.

### Task 10: Voice, background lifecycle, monitoring, and meetings

**Files:**
- Create: `harmony/entry/src/main/ets/jarvis/VoicePerceptor.ets`
- Create: `harmony/entry/src/main/ets/jarvis/VoiceSynthesizer.ets`
- Create: `harmony/entry/src/main/ets/jarvis/AudioTaskService.ets`
- Create: `harmony/entry/src/main/ets/jarvis/meeting/MeetingRecorder.ets`
- Create: `harmony/entry/src/main/ets/jarvis/meeting/MeetingStore.ets`
- Create: `harmony/entry/src/main/ets/jarvis/meeting/MeetingPages.ets`
- Create: `harmony/entry/src/main/ets/jarvis/watcher/WorkspaceTaskTracker.ets`
- Create: `harmony/entry/src/main/ets/jarvis/watcher/WatchController.ets`
- Modify: `harmony/entry/src/main/module.json5`

**Interfaces:**
- Consumes: Task 9 coordinator/model interfaces, Task 4 SSH output, and HarmonyOS microphone/audio/background-task/notification APIs.
- Produces: `VoicePerceptor.start(config, listener)`, `stop()`, `release()`; `VoiceSynthesizer.speak(text, options)`; `MeetingRecorder.start/pause/resume/stop()`; `WatchController.start/stop/status(sessionId)`.

- [ ] Integrate sherpa-onnx 2.0.2 HarmonyOS support for offline recognition, keyword spotting, and voiceprint enrollment/clear/verification; keep cloud ASR configurable and speech corrections/filtering compatible with Android.
- [ ] Implement native and cloud TTS selection, adjustable pitch/rate, interruptible dialogue, wake/manual wake, ringtone/haptic alerts, Bluetooth audio routing where Harmony APIs permit, and contact/phone actions behind permission-aware adapters.
- [ ] Request microphone authorization and start continuous recognition/meeting recording only from a user action in the foreground; declare a recording long-running task and show a system-visible status while it is active.
- [ ] Implement durable meeting transcript segments, recovery after interruption, provider-selected summary, meeting list/detail/rename/delete, workspace state tracking, approval/completion notifications, and reconnect after OS network suspension.
- [ ] Build the HAP and manually background/lock/reopen during voice, recording, SSH, and monitoring; verify visible task state and accurate reconnect/pause status; commit and push.

### Task 11: Full parity audit and developer documentation

**Files:**
- Create: `harmony/docs/android-feature-parity.md`
- Modify: `harmony/README.md`
- Modify: root `README.md`
- Create: `scripts/build-harmonyos.ps1`

**Interfaces:**
- Consumes: Tasks 1–10 and the Android feature inventory in `android/`.
- Produces: one row for every Android user-visible feature, its Harmony implementation location, supported device/layout, and observed verification result; reproducible debug HAP build instructions.

- [ ] Compare every Android settings section, screen route, model field, storage behavior, MCP tool, audio/meeting flow, and terminal/file action with the Harmony app; add no “complete” marker to unmapped or unavailable behavior.
- [ ] Add a PowerShell build script that installs project dependencies and runs the official Hvigor `assembleHap` command; do not call Android APK upload/publish scripts.
- [ ] Build the final HAP and check the feature matrix on HarmonyOS 7.0 phone and tablet form factors, including portrait/landscape and width threshold changes; commit and push.

## Execution Notes

- Implement inline in this Codex session, in an isolated `codex/harmonyos-client` worktree branched from the pushed design commit. The native SSH, terminal, and session interfaces are tightly coupled, so one executor will keep their contracts consistent.
- DevEco Studio 26.0.1.450 and SDK 26.0.1.130 are installed and local ArkTS tests/HAP builds pass. No `hdc` target is connected, so physical-device acceptance requires HarmonyOS 7 phone and tablet access and is tracked in Task 11.
- Official Hvigor HAP build command: `hvigorw.bat assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon` from `harmony/`.
- Dependencies pinned at plan time: libssh2 1.11.1, OpenSSL 3.5.10, and sherpa-onnx 2.0.2. Recheck security patch versions before vendoring; keep upstream license notices in the HAP notices.

## Primary references

- [HarmonyOS 7.0 / API 26 compatibility](https://developer.huawei.com/consumer/en/doc/harmonyos-releases/upgrade-adaptation)
- [Hvigor command-line HAP build](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-command-line-building-app/)
- [libssh2 1.11.1 release](https://github.com/libssh2/libssh2/releases)
- [OpenSSL release timeline](https://www.openssl-library.org/news/timeline/)
- [sherpa-onnx v2.0.2 and HarmonyOS support](https://github.com/k2-fsa/sherpa-onnx/releases)
