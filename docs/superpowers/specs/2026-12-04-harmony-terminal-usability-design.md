# HarmonyOS Terminal Usability Design

## Intent

Make the restored SSH/tmux workspace usable on the MatePad: each terminal must render its live screen once, fit CJK text to terminal cells, accept touch-to-type input, and support predictable pane layouts and maximizing.

## Approaches

1. **Repair the existing ArkUI Canvas terminal and shared session state — selected.** Keep the current VT buffer and Canvas, coalesce transient size changes, render wide glyphs using measured cell metrics, request the existing TextInput IME when a terminal is tapped, and wire pane controls to explicit layout/maximize state. This preserves the running SSH/tmux model and the current native rendering stack.
2. **Replace the Canvas with a web terminal.** Rejected because it adds a second rendering/input stack and complicates native clipboard, touch selection, and PTY sizing.
3. **Keep the current controls and only change their labels/icons.** Rejected because the fullscreen and layout controls currently do not perform the requested actions.

## Goals and constraints

- Show one current tmux status row per pane after a cold start, resize, and route remount, including status-right fragments that omit the session prefix; serialize PTY resizes and discard stale copies.
- Use a cell width that can contain double-width CJK glyphs and keep the terminal canvas fitted to the visible pane.
- Tapping a terminal requests the on-demand system keyboard and focuses the terminal input field; ordinary input reaches that session's PTY, while existing safe Ctrl+C behavior remains intact.
- Pad layout control cycles vertical, horizontal, and grid tiling. A pane can be maximized and restored, and the user can select another session from the persistent sidebar while maximized.
- Keep all panes inside the visible workspace canvas with terminal scrollbars disabled. Keep the shared session coordinator and connection state independent of view recreation; do not clear local app data during validation.
- Provide a Pad refresh control that requests a current shared-session snapshot, reconciles additions and removals (including hosts removed remotely), and leaves the chosen pane layout intact. Show sync progress and completion in the workspace.
- Reflect submitted terminal input immediately in the local session canvas and show a short send result. Restoring a session must not submit a stray blank line; PTY startup owns the command terminator.
- Match the HarmonyOS launcher icon to Android's adaptive icon using the existing Android foreground glyph and black background as the visual source.

## Acceptance

- On the MatePad, cold launch restores all saved SSH/tmux sessions with connected status and usable terminal contents.
- A route switch away and back does not add duplicate green tmux status rows.
- CJK text in the terminal and tmux status line is legible without clipping or overlap.
- Tapping a shell pane opens the input path; entering and submitting a harmless command reaches that shell.
- The Pad toolbar cycles vertical → horizontal → grid → vertical. The pane title control maximizes/restores a pane, and the toolbar can maximize the currently selected session after choosing another sidebar entry.
- Refreshing the Pad makes its visible panes match the shared snapshot count and removes panes for deleted hosts. The current vertical, horizontal, or grid layout remains selected.
- A submitted command appears in the local Pad terminal, and restoring/reopening an existing session does not submit a blank command.
- Each layout fits the visible workspace and shows no terminal-owned scrollbar.
- The generated HAP and installed launcher show the same icon artwork as the Android app.
