import { JarvisRuntimeConfig } from './JarvisConfig';
import { JarvisConversationTurn, MemoryManager } from './MemoryManager';
import { JarvisToolRegistry } from './mcp/JarvisToolRegistry';
import { ToolArguments, ToolOpResult } from './mcp/McpTool';

export interface JarvisReply {
  text: string;
  toolsExecuted: string[];
  modelError: string;
}

export type JarvisModelCompleter = (prompt: string, config: JarvisRuntimeConfig) => Promise<string>;

export interface ParsedToolCall {
  tool: string;
  arguments: ToolArguments;
}

export interface ParsedTurn {
  kind: string;
  text: string;
  calls: ParsedToolCall[];
}

interface ModelTurnWire {
  kind?: string;
  text?: string;
  reply?: string;
  tool?: string;
  name?: string;
  arguments?: ToolArguments;
  calls?: ToolCallWire[];
}

interface ToolCallWire {
  tool?: string;
  name?: string;
  arguments?: ToolArguments;
}

/** Executes the Android Jarvis JSON tool-call protocol with bounded follow-up turns. */
export class JarvisAgent {
  private readonly tools: JarvisToolRegistry;
  private readonly memory: MemoryManager;

  constructor(tools: JarvisToolRegistry, memory: MemoryManager) {
    this.tools = tools;
    this.memory = memory;
  }

  async respond(request: string, config: JarvisRuntimeConfig, appState: string,
    complete: JarvisModelCompleter): Promise<JarvisReply> {
    const promptText: string = request.trim().slice(0, 2400);
    if (promptText.length === 0) return { text: '请先输入你要处理的事情。', toolsExecuted: [], modelError: '' };
    await this.memory.recordConversation('user', promptText);
    const memoryContext: string = await this.memory.recall(promptText);
    const conversation: JarvisConversationTurn[] = await this.memory.getConversation();
    const context: string = conversation.slice(0, -1).map((turn: JarvisConversationTurn): string =>
      `${turn.role === 'user' ? '用户' : turn.role === 'tool' ? `工具 ${turn.toolName}` : 'Jarvis'}：${turn.content}`)
      .join('\n').slice(-6000);
    const executed: string[] = [];
    const toolReports: string[] = [];
    const dedupe: Set<string> = new Set<string>();
    let responseText: string = '';
    let isFollowUp: boolean = false;

    for (let round: number = 0; round < 4; round++) {
      const prompt: string = this.buildPrompt(promptText, appState, memoryContext, context, toolReports, isFollowUp);
      let raw: string;
      try {
        raw = await complete(prompt, config);
      } catch (error) {
        const detail: string = error instanceof Error ? error.message : String(error);
        const fallbackText: string = executed.length === 0 ?
          '当前模型服务无法连接，未执行任何工具操作。请检查模型 API 或已选 SSH 会话。' :
          `模型后续总结不可用。${toolReports.join('；').slice(0, 1000)}`;
        await this.memory.recordConversation('assistant', fallbackText);
        return { text: fallbackText, toolsExecuted: executed, modelError: detail };
      }
      const turn: ParsedTurn = parseModelTurn(raw);
      if (turn.calls.length === 0) {
        responseText = speechText(turn.text || raw);
        break;
      }
      let invoked: number = 0;
      for (const call of turn.calls.slice(0, 8)) {
        const signature: string = `${call.tool}:${JSON.stringify(call.arguments)}`;
        if (dedupe.has(signature)) continue;
        dedupe.add(signature);
        const result: ToolOpResult = await this.tools.executeTool(call.tool, call.arguments);
        executed.push(call.tool);
        toolReports.push(`${call.tool}: ${result.ok ? '成功' : '失败'} — ${result.detail.slice(0, 1200)}`);
        await this.memory.recordConversation('tool', result.detail, call.tool);
        invoked++;
      }
      if (invoked === 0) {
        responseText = '本轮没有新的安全操作可以执行。';
        break;
      }
      isFollowUp = true;
      responseText = toolReports.map((report: string): string => report).join('\n').slice(0, 1800);
    }

    if (responseText.length === 0) responseText = '操作已处理。';
    await this.memory.recordConversation('assistant', responseText);
    return { text: responseText, toolsExecuted: executed, modelError: '' };
  }

