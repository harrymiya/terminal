# Remote Dev Terminal HarmonyOS Client Design

## Intent

Build a native HarmonyOS NEXT mobile client for Remote Dev Terminal that preserves the Android client's user-visible functionality on both Huawei phones and tablets. The app is for continuing remote development sessions from a phone or a larger tablet, with the same host, agent, workspace, terminal, synchronization, file, and Jarvis workflows.

## Current project state

- The repository has a Kotlin/Jetpack Compose Android client in `android/`, currently 49 Kotlin files and about 25,800 lines.
- Android behavior includes host and agent management, workspace selection, SSH PTY/tmux sessions, reconnect and host-key trust, session tabs, terminal selection and clipboard, file browsing and transfer, quota display, operation history, offline/local operation, account sync, auto-confirm, and Jarvis voice/meeting features.
- The Android client already has compact phone navigation and a larger-screen Pad workspace with split panels, tiled terminals, and multi-tab interactions; the HarmonyOS client must preserve those behaviors responsively.
- The repository currently has no HarmonyOS project. This Windows machine has no detected DevEco Studio, HarmonyOS SDK, `hvigor`, `ohpm`, or `hdc`, so source can be reviewed here but an HAP cannot be compiled or installed until that toolchain is made available.
- The repository was clean before the user-requested fast-forward pull. `main` is now at `547beb2`, matching `origin/main`.

## Approaches considered

1. **Native ArkTS Stage app with a native SSH module — selected.** Use ArkUI/ArkTS for the app, adaptive phone/tablet workspace, settings, and native platform integrations. Use a Harmony native module (N-API/C++) for SSH PTY/SFTP and port the existing terminal buffer/rendering behavior into a maintainable Harmony implementation. Reuse the server's existing `/v1` sync protocol. This meets the user's pure HarmonyOS requirement and can cover Android behavior without relying on Android compatibility.
2. **WebView wrapper around the existing Web Terminal.** This reuses the web interface, but does not provide parity for the Android-specific native Jarvis, background monitoring, secure credential storage, Android terminal gestures, SSH host-key prompts, and mobile file flows. It also makes the requested native client less direct.
3. **Android application compatibility/translation.** It offers the most source reuse, but is not a native HarmonyOS NEXT app and therefore does not meet the explicit target.

## Goals

- Deliver a native Stage-model ArkTS/HarmonyOS NEXT application, not an Android package or a whole-app WebView.
- Match the Android mobile client feature-for-feature, including host profiles, per-host workspaces/agents, SSH authentication and host-key confirmation, interactive PTY/tmux sessions, reconnect, terminal input/rendering, file workflows, sync/history, quota and auto-confirm, settings, and Jarvis capabilities.
- Support both phones and HarmonyOS tablets. Phone layout stays compact and single-column. Tablet layout adapts to available window size and supports the Android Pad patterns: navigation/workspace split, tiled or multi-tab terminal sessions, and efficient keyboard/touch input. Orientation and window resizing must not discard active sessions or form state.
- Keep data and service compatibility with existing Android, desktop, and Web clients by preserving the backend's established API payloads and account/session semantics.
- Preserve the user-facing behavior of Android-only workflows using HarmonyOS platform equivalents where needed; record any unavoidable platform limitation explicitly in the feature parity matrix instead of silently omitting it.

## Non-goals

- Replacing or weakening the existing Android client.
- Reworking the backend protocol unless implementation uncovers a missing server capability that makes an existing Android workflow impossible.
- Porting desktop-only window layouts to the phone UI; tablet gets the existing Pad/mobile multi-session behavior, not the PC client feature set.
- Claiming feature parity from a scaffold or a successful launch alone. Every Android capability in scope must have a mapped Harmony implementation and a verification scenario.

## Decisions and constraints

