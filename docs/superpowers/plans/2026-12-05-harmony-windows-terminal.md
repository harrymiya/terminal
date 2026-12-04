# HarmonyOS and Windows Terminal Improvements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver the approved HarmonyOS phone/Pad terminal improvements, shared remote auto-confirm and completion monitoring, and reliable Windows terminal selection copying.

**Architecture:** A versioned Python sidecar in the shared SSH user's tmux server is the single auto-confirm worker for remote tasks. Android, HarmonyOS, and Windows clients share its host-scoped config, per-pane lock, manual-input lease, and durable event protocol. HarmonyOS keeps its native ArkUI/Canvas/SSH design, while Windows retains xterm and fixes selection capture across the WebView/native clipboard boundary.

**Tech Stack:** Python 3, tmux, POSIX remote shell; Kotlin/JSch/Compose; ArkTS/ArkUI/HarmonyOS API 26; WPF/WebView2/C#/JavaScript/xterm; Python `unittest`, ArkTS tests, Node tests, Hvigor and Gradle builds.

**Spec:** `docs/plans/harmony-terminal-improvements.md`

## Global Constraints

- Minimum HarmonyOS version is 7.0 / API 26; phone and tablet are both supported.
- Pad mode uses the left sidebar as its only navigation/home surface; returning from settings opens the terminal workspace.
- A remote SSH host/account stores the single source of truth for auto-confirm enabled state, delay, and prompt policy version.
- Remote auto-confirm uses the same `rdt_<task-id>` tmux server/socket as the foreground client and sends at most one Enter attempt per stable prompt.
- HarmonyOS background execution is not extended with an unsupported keep-alive permission; remote tmux work continues while the client is suspended.
- Auto-confirm stays fail-closed when tmux, Python 3, the expected server/socket, a supported prompt, or protocol compatibility is missing.
- Events have stable IDs and are acknowledged only after local notification publication; a crash between sound and acknowledgement may replay sound.
- Older clients and unrelated direct SSH clients do not participate in remote input locks; enabling auto-confirm must explain this limitation.
- Preserve all existing user changes in the worktree, including `harmony/.clang-tidy` and `harmony/.clangd`; never stage them unless explicitly requested.
- Keep generated Windows `www/app.js` in sync with `windows/native/web/src/main.js` by running the existing esbuild build.
- After final verification, commit and push the completed code to `main`; never force-push.

## Review Focus

- A monitor crash between persisted `sending` state and `tmux send-keys` must not duplicate confirmation (Task 1: test crash recovery leaves the prompt unresolved and diagnosable).
- Concurrent manual input and auto-confirm on the same pane must serialize, and clients must wait for the remote lease acknowledgement before sending bytes (Tasks 1–3: test concurrent lease and confirm paths).
- A Codex full-screen TUI prompt must be recognized from the target pane without reading another tmux server or stale pane (Tasks 1–3: validate same socket and inspect real MatePad sessions).
- Chinese IME pre-edit, candidate replacement, and mid-string edits must not emit uncommitted/duplicate bytes (Task 4: unit tests and device input verification).
- Selection copy must not blur/clear xterm selection, and Ctrl+C without a selection must still interrupt (Task 5: test both paths and native clipboard acknowledgement).

---

### Task 1: Remote auto-confirm sidecar and protocol

**Files:**
- Create: `shared/rdt_auto_confirm.py`
- Create: `tests/test_remote_auto_confirm.py`
- Create: `shared/auto_confirm_vectors.json`

**Interfaces:**
- Produces a JSON-lines CLI with `install`, `configure`, `start`, `stop`, `input-lease`, `status`, `events`, and `ack` operations; each reply contains `protocol_version`, `ok`, and operation-specific fields or an actionable error.
- Produces host-scoped config, per-task monitor state, per-pane exclusive lock and expiring input leases under a private remote application directory.
- Produces at-most-once prompt handling: after acquiring the pane lock and re-reading an unchanged supported prompt, persist `sending` before one `tmux send-keys Enter`; never retry ambiguous `sending` state.
- Produces durable completion/failure events with stable IDs, idempotent acknowledgement, and cleanup when the target tmux session disappears.
- Consumes the existing prompt/decision policy represented by `detectPromptSignature` and `describeDecision`, ported to the versioned shared fixture vectors.

