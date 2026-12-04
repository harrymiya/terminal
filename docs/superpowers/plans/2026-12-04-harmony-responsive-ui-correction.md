# HarmonyOS Responsive UI Correction Plan

> **For agentic workers:** Implement in the current session using the already approved HarmonyOS design and execution approach.

**Goal:** Make the HarmonyOS app usable on phones and MatePad by matching the Android phone entry flow, providing a tablet navigation/sidebar plus terminal workspace, keeping settings inside a settings menu, and making every text field readable in dark mode.

**Architecture:** Keep the existing ArkTS routes and session coordinator, but replace the single global toolbar with a responsive app shell. The shell follows the existing `auto`/`phone`/`pad` setting; phone mode uses a compact Android-like home/action flow, while Pad mode uses persistent left navigation and a right-side route/workspace. Settings become an overview menu with focused category pages. A shared `TextInput` attribute modifier supplies explicit dark-theme foreground, placeholder, cursor, and surface colors.

**Tech Stack:** HarmonyOS Stage, ArkTS, ArkUI, DevEco SDK 26.0.1; minimum compatible HarmonyOS 7.0 / API 26.0.0.

**Spec:** `docs/superpowers/specs/2026-12-03-harmonyos-client-design.md` (already approved); this follow-up incorporates the user's physical MatePad review.

## Global Constraints

- Preserve the existing SSH/session coordinator and active sessions across orientation and window-size changes.
- Keep compact phone mode single-column; in Pad mode show persistent left navigation and the route content on the right.
- Do not lock the app to portrait; adapt to current window dimensions.
- Keep display/layout controls inside Settings.
- Apply explicit readable colors to all Harmony text inputs; do not rely on the system's light-theme defaults.
- In Pad mode, omit the session tab strip and visible workspace scrollbars; size terminal tiles to fill the visible canvas.
- Keep a direct terminal/workspace route in the Pad sidebar so Settings never traps the user away from the terminals.
- Keep terminal controls icon-only and hide auxiliary terminal keys by default; let the system keyboard and auxiliary keys open independently.
- Never stage `.sign/`, certificates, passwords, or local DevEco IDE files.

## Review Focus

- Pad forced to phone mode: must use the compact phone shell while retaining a single terminal view.
- Pad auto mode in landscape and portrait: shell must switch at the approved width rule without losing session state.
- Settings navigation: opening a category and returning must preserve the route and edits already made in the active settings form.
- Text entry: entered values, placeholders, password fields, caret, and disabled states must remain visible against dark cards.
- Terminal tiles: split panes must remain usable at the current window height and after resize/rotation.
- Pad workspace: 2/3-column grids use only the columns needed for the open sessions and keep all rows inside the visible canvas.
- Terminal input: quick keys remain hidden at startup, open without summoning the system keyboard, and close independently.

---

### Task 1: Responsive application shell and navigation

**Files:**
- Modify: `harmony/entry/src/main/ets/pages/Index.ets`
- Create: `harmony/entry/src/main/ets/components/AppSidebar.ets`
- Modify: `harmony/entry/src/main/ets/pages/HomePage.ets`

- [x] Replace the global horizontal route chips and layout debug row with separate phone and Pad shells selected by `effectiveLayout()`.
- [x] Add a Pad sidebar with route selection and account/settings entry; keep route content and terminal sessions in the right pane.
- [x] Add Android-like home actions for host management, Agents, history, settings, Jarvis, and meetings to the compact phone home header.
- [x] Keep the phone shell single-column and make non-home pages reachable through explicit back/home actions.
- [x] Preserve the existing route IDs, callback flows, and `SessionCoordinator` instance.

### Task 2: Settings overview and focused categories

**Files:**
- Modify: `harmony/entry/src/main/ets/pages/SettingsPage.ets`
- Modify: `harmony/entry/src/main/ets/pages/Index.ets`

- [x] Replace the always-expanded settings long page with an overview list of settings categories and one selected category at a time.
- [x] Keep sync/account, SSH key, terminal/display, auto-confirm/quota, Jarvis/model/audio, monitor/meeting, WeChat, and update controls reachable from the settings overview.
- [x] Keep the phone back action and Pad sidebar navigation consistent; move the layout override from the app shell into the terminal/display category.

### Task 3: Readable shared text-input styling

**Files:**
- Create: `harmony/entry/src/main/ets/components/DarkTextInputModifier.ets`
- Modify: every Harmony `.ets` file containing a user-editable `TextInput`.

- [x] Apply explicit light foreground, muted placeholder, accent caret, and dark input surface colors to all user-editable fields, including password fields.
- [x] Preserve each existing input type, `onChange` handler, width, keyboard behavior, and secure storage flow.

### Task 4: Pad terminal area sizing, controls, and session recovery

**Files:**
- Modify: `harmony/entry/src/main/ets/pages/WorkspacePage.ets`
- Modify: `harmony/entry/src/main/ets/components/PadWorkspace.ets`
- Modify: `harmony/entry/src/main/ets/components/TerminalTile.ets` only if layout sizing requires it.

- [x] Render session controls and tiled terminals only in the right Pad work area; distribute rows across the available height and omit the Pad tab strip and outer scrollbar.
- [x] Move keyboard, auxiliary-key, paste, and selection actions into compact terminal title bars; keep the input and auxiliary-key panels hidden until requested.
- [x] Use Harmony Canvas' supported `vp monospace` font declaration so rendered glyphs match terminal-cell spacing.
- [x] Use smaller phone/Pad terminal glyphs and tighter line height so more terminal rows are visible per window.
- [x] Match Android's `rdt_<first 18 ID characters>` tmux name and accept earlier Harmony names as restore fallbacks.
- [x] Connect session routes directly over SSH in LAN-first order and retry the external SSH endpoint after endpoint-level DNS/connect/handshake failures, avoiding the preflight TCP probe in session restoration.
- [x] Confirm landscape rotation remains enabled by the Stage ability configuration and does not reconstruct sessions.
- [x] Build and install the signed debug HAP on the connected MatePad; inspect the Pad layout and compact titlebar actions on device.
- [x] Diagnose and fix local-only SSH credential lookup, redundant local password decrypts, preflight route-probe stalls, and Android/Harmony tmux-name mismatch.
- [x] Preserve encrypted passwords when sync reconciliation remaps a host to its canonical ID.
- [ ] Confirm a real SSH attach renders the restored remote terminal after the Pad completes its connection to the host. The latest screenshot was still in `正在连接 SSH · 局域网…`; Windows can reach both configured SSH endpoints, while the MatePad can ping the LAN host.
- [ ] Commit and push only the UI source, SSH fix, and plan changes; leave generated IDE files and local signing material untracked/ignored.