- **System floor:** Target native HarmonyOS 7.0 (API 26.0.0) and later on phones and tablets, excluding legacy Android-compatible HarmonyOS devices. This follows the user's requested floor; feature-detect optional device integrations.
- **Background behavior:** The user accepts user-visible HarmonyOS background task status. Wake listening, meeting recording, workspace monitoring, and terminal reconnect remain in scope because they are Android behaviors. HarmonyOS recording must be user-authorized, started while the app is foregrounded, and use an applicable user-visible long-running task to continue recording in the background. Use only supported background modes for the other workflows, detect dropped network sessions, and reconnect on resume. Do not silently remove or weaken a workflow; if the OS prevents equivalent behavior on a target version, report the specific gap before treating parity as complete.
- **First delivery:** Produce a developer/test HAP first. AppGallery publication and production signing are a later release step, not part of this development request. The Harmony updater must use a Harmony-compatible update source and system/user installation handoff rather than trying to install an APK.
- **Live verification access:** No HarmonyOS toolchain, physical phone/tablet, SSH test host, or sync test credentials are present in this workspace. Build verification requires a DevEco/Harmony SDK; real-device and live-service verification will require those environments. No credentials will be added to the repository.

## Architecture

- **App model:** HarmonyOS NEXT Stage model with ArkTS and ArkUI, using API 26.0.0 as the minimum compatible SDK. Use a single shared domain/state layer and responsive components; select compact versus Pad workspace behavior from current window size rather than device marketing name alone.
- **Client layers:** `entry` UI and navigation; TypeScript domain models/state; local persistence and secure credential adapter; sync/API client; SSH/terminal adapter; native capability adapters for audio, background work, notifications, file selection/sharing, and app update.
- **SSH and files:** Android currently uses JSch for SSH PTY, command execution, key/fingerprint handling, and SFTP. The Harmony implementation will use a maintained native SSH library through a Harmony native module for PTY, SFTP, key authentication, and known-host verification. LAN-first/external-fallback routing and explicit fingerprint approval stay observable in the UI. The connection owner must handle HarmonyOS network suspension by rebuilding the socket and reattaching to the existing tmux session when the app resumes.
- **Terminal:** Port the behavior of `TerminalBuffer.kt` and `TerminalPage` to the Harmony client, preserving ANSI/VT behavior, CJK double-width cells, resize/scrollback, terminal selection, copy/paste, and the distinction between Ctrl+C copy (when text is selected) and sending an interrupt (when no selection exists). Keep shell input and remote session state outside view components so phone/tablet layout changes do not recreate sessions.
- **Sync:** Port the existing `/v1` account, host, workspace, agent, shared-session, and operation-log flows, including offline mode, account-scoped state, revisions/conflict handling, pending mutations, and retry behavior. Never sync SSH passwords or private keys as ordinary profile data.
- **Jarvis:** Port the Android Jarvis state machine, wake/listen flow, online/offline recognition choices, optional speaker verification, intent routing, remote CLI/API model choices, all registered MCP tool actions, memory, TTS/interruption, task monitoring/notifications, meeting capture/transcription/summaries, and relevant phone integrations. Background microphone use requires explicit user enablement and a visible HarmonyOS recording task; meeting capture starts in the foreground and may continue in the background while that task is allowed. Preserve the WeChat friend/OpenID mapping settings and the text/file handoff workflow; the system share UI remains responsible for choosing a recipient and confirming the final send. Use HarmonyOS APIs behind adapters so permissions and unavailable capabilities are explicit.
- **Security:** Store local SSH secrets and API credentials through HarmonyOS secure storage/key-management APIs; keep private key material local; pin and confirm SSH host keys per device; require the user to approve high-impact actions just as Android does.
- **Build layout:** Add an independent HarmonyOS project under `harmony/` with a Stage `entry` module, its own build instructions, and a feature-parity matrix that links each Android workflow to Harmony source and a verification scenario. Keep Harmony dependencies separate from the Gradle Android project.

## Feature scope and acceptance

The implementation is complete only when each row below has a working Harmony path on the device classes it supports, a documented verification scenario, and an entry in the parity matrix.