- [x] **Step 1: Write failing sidecar tests** for JSON protocol/version, input lease exclusion, concurrent monitor startup, stable-prompt requirement, `sending` crash recovery, durable event de-duplication/acknowledgement, session validation, and target-session cleanup.
- [x] **Step 2: Run the focused tests and verify they fail** because the sidecar module/operations do not exist.
- [x] **Step 3: Implement the sidecar state machine and JSON-lines CLI** with a tmux adapter that can be substituted with a deterministic fake in unit tests; use atomic file replacement and a process lock for shared state.
- [x] **Step 4: Run `python -m unittest tests.test_remote_auto_confirm -v`** and verify all protocol and failure-boundary cases pass.
- [x] **Step 5: Run `python -m unittest tests.test_remote_auto_confirm tests.test_desktop_auto_confirm -v`** and verify the new protocol and existing local auto-confirm behavior pass. The full root Python suite is not a usable Windows gate because it includes POSIX-only scripts and teardown assumptions; this environment has no WSL distro.
- [ ] **Step 6: Commit** the sidecar and tests as `feat: add remote tmux auto-confirm monitor`.

### Task 2: Android and Windows remote-monitor clients

**Files:**
- Create: `android/app/src/main/java/dev/remote/terminal/ssh/RemoteAutoConfirm.kt`
- Create: `android/app/src/test/java/dev/remote/terminal/ssh/RemoteAutoConfirmTest.kt`
- Create: `assets/rdt_auto_confirm.py` (bundled copy of the shared sidecar)
- Modify: `android/app/build.gradle.kts`
- Modify: `android/app/src/main/java/dev/remote/terminal/ssh/SshTerminalController.kt`
- Modify: `android/app/src/main/java/dev/remote/terminal/MainActivity.kt`
- Modify: `android/app/src/main/java/dev/remote/terminal/jarvis/watcher/WorkspaceTaskTracker.kt`
- Modify: `android/app/src/main/java/dev/remote/terminal/jarvis/watcher/WatchNotifications.kt`
- Modify: `windows/native/MainWindow.xaml.cs`
- Modify: `windows/native/RemoteDevTerminal.csproj`
- Modify: `windows/native/web/src/main.js`
- Create: `windows/native/web/src/remote-auto-confirm.js`
- Create: `tests/test_windows_remote_auto_confirm.mjs`

**Interfaces:**
- Android and Windows use the Task 1 JSON-lines protocol and bundle the same sidecar source; protocol mismatch or missing remote prerequisites returns a user-visible error without local fallback.
- Both clients disable local auto-confirm for a remote task only after remote monitor start is acknowledged; local-host sessions retain their current local behavior.
- Both clients acquire and await a short remote manual-input lease before sending manual input and renew/release the lease while the terminal remains active.
- The host-level setting is read/written remotely and clearly labeled as affecting all tasks/devices for that SSH account.
- The watcher/event client polls on foreground/connection and acknowledges stable event IDs after notification publication.

- [ ] **Step 1: Write failing Android and Node tests** for remote enable/disable synchronization, protocol mismatch, remote failure with no local fallback, input-lease ordering, multiple session events, and duplicate event acknowledgements.
- [ ] **Step 2: Run focused tests and verify the missing client policy/adapter behavior fails.**
- [ ] **Step 3: Implement Android remote monitor control and input leasing**; preserve local auto-confirm for local sessions and hook queued completion/failure events into existing sound/notification behavior.
- [ ] **Step 4: Implement the Windows JS/C# remote protocol adapter** and package the shared Python sidecar as a linked app resource; keep current local-host behavior.
- [ ] **Step 5: Run `python -m unittest tests.test_remote_auto_confirm tests.test_desktop_auto_confirm -v`, `& .\android\gradlew.bat -p .\android testDebugUnitTest`, and `node --test tests/test_windows_remote_auto_confirm.mjs`**; verify existing and new policy tests pass.
- [ ] **Step 6: Build the Windows front end with `npm run build --prefix windows/native/web` and the Android app with `& .\android\gradlew.bat -p .\android assembleDebug`**; verify both builds succeed.
- [ ] **Step 7: Commit** Android/Windows remote protocol support as `feat: coordinate remote auto-confirm across clients`.

### Task 3: Harmony remote monitor, lifecycle, and task alerts

