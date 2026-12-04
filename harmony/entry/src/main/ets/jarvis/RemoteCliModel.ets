import { TerminalTask } from '../model/Models';
import { SessionCoordinator } from '../session/SessionCoordinator';
import { JarvisRuntimeConfig } from './JarvisConfig';
import { resolveJarvisTarget } from './JarvisPolicy';

/** Runs supported model CLIs through an already trusted, explicitly selected SSH session. */
export class RemoteCliModel {
  private readonly sessions: SessionCoordinator;

  constructor(sessions: SessionCoordinator) {
    this.sessions = sessions;
  }

  async complete(config: JarvisRuntimeConfig, prompt: string): Promise<string> {
    const target: TerminalTask | undefined = resolveJarvisTarget(
      this.sessions.sessions.map((state): TerminalTask => state.task),
      config.targetHostId,
      config.targetAgentCommand,
      config.targetWorkspacePath
    );
    if (target === undefined) {
      throw new Error('远端模型目标不唯一或尚未连接。请设置目标主机、Agent 和工作区，并先打开该 SSH 会话。');
    }
    const executable: string = allowedCli(target.agent.command);
    if (executable.length === 0) throw new Error('当前 Agent 不是支持的远端模型 CLI（Codex、Claude 或 OpenCode）。');
    const command: string = buildRemoteCliCommand(executable, config.model, config.effort, prompt);
    const result = await this.sessions.execInSession(target.id, command, 120000);
    if (result.timedOut) throw new Error('远端模型 CLI 响应超时。');
    if (result.exitCode !== 0) {
      throw new Error((result.stderr.trim() || result.stdout.trim() || `远端模型 CLI 退出码 ${result.exitCode}`).slice(0, 800));
    }
    const answer: string = extractCliText(result.stdout);
    if (answer.length === 0) throw new Error('远端模型 CLI 没有返回内容。');
    return answer;
  }
}

function allowedCli(agentCommand: string): string {
  const first: string = agentCommand.trim().split(/\s+/)[0] ?? '';
  const baseName: string = first.split('/').pop()?.toLowerCase() ?? '';
  return baseName === 'codex' || baseName === 'claude' || baseName === 'opencode' ? first : '';
}

export function buildRemoteCliCommand(executable: string, model: string, effort: string, prompt: string): string {
  const cli: string = shellQuote(executable);
  const quotedPrompt: string = shellQuote(prompt);
  const requestedModel: string = model.trim().slice(0, 100);
  const safeEffort: string = normalizeEffort(effort);
  if (executable.toLowerCase().endsWith('/claude') || executable.toLowerCase() === 'claude') {
    const modelArg: string = requestedModel.length > 0 ? ` --model ${shellQuote(requestedModel)}` : '';
    return `${cli}${modelArg} -p ${quotedPrompt} --output-format json`;
  }
  if (executable.toLowerCase().endsWith('/opencode') || executable.toLowerCase() === 'opencode') {
    const modelArg: string = requestedModel.length > 0 ? ` --model ${shellQuote(requestedModel)}` : '';
    return `${cli} run${modelArg} ${quotedPrompt}`;
  }
  const safeModel: string = isExternalModelName(requestedModel) ? '' : requestedModel;
  const modelArg: string = safeModel.length > 0 ? ` -m ${shellQuote(safeModel)}` : '';
  const effortArg: string = safeEffort.length > 0 ? ` -c ${shellQuote(`model_reasoning_effort=${safeEffort}`)}` : '';
  return `${cli} exec${modelArg}${effortArg} --sandbox read-only --skip-git-repo-check --json ${quotedPrompt}`;
}

function isExternalModelName(model: string): boolean {
  const normalized: string = model.toLowerCase();
  return normalized.startsWith('gemini') || normalized.startsWith('claude') ||
    normalized.startsWith('orchestrator') || normalized.startsWith('gpt-oss');
}

function normalizeEffort(value: string): string {
  const normalized: string = value.trim().toLowerCase();
  return ['low', 'medium', 'high', 'xhigh', 'max'].includes(normalized) ? normalized : '';
}

function shellQuote(value: string): string {
  return `'${value.replace(/'/g, `'\\''`)}'`;
}

function extractCliText(stdout: string): string {
  const lines: string[] = stdout.split(/\r?\n/).filter((line: string): boolean => line.trim().length > 0);
  const extracted: string[] = [];
  for (const line of lines) {
    try {
      const item = JSON.parse(line) as CliEvent;
      if (item.type === 'item.completed' && item.item?.type === 'agent_message' && item.item.text !== undefined) {
        extracted.push(item.item.text);
      } else if (item.type === 'result' && item.result !== undefined) {
        extracted.push(item.result);
      } else if (item.response !== undefined) {
        extracted.push(item.response);
      } else if (item.type === 'assistant' && item.message?.content !== undefined) {
        extracted.push(item.message.content);
      }
    } catch (_) {
      if (lines.length === 1) return line.trim().slice(0, 12000);
    }
  }
  return (extracted.length > 0 ? extracted[extracted.length - 1] : stdout).trim().slice(0, 12000);
}

interface CliEvent {
  type?: string;
  item?: CliEventItem;
  result?: string;
  response?: string;
  message?: CliEventMessage;
}

interface CliEventItem { type?: string; text?: string; }
interface CliEventMessage { content?: string; }
