import { TerminalTask } from '../model/Models';
import { ToolArguments } from './mcp/McpTool';

const MODEL_PATH: string = '/chat/completions';
const CONFIRMATION_REQUIRED: Set<string> = new Set<string>([
  'run_terminal_command', 'run_in_workspace', 'dispatch_task', 'open_terminal', 'close_terminal', 'confirm_terminal',
  'send_terminal_text', 'send_terminal_keys', 'set_auto_confirm', 'trigger_sync',
  'add_workspace', 'delete_workspace', 'chat_with_agent', 'send_wechat_message', 'update_settings',
  'start_watching_task', 'stop_watching_task'
]);

/** Converts an HTTPS OpenAI-compatible base URL to its chat-completions endpoint. */
export function normalizeModelEndpoint(rawUrl: string): string | undefined {
  const value: string = rawUrl.trim();
  const match: RegExpMatchArray | null = value.match(/^https:\/\/([^/?#:@\s]+)(?::([0-9]{1,5}))?(\/[^?#]*)?$/i);
  if (match === null) return undefined;
  const port: number = match[2] === undefined ? 443 : Number(match[2]);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return undefined;
  const authority: string = match[1].toLowerCase() + (match[2] === undefined ? '' : `:${port}`);
  const path: string = (match[3] ?? '').replace(/\/+$/, '');
  return `https://${authority}${path.endsWith(MODEL_PATH) ? path : `${path}${MODEL_PATH}`}`;
}

/** Resolve the configured remote CLI target without guessing across hosts or same-name workspaces. */
export function resolveJarvisTarget(
  tasks: TerminalTask[],
  hostId: string,
  agentCommand: string,
  workspacePath: string = '',
  sessionId: string = ''
): TerminalTask | undefined {
  const matches: TerminalTask[] = tasks.filter((task: TerminalTask): boolean =>
    (hostId.length === 0 || task.host.id === hostId) &&
    (agentCommand.length === 0 || task.agent.command === agentCommand) &&
    (workspacePath.length === 0 || task.directory.path === workspacePath));
  if (sessionId.length > 0) {
    return matches.find((task: TerminalTask): boolean => task.id === sessionId);
  }
  return matches.length === 1 ? matches[0] : undefined;
}

/** Mutating, outbound, or terminal-input tools require a visible user approval. */
export function requiresJarvisConfirmation(toolName: string, args?: ToolArguments): boolean {
  if (CONFIRMATION_REQUIRED.has(toolName)) return true;
  const action: string = argumentString(args, 'action').toLowerCase();
  if (toolName === 'manage_app_update') return action === 'download' || action === 'stop' || action === 'open_market';
  if (toolName === 'manage_host' || toolName === 'manage_agent' || toolName === 'manage_workspace') {
    return action !== 'list' && action !== 'probe' && action !== 'list_remote';
  }
  if (toolName === 'manage_remote_files') return action === 'download' || action === 'share';
  if (toolName === 'manage_logs') return action === 'restore';
  if (toolName === 'manage_memory') return action === 'save' || action === 'forget';
  if (toolName === 'manage_session_window') return action === 'approve_host_key';
  return false;
}

function argumentString(args: ToolArguments | undefined, key: string): string {
  if (args === undefined) return '';
  const value: Object | undefined = args[key];
  return typeof value === 'string' ? value : '';
}