**Files:**
- Create: `harmony/entry/src/main/ets/settings/RemoteAutoConfirm.ets`
- Create: `harmony/entry/src/test/ets/test/RemoteAutoConfirm.test.ets`
- Create: `harmony/entry/src/main/resources/rawfile/rdt_auto_confirm.py` (bundled copy of the shared sidecar)
- Modify: `harmony/entry/src/main/ets/session/SessionCoordinator.ets`
- Modify: `harmony/entry/src/main/ets/session/SessionCoordinatorRuntime.ets`
- Modify: `harmony/entry/src/main/ets/pages/Index.ets`
- Modify: `harmony/entry/src/main/ets/session/TerminalSessionState.ets`
- Modify: `harmony/entry/src/main/ets/jarvis/watcher/WorkspaceTaskTracker.ets`
- Modify: `harmony/entry/src/main/ets/jarvis/watcher/WatchController.ets`
- Modify: `harmony/entry/src/main/module.json5`

**Interfaces:**
- Consumes the Task 1 JSON-lines CLI through `SessionCoordinator.execInSession()` and the active session's resolved tmux server/socket.
- Produces a host-level remote setting, per-session monitor status, awaitable manual-input lease, and durable event replay/acknowledgement.
- Foreground re-entry reconciles the remote monitor state, reconnects sessions, syncs pane output, and posts de-duplicated task notifications; no unsupported background keep-alive mode is added.
- Foreground task completion/failure plays the existing system-compliant alert sound; suspended completion is replayed after resume, subject to notification permissions and DND.

- [ ] **Step 1: Write failing ArkTS tests** for monitor protocol status, host setting propagation, input lease acknowledgement order, event ID replay/ack, and duplicate task-state transitions.
- [ ] **Step 2: Run the focused ArkTS tests and verify they fail** for missing remote monitor coordination.
- [ ] **Step 3: Implement Harmony session lifecycle and remote input lease hooks** so remote session input is gated on lease acknowledgement before first-byte dispatch.
- [ ] **Step 4: Implement foreground reconciliation and event notification/sound** using existing watcher/notification APIs; remove remote sessions from the local auto-confirm timer after monitor acknowledgement.
- [ ] **Step 5: Run `hvigorw.bat test` from `harmony/` and verify all new ArkTS tests and existing tests pass.**
- [ ] **Step 6: Build a debug HAP** with the official DevEco `hvigorw.bat assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon` command.
- [ ] **Step 7: Commit** Harmony remote coordination and alerts as `feat(harmony): use remote auto-confirm monitors`.

### Task 4: Harmony terminal responsiveness, input, layout, and UI parity

**Files:**
- Create: `harmony/entry/src/test/ets/test/TerminalRenderPolicy.test.ets`
- Modify: `harmony/entry/src/main/ets/terminal/TerminalBuffer.ets`
- Modify: `harmony/entry/src/main/ets/session/TerminalSessionState.ets`
- Modify: `harmony/entry/src/main/ets/terminal/TerminalCanvas.ets`
- Modify: `harmony/entry/src/main/ets/terminal/TerminalViewport.ets`
- Modify: `harmony/entry/src/main/ets/components/TerminalTile.ets`
- Modify: `harmony/entry/src/main/ets/terminal/TerminalInputBar.ets`
- Modify: `harmony/entry/src/main/ets/session/PadPaneLayout.ets`
- Modify: `harmony/entry/src/main/ets/components/PadWorkspace.ets`
- Modify: `harmony/entry/src/main/ets/components/PhoneWorkspace.ets`
- Modify: `harmony/entry/src/main/ets/components/SessionTabs.ets`
- Modify: `harmony/entry/src/main/ets/pages/Index.ets`
- Modify: `harmony/entry/src/main/ets/pages/AgentsPage.ets`
- Modify: `harmony/entry/src/main/ets/pages/SettingsPage.ets`
- Modify: `harmony/entry/src/main/ets/settings/QuotaPolicy.ets`

