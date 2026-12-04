# HarmonyOS Terminal Usability Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make restored HarmonyOS Pad terminals render and accept input correctly, with working maximize and vertical/horizontal/grid layout controls.

**Architecture:** Keep SSH sessions and VT state in `SessionCoordinator`/`TerminalSessionState`; make Canvas resizing stable and wide-glyph aware; bridge terminal taps to the existing focused `TextInput`; drive Pad layout and maximize from explicit Index state.

**Tech Stack:** ArkTS, ArkUI Canvas/Grid/TextInput, Hypium, DevEco Hvigor, HDC device verification.

**Spec:** `docs/superpowers/specs/2026-12-04-harmony-terminal-usability-design.md`

## Global Constraints

- Support HarmonyOS API 26.0.0+ and keep phone sessions single-pane.
- Keep SSH/tmux ownership outside view components; route changes must not recreate sessions.
- Keep the tablet sidebar visible while maximizing a terminal so another session remains selectable.
- Do not clear local app data; do not print or commit credentials.

## Review Focus

- Rapid pane size changes during mount or route remount must emit only the final PTY size.
- CJK wide characters at the last visible columns must remain complete and correctly aligned.
- Refresh reconciles the full shared snapshot, including deleting sessions whose host was removed remotely.
- A terminal tap while text selection is active must not discard the selection or send a click unexpectedly.
- Closing the maximized session must return to the selected tiled layout without a stale blank pane.
- One- and three-session layouts must fill the intended rows/columns without clipping or scrolling.

---

### Task 1: Stabilize terminal drawing and PTY sizing

**Files:**
- Modify: `harmony/entry/src/main/ets/terminal/TerminalCanvas.ets`
- Modify: `harmony/entry/src/main/ets/terminal/TerminalBuffer.ets`
- Create: `harmony/entry/src/main/ets/terminal/TerminalViewport.ets`
- Modify: `harmony/entry/src/test/ets/test/Terminal.test.ets`
- Modify: `harmony/entry/src/test/List.test.ets`

**Interfaces:**
- Produces: `measureTerminalViewport(width, height, fontSize, asciiWidth, wideGlyphWidth)` with a stable wide-glyph cell width.
- Produces: a debounced viewport callback that reports only the final measured columns/rows after rapid `onAreaChange` events.

- [x] **Step 1: Write failing tests** for double-width glyph cell metrics and alternate-screen resize behavior that cannot retain stale status rows.
- [x] **Step 2: Run the focused Hypium tests** and confirm each new assertion fails for the reported rendering issue.
- [x] **Step 3: Implement** measured CJK-aware cell width, coalesced viewport-size notifications, serialized PTY resize, no-op identical resize, and safe alternate-screen resize handling.
- [x] **Step 4: Run the focused Hypium tests and full available Harmony test suite**; expected result is all assertions passing.

### Task 2: Make tap-to-type input work

**Files:**
- Modify: `harmony/entry/src/main/ets/terminal/TerminalCanvas.ets`
- Modify: `harmony/entry/src/main/ets/terminal/TerminalInputBar.ets`
- Modify: `harmony/entry/src/main/ets/components/TerminalTile.ets`
- Modify: `harmony/entry/src/test/ets/test/Terminal.test.ets` if a pure key/focus policy is extracted.

**Interfaces:**
- Produces: `TerminalCanvasCallbacks.onRequestInput`, wired to show and focus the existing TextInput without changing PTY or selection ownership.

- [x] **Step 1: Add a failing test** for any extracted tap/input policy; retain the existing selected-text Ctrl+C versus ETX assertions.
- [x] **Step 2: Run the focused test** and confirm it fails for the missing input request.
- [x] **Step 3: Implement** touch-to-input focus, preserve terminal mouse clicks when mouse tracking is enabled, and keep the IME/quick-key rows hidden until requested.
- [x] **Step 4: Run focused and full Harmony tests**; expected result is all assertions passing.

### Task 3: Implement Pad tiling and maximize

**Files:**
- Create: `harmony/entry/src/main/ets/session/PadPaneLayout.ets`
- Modify: `harmony/entry/src/main/ets/pages/Index.ets`
- Modify: `harmony/entry/src/main/ets/pages/WorkspacePage.ets`
- Modify: `harmony/entry/src/main/ets/components/WorkspaceCallbacks.ets`
- Modify: `harmony/entry/src/main/ets/components/PadWorkspace.ets`
- Modify: `harmony/entry/src/main/ets/components/TerminalTile.ets`
- Create: `harmony/entry/src/test/ets/test/TerminalViewport.test.ets`
- Modify: `harmony/entry/src/test/List.test.ets`

**Interfaces:**
- Produces: `PadPaneLayout = 'vertical' | 'horizontal' | 'grid'`, `nextPadPaneLayout(current)`, and `padPaneGridDimensions(layout, sessionCount)`.
- Produces: `WorkspacePageCallbacks.onToggleMaximize(sessionId)` and `.onCyclePaneLayout()`.

- [x] **Step 1: Write failing Hypium tests** for layout cycling and one-, three-, and four-session grid dimensions.
- [x] **Step 2: Run focused tests** and confirm the new policy assertions fail.
- [x] **Step 3: Implement** explicit layout/maximized state, render all non-maximized sessions directly from the observed list, and expose the active session through the sidebar while a pane is maximized.
- [x] **Step 4: Run focused and full Harmony tests**; expected result is all assertions passing.

### Task 4: Match the Android launcher icon

**Files:**
- Create: `harmony/AppScope/resources/base/media/app_icon.png`
- Reference: `android/app/src/main/res/drawable/ic_launcher_foreground.xml`
- Reference: `android/app/src/main/res/values/ic_launcher_colors.xml`

- [x] **Step 1: Reuse the Android icon geometry and colors** in the HarmonyOS launcher resource, preserving the black background and white terminal mark.
- [x] **Step 2: Build the signed HAP** and confirm the icon resource packages without errors.

### Task 5: Verify on MatePad and deliver

**Files:**
- Verify: `harmony/entry/build/default/outputs/default/entry-default-signed.hap`
- Verify: Harmony terminal, workspace, and Pad layout source from Tasks 1–3.

- [x] **Step 1: Build** the signed debug HAP with the installed DevEco SDK.
- [x] **Step 2: Install and cold-launch** without clearing application data; capture the first workspace after all sessions connect.
- [x] **Step 3: Verify** one status row, complete CJK text, shell tap-to-type, per-pane maximize/restore, selection of a second session while maximized, and all three pane layouts.
- [x] **Step 4: Verify** the installed launcher icon matches the Android artwork.
- [x] **Step 5: Run `git diff --check`, inspect staged paths, then commit and push** the verified changes without staging local `.clang-tidy`/`.clangd` files.

### Task 6: Close refresh and resize edge cases from review

- [x] Remove stale local panes when a complete shared snapshot no longer contains their host.
- [x] Serialize per-session PTY resizing and apply the newest dimensions after an in-flight resize.
- [x] Deduplicate tmux right-side status rows that omit the session name prefix.
- [x] Add regression tests; confirm they fail before the fix and pass with the full Harmony suite.
