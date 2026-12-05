import { TerminalTask } from '../model/Models';

export type WorkspaceLayout = 'phone' | 'pad';
export type LayoutOverride = 'auto' | WorkspaceLayout;

export function returnRouteAfterSettings(layout: WorkspaceLayout): string {
  return layout === 'pad' ? 'terminal' : 'home';
}

/** Matches the Android smallest-width/current-width rule; the shortest current window side approximates smallest width. */
export function resolveWorkspaceLayout(mode: string, widthVp: number, smallestWidthVp: number): WorkspaceLayout {
  if (mode === 'phone') return 'phone';
  if (mode === 'pad') return 'pad';
  return smallestWidthVp >= 600 || widthVp >= 840 ? 'pad' : 'phone';
}

/** Uses the same 18-character tmux suffix as Android so both clients attach to the same task. */
export function tmuxSessionName(taskId: string): string {
  const normalized: string = taskId.replace(/[^A-Za-z0-9]/g, '').slice(0, 18);
  return `rdt_${normalized.length > 0 ? normalized : 'unknown'}`;
}

/** Session names produced by earlier Harmony builds used the complete sanitized task ID. */
export function legacyHarmonyTmuxSessionName(taskId: string): string {
  const normalized: string = taskId.replace(/[^A-Za-z0-9]/g, '').toLowerCase().slice(0, 36);
  return `rdt_${normalized.length > 0 ? normalized : 'unknown'}`;
}

export function shellQuote(value: string): string {
  return `'${value.replace(/'/g, "'\\''")}'`;
}

/** New tasks create a tmux session only if absent; restored tasks only attach to an existing session. */
export function buildSessionAttachCommand(task: TerminalTask, restoreOnly: boolean): string {
  const directory: string = shellQuote(task.directory.path);
  const name: string = shellQuote(tmuxSessionName(task.id));
  const legacyName: string = shellQuote(legacyHarmonyTmuxSessionName(task.id));
  const hasLegacyName: boolean = legacyName !== name;
  const shell: string = '"${SHELL:-/bin/bash}"';
  if (restoreOnly) {
    const legacyAttach: string = hasLegacyName ?
      `elif tmux has-session -t ${legacyName} 2>/dev/null; then ` +
        `tmux set-option -t ${legacyName} window-size largest >/dev/null 2>&1 || true; ` +
        `tmux set-option -t ${legacyName} mouse on && tmux attach-session -t ${legacyName}; ` : '';
    return `cd -- ${directory} && if command -v tmux >/dev/null 2>&1; then ` +
      `if tmux has-session -t ${name} 2>/dev/null; then ` +
      `tmux set-option -t ${name} window-size largest >/dev/null 2>&1 || true; ` +
      `tmux set-option -t ${name} mouse on && tmux attach-session -t ${name}; ${legacyAttach}` +
      `else printf '\\r\\n[远端 tmux 会话不存在，无法恢复；请新建会话。]\\r\\n'; fi; ` +
      `else printf '\\r\\n[未找到 tmux，无法恢复远端会话。]\\r\\n'; fi`;
  }

  const command: string = task.agent.command.trim();
  const invocation: string = command.length > 0 ? `${shell} -l -i -c ${shellQuote(command)}` : `${shell} -l -i`;
  const keepShell: string = `${invocation}; _rdt_exit=$?; ` +
    `printf '\\n[Agent exited with status %s. Shell remains open.]\\n' "$_rdt_exit"; exec ${shell} -l -i`;
  const chooseExistingSession: string = hasLegacyName ?
    `elif tmux has-session -t ${legacyName} 2>/dev/null; then _rdt_session=${legacyName}; ` : '';
  return `cd -- ${directory} && if ! command -v tmux >/dev/null 2>&1; then ` +
    `printf '\\r\\n[未找到 tmux，无法创建可恢复的远端会话。]\\r\\n'; exec ${shell} -l -i; ` +
    `else if tmux has-session -t ${name} 2>/dev/null; then _rdt_session=${name}; ${chooseExistingSession}` +
    `else tmux new-session -d -s ${name} -c ${directory} ${shellQuote(keepShell)} && _rdt_session=${name}; fi && ` +
    `{ tmux set-option -t "$_rdt_session" window-size largest >/dev/null 2>&1 || true; ` +
    `tmux set-option -t "$_rdt_session" mouse on && tmux attach-session -t "$_rdt_session"; }; fi`;
}

export function buildRemoteTerminationCommand(taskId: string): string {
  const currentName: string = shellQuote(tmuxSessionName(taskId));
  const legacyName: string = shellQuote(legacyHarmonyTmuxSessionName(taskId));
  return `tmux kill-session -t ${currentName} >/dev/null 2>&1 || true; ` +
    (legacyName === currentName ? '' : `tmux kill-session -t ${legacyName} >/dev/null 2>&1 || true`);
}

export function shouldMarkSessionUnread(route: string, activeSessionId: string, sessionId: string): boolean {
  return route !== 'terminal' || activeSessionId !== sessionId;
}