**Interfaces:**
- Terminal frame updates are coalesced; visible Canvas reads only visible rows; scrollback is capped at 5,000 rows and is not deep-copied for each SSH data chunk.
- Pad grid uses up to two columns and expands the last incomplete row to fill the work area; one item fills the work area, three items use 2+1.
- Phone uses a single terminal with compact tabs, system safe areas, and a non-plus return icon; Pad navigation/settings return to the terminal workspace and do not duplicate the home panel.
- Codex displays five-hour and weekly remaining quota when available, and displays unavailable/loading states instead of a fake zero; settings/action colors use the existing mint/green theme and agents use `AgentMark`.
- Terminal canvas is the only visible terminal input/output surface; ArkUI IME uses preview/change-range data to send only committed edits and does not show a separate input bar.

- [ ] **Step 1: Add failing ArkTS tests** for grid rows with 1–5 panes, history cap and visible-row reads, coalesced receive snapshots, IME edit operations, quota empty/error state, and route return behavior.
- [ ] **Step 2: Run focused ArkTS tests and verify each missing behavior fails.**
- [ ] **Step 3: Implement buffer/render batching and bounded scrollback**; preserve terminal alternate-screen behavior and visible selection.
- [ ] **Step 4: Implement correct Pad grid distribution and pane resize calculation** for maximize, rotation, and three-layout switching.
- [ ] **Step 5: Implement the hidden IME bridge and committed edit-range handling**; do not send pre-edit text or duplicate candidate replacements.
- [ ] **Step 6: Implement phone/Pad route, tab, quota, icon, safe-area, and theme updates** using existing application components and tokens.
- [ ] **Step 7: Run the full ArkTS test suite and rebuild the debug HAP**; verify all tests pass and the bundle compiles.
- [ ] **Step 8: Commit** Harmony terminal/UI work as `feat(harmony): improve terminal input and workspace layouts`.

### Task 5: Windows terminal selection copy

**Files:**
- Create: `windows/native/web/src/terminal-selection.js`
- Create: `tests/test_windows_terminal_selection.mjs`
- Modify: `windows/native/web/src/main.js`
- Modify: `windows/native/MainWindow.xaml.cs`
- Modify: `windows/native/www/app.js`

**Interfaces:**
- A terminal-selection helper stores selection-change text per session and returns the current selected text without relying on a focus-changing toolbar click.
- Clipboard write requests carry a request ID and return success/failure to the UI for clear feedback.
- Ctrl+C copies when an xterm selection exists; without a selection it sends ETX. Shift+drag continues to force terminal text selection.

- [ ] **Step 1: Write failing Node tests** for cached selection survival after mouseup, copy request selection by session, Ctrl+C copy-vs-interrupt behavior, and empty selection handling.
- [ ] **Step 2: Run `node --test tests/test_windows_terminal_selection.mjs` and verify the new behavior fails.**
- [ ] **Step 3: Implement selection caching and prevent pointer/mouse down from blurring xterm**; add native clipboard success/error acknowledgement.
- [ ] **Step 4: Run the focused Node test and full Windows web test set; build with `npm run build --prefix windows/native/web`.**
- [ ] **Step 5: Commit** Windows copy support as `fix(windows): preserve and copy terminal selections`.

### Task 6: Integrated device/build verification and main integration

**Files:**
- Modify: implementation files only as required by failing verification; generated `windows/native/www/app.js` must match the built source.
- Verify: `docs/plans/harmony-terminal-improvements.md` acceptance checklist.

**Interfaces:**
- Consumes all components from Tasks 1–5; no additional behavior is added without a failing regression test.

- [ ] **Step 1: Run `python -m unittest discover -s tests -p 'test_*.py'`, `node --test tests/*.mjs`, `& .\android\gradlew.bat -p .\android testDebugUnitTest`, and `hvigorw.bat test` from `harmony/`; capture exit codes and failure counts.**
- [ ] **Step 2: Run `npm run build --prefix windows/native/web`, `& .\android\gradlew.bat -p .\android assembleDebug`, and the official DevEco HAP build command from `harmony/`.**
- [ ] **Step 3: Install the HAP on the connected MatePad and verify 1–5 panes, layouts, maximize, resize, Chinese IME, quotas, foreground alerts, remote monitor start, background/screen-lock survival, reconnect/event replay, and remote cleanup.**
- [ ] **Step 4: Inspect final diff, verify no credentials or unrelated `.clang*` files are staged, and verify generated bundle matches current JS source.**
- [ ] **Step 5: Commit remaining integration fixes, then fast-forward/merge into `main`, run the full relevant suites on the merged result, and push `main` as required by project instructions.**