| Area | Required behavior |
| --- | --- |
| Hosts and credentials | Add/edit/delete hosts, LAN/external addresses and ports, LAN-first fallback, password/key auth, SSH key handling, sync identity, and first-use host-key fingerprint approval/rejection. |
| Agents and workspaces | Manage global/per-host agent presets and icons, manage and order remote workspaces, select a host/agent, and launch a workspace task. |
| Terminal sessions | Interactive SSH PTY attached to an independent tmux session; multiple sessions; create, restore, focus, rename, close, and reconnect; connection status; output/attention indicators; resize; keep session state through phone/tablet relayout. |
| Terminal interaction | ANSI/VT rendering, CJK double-width text, scrollback, selection that persists after pointer/touch release, clipboard copy/paste, safe Ctrl+C behavior, keyboard/function rows, IME switching, and touch gestures. |
| Remote files | Browse directories, upload an image/file up to Android's current 20 MB limit to the remote agent workflow, download with progress, preview supported image/text/HTML/PDF content, retain download history, and invoke the supported system share handoff. |
| Sync and history | Login/account switching, offline/local mode, automatic/manual sync, conflict/revision handling, hosts/workspaces/agents/session synchronization, shared sessions, operation log history, and restore a session from history. |
| Developer status | Read and display supported agent quota windows, periods, and resets; show connection and task state. |
| Auto-confirm | Configurable matching and delay, visible pending countdown, cancel on user input, safety records/history, and per-agent quota polling settings. |
| Jarvis assistant | Enable/disable, wake word and manual wake, recognition and voiceprint settings, speech correction/filtering, model endpoint/key/CLI setup, contextual conversation and memory, all registered MCP tools, workspace dispatch/status/terminal actions, approval handling, completion speech, Bluetooth audio routing where supported, call/contact flows where Harmony permissions allow, and WeChat friend/OpenID settings plus text/file system-share handoff. |
| Meetings and monitor | Start/pause/resume/end recording, resilient transcript storage, summary generation/provider selection, meeting history/detail/edit/delete, workspace monitoring, completion/approval alerts, ringtone/vibration and notification settings. |
| Settings and lifecycle | Sync/account, SSH public-key flow, terminal/IME/display settings, auto-confirm, quotas, Jarvis/model/voice/meeting/monitor settings, update check/download/status, and HarmonyOS permission/onboarding flows. |
| Phone and tablet layouts | Phone single-column layout with reachable controls; tablet split navigation/workspace, simultaneous terminal views or tabs, resize/orientation adaptation, physical keyboard and touch interaction, and preservation of in-flight state. |

## Delivery sequence

1. **Toolchain and foundation:** Confirm a usable DevEco/Harmony SDK; create the Stage app; establish models, secure local persistence, responsive navigation, sync client, and the parity matrix.
2. **Core remote development:** Implement host/agent/workspace management, SSH host-key trust, terminal engine, tmux session lifecycle/reconnect, phone/tablet workspaces, keyboard/clipboard behavior, SFTP browser and transfer/preview.
3. **Cross-device and operator workflows:** Implement authentication, synchronization, shared sessions, history, quota/status, auto-confirm, settings and update status.
4. **Jarvis and device integrations:** Implement voice assistant/model/MCP/memory, meeting recording/transcription, monitoring/notifications, and Harmony equivalents for Android phone integrations.
5. **Parity review and packaging:** Walk every Android feature against the matrix on phone and tablet form factors; fix gaps; compile HAP and document installation/signing requirements.

## Verification

- Compile the Stage project and produce an installable HAP with the HarmonyOS SDK.
- Use feature-driven manual scenarios against a test SSH host and the existing sync service: new host and fingerprint approval, create/reconnect/restore a task, network loss/recovery, sync between Android and Harmony, file transfer, selected-text copy versus unselected Ctrl+C interrupt, auto-confirm cancellation, Jarvis task/monitor/meeting flows.
- Check the same workspace scenarios on phone and tablet, in portrait/landscape and after resizing where supported. Verify an active SSH/tmux session remains alive and attached after layout changes.
- Do not claim full parity while any in-scope Android feature is unmapped, unimplemented, or unverified.

## References

- [HarmonyOS Stage model](https://developer.huawei.com/consumer/cn/arkui/arkui-stage/)
- [Build the first HarmonyOS ArkTS application](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/start-with-ets-stage/)
- [HarmonyOS socket connections](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/socket-connection/)
- [HarmonyOS long-running tasks](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/continuous-task/)
- [HarmonyOS background audio recording](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/background-recording/)
- [HarmonyOS 7.0 and API 26.0.0 compatibility](https://developer.huawei.com/consumer/en/doc/harmonyos-releases/upgrade-adaptation)
- Android feature source: `android/README.md`, `android/app/src/main/java/dev/remote/terminal/MainActivity.kt`, `android/app/src/main/java/dev/remote/terminal/ssh/`, `android/app/src/main/java/dev/remote/terminal/jarvis/`, and `android/app/src/main/java/dev/remote/terminal/data/`.