  private buildPrompt(request: string, appState: string, memory: string, conversation: string,
    toolReports: string[], followUp: boolean): string {
    const rules: string = [
      '你是 Remote Dev Terminal 的 Jarvis 助手。只依据下列已提供状态，不伪造成功结果。',
      '需要 App 操作时只返回 JSON：{"kind":"tool_calls","calls":[{"tool":"工具名","arguments":{}}]}。',
      '直接回答时只返回 JSON：{"kind":"reply","text":"简短口语答复"}。每轮最多调用 8 个工具。',
      '涉及远程命令、终端输入/关闭、账号设置或数据更改的操作由应用弹窗取得用户确认。',
      '选择目标时优先使用 host_id、workspace_path 和 agent_command，不能把不同主机上的同名工作区混为一谈。',
      '工具结果失败时根据错误纠正一次；信息不足再向用户询问。'
    ].join('\n');
    const parts: string[] = [rules, `工具定义：${this.tools.buildModelManual()}`];
    if (appState.length > 0) parts.push(`当前 App 状态：${appState.slice(0, 5000)}`);
    if (memory.length > 0) parts.push(`账户长记忆：${memory.slice(0, 3600)}`);
    if (conversation.length > 0) parts.push(`最近对话：\n${conversation}`);
    if (toolReports.length > 0) parts.push(`上一轮工具结果：\n${toolReports.slice(-8).join('\n')}`);
    parts.push(followUp ? '根据工具结果完成用户请求；若还需工具可继续调用，但不要重复已经执行的同一参数调用。' : '处理用户最新请求。');
    parts.push(`用户请求：${request}`);
    return parts.join('\n\n');
  }
}

export function parseModelTurn(raw: string): ParsedTurn {
  const source: string = extractJsonObject(raw.trim());
  if (source.length === 0) return { kind: 'reply', text: raw.trim(), calls: [] };
  try {
    const wire = JSON.parse(source) as ModelTurnWire;
    const calls: ParsedToolCall[] = [];
    if (Array.isArray(wire.calls)) {
      for (const item of wire.calls) {
        const name: string = item.tool ?? item.name ?? '';
        if (name.length > 0) calls.push({ tool: name, arguments: item.arguments ?? emptyArgs() });
      }
    } else {
      const name: string = wire.tool ?? wire.name ?? '';
      if (name.length > 0) calls.push({ tool: name, arguments: wire.arguments ?? emptyArgs() });
    }
    if (calls.length > 0) return { kind: 'tool_calls', text: '', calls };
    return { kind: 'reply', text: wire.text ?? wire.reply ?? raw.trim(), calls: [] };
  } catch (_) {
    return { kind: 'reply', text: raw.trim(), calls: [] };
  }
}

function emptyArgs(): ToolArguments {
  return JSON.parse('{}') as ToolArguments;
}

function extractJsonObject(raw: string): string {
  const clean: string = raw.replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '').trim();
  const start: number = clean.indexOf('{');
  if (start < 0) return '';
  let depth: number = 0;
  let inString: boolean = false;
  let escaped: boolean = false;
  for (let index: number = start; index < clean.length; index++) {
    const character: string = clean[index];
    if (escaped) { escaped = false; continue; }
    if (character === '\\' && inString) { escaped = true; continue; }
    if (character === '"') { inString = !inString; continue; }
    if (inString) continue;
    if (character === '{') depth++;
    else if (character === '}') {
      depth--;
      if (depth === 0) return clean.slice(start, index + 1);
    }
  }
  return '';
}

function speechText(value: string): string {
  return value.replace(/```[\s\S]*?```/g, '相关代码已准备好。')
    .replace(/`([^`]+)`/g, '$1').replace(/[#*_~>]+/g, '').replace(/\s+/g, ' ').trim().slice(0, 900);
}
