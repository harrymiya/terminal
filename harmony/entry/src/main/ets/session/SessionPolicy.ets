import { TerminalTask } from '../model/Models';

export type WorkspaceLayout = 'phone' | 'pad';
export type LayoutOverride = 'auto' | WorkspaceLayout;

/** Matches the Android smallest-width/current-width rule; the shortest current window side approximates smallest width. */
export function resolveWorkspaceLayout(mode: string, widthVp: number, smallestWidthVp: number): WorkspaceLayout {
  if (mode === 'phone') return 'phone';
  if (mode === 'pad') return 'pad';
  return smallestWidthVp >= 600 || widthVp >= 840 ? 'pad' : 'phone';
}

/** Keeps the stable task ID while removing characters that could alter a remote shell target. */
export function tmuxSessionName(taskId: string): string {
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
  const shell: string = '"${SHELL:-/bin/bash}"';
  if (restoreOnly) {
    return `cd -- ${directory} && if command -v tmux >/dev/null 2>&1 && tmux has-session -t ${name} 2>/dev/null; then ` +
      `tmux set-option -t ${name} mouse on && tmux attach-session -t ${name}; ` +
      `else printf '\\r\\n[远端 tmux 会话不存在，无法恢复；请新建会话。]\\r\\n'; fi\n`;
  }

  const command: string = task.agent.command.trim();
  const invocation: string = command.length > 0 ? `${shell} -l -i -c ${shellQuote(command)}` : `${shell} -l -i`;
  const keepShell: string = `${invocation}; _rdt_exit=$?; ` +
    `printf '\\n[Agent exited with status %s. Shell remains open.]\\n' "$_rdt_exit"; exec ${shell} -l -i`;
  return `cd -- ${directory} && if ! command -v tmux >/dev/null 2>&1; then ` +
    `printf '\\r\\n[未找到 tmux，无法创建可恢复的远端会话。]\\r\\n'; exec ${shell} -l -i; ` +
    `else (tmux has-session -t ${name} 2>/dev/null || ` +
    `tmux new-session -d -s ${name} -c ${directory} ${shellQuote(keepShell)}) && ` +
    `tmux set-option -t ${name} mouse on && tmux attach-session -t ${name}; fi\n`;
}

export function buildRemoteTerminationCommand(taskId: string): string {
  return `tmux kill-session -t ${shellQuote(tmuxSessionName(taskId))} >/dev/null 2>&1 || true`;
}

export function shouldMarkSessionUnread(route: string, activeSessionId: string, sessionId: string): boolean {
  return route !== 'terminal' || activeSessionId !== sessionId;
}
