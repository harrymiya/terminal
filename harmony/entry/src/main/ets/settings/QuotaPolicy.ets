import { AgentPreset, QuotaWindow } from '../model/Models';
import { TerminalSessionState } from '../session/TerminalSessionState';

interface JsonCodexWindow { usedPercent?: number; windowDurationMins?: number; resetsAt?: number; }
interface JsonCodexLimits { primary?: JsonCodexWindow; secondary?: JsonCodexWindow; }
interface JsonCodexResult { rateLimits?: JsonCodexLimits; }
interface JsonCodexEnvelope { result?: JsonCodexResult; }
interface JsonClaudeEnvelope { is_error?: boolean; result?: string; }
interface JsonAntigravityBucket { id?: string; remaining_fraction?: number; reset_time?: string; }
interface JsonAntigravityGroup { name?: string; buckets?: JsonAntigravityBucket[]; }
interface JsonAntigravityData { groups?: JsonAntigravityGroup[]; }
interface JsonAntigravityCommand { data?: JsonAntigravityData; }
interface JsonAntigravityEnvelope { command?: JsonAntigravityCommand; }

export interface CodexQuotaLevels {
  fiveHour?: number;
  weekly?: number;
}

/** Prefer the matching host and stable agent id so developer quota matches its terminal tile. */
export function agentQuotaSession(sessions: TerminalSessionState[], agent: AgentPreset,
  hostId: string): TerminalSessionState | undefined {
  return sessions.find((session: TerminalSessionState): boolean =>
    session.task.agent.id === agent.id && session.task.host.id === hostId) ??
    sessions.find((session: TerminalSessionState): boolean => session.task.agent.id === agent.id) ??
    sessions.find((session: TerminalSessionState): boolean =>
      session.task.agent.command === agent.command && session.task.host.id === hostId) ??
    sessions.find((session: TerminalSessionState): boolean => session.task.agent.command === agent.command);
}

export function codexQuotaSession(sessions: TerminalSessionState[], agent: AgentPreset,
  hostId: string): TerminalSessionState | undefined {
  const codexSessions: TerminalSessionState[] = sessions.filter((session: TerminalSessionState): boolean =>
    quotaKind(session.task.agent.command) === 'codex');
  return agentQuotaSession(codexSessions, agent, hostId);
}

export function codexQuotaLevels(windows: QuotaWindow[]): CodexQuotaLevels {
  const fiveHour: QuotaWindow | undefined = windows.find((item: QuotaWindow): boolean => item.minutes <= 300);
  const weekly: QuotaWindow | undefined = windows.find((item: QuotaWindow): boolean => item.minutes >= 10000);
  const levels: CodexQuotaLevels = {};
  if (fiveHour !== undefined) levels.fiveHour = Math.max(0, Math.min(100, Math.round(fiveHour.remainingPercent)));
  if (weekly !== undefined) levels.weekly = Math.max(0, Math.min(100, Math.round(weekly.remainingPercent)));
  return levels;
}

export function quotaBatteryFillWidth(percent: number, trackWidth: number): number {
  if (!Number.isFinite(percent) || !Number.isFinite(trackWidth) || trackWidth <= 0) return 0;
  return Math.round(trackWidth * Math.max(0, Math.min(100, percent)) / 100);
}

function validWindow(minutes: number, remainingPercent: number, resetsAt?: number): QuotaWindow | undefined {
  if (!Number.isFinite(minutes) || minutes <= 0 || !Number.isFinite(remainingPercent)) return undefined;
  const window: QuotaWindow = { minutes, remainingPercent: Math.max(0, Math.min(100, Math.round(remainingPercent))) };
  if (resetsAt !== undefined && Number.isFinite(resetsAt) && resetsAt > 0) window.resetsAt = resetsAt;
  return window;
}

export function agentQuotaExecutable(command: string): string | undefined {
  const first: RegExpMatchArray | null = command.match(/^\s*(?:"([^"]+)"|'([^']+)'|([^\s"']+))/);
  const executable: string = first?.[1] ?? first?.[2] ?? first?.[3] ?? '';
  if (executable.length === 0) return undefined;
  const name: string = executable.substring(executable.lastIndexOf('/') + 1);
  return ['codex', 'codex2', 'codx', 'claude', 'claude-code', 'agy', 'agy2'].includes(name) ? executable : undefined;
}

export function quotaKind(command: string): 'codex' | 'claude' | 'antigravity' | undefined {
  const executable: string | undefined = agentQuotaExecutable(command);
  if (executable === undefined) return undefined;
  const name: string = executable.substring(executable.lastIndexOf('/') + 1);
  if (['codex', 'codex2', 'codx'].includes(name)) return 'codex';
  if (['claude', 'claude-code'].includes(name)) return 'claude';
  return 'antigravity';
}

export function codexQuotaSummary(command: string, windows: QuotaWindow[], connected: boolean,
  loading: boolean): string | undefined {
  if (quotaKind(command) !== 'codex') return undefined;
  const levels: CodexQuotaLevels = codexQuotaLevels(windows);
  if (levels.fiveHour !== undefined || levels.weekly !== undefined) {
    return `5 小时 ${levels.fiveHour === undefined ? '—' : `${levels.fiveHour}%`} · 周 ${levels.weekly === undefined ? '—' : `${levels.weekly}%`}`;
  }
  if (!connected) return '配额：连接后读取';
  if (loading) return '配额：读取中…';
  return '配额暂不可用';
}

export function parseCodexQuota(output: string): QuotaWindow[] | undefined {
  try {
    const root: JsonCodexEnvelope = JSON.parse(output) as JsonCodexEnvelope;
    const limits: JsonCodexLimits | undefined = root.result?.rateLimits;
    if (limits === undefined) return undefined;
    const windows: QuotaWindow[] = [];
    for (const name of ['primary', 'secondary']) {
      const window: JsonCodexWindow | undefined = name === 'primary' ? limits.primary : limits.secondary;
      if (window?.usedPercent === undefined || window.windowDurationMins === undefined) continue;
      const parsed: QuotaWindow | undefined = validWindow(window.windowDurationMins, 100 - window.usedPercent, window.resetsAt);
      if (parsed !== undefined) windows.push(parsed);
    }
    return windows.length > 0 ? windows.sort((a, b) => a.minutes - b.minutes) : undefined;
  } catch (_) {
    return undefined;
  }
}

export function parseClaudeQuota(output: string): QuotaWindow[] | undefined {
  try {
    const start: number = output.indexOf('{');
    if (start < 0) return undefined;
    const root: JsonClaudeEnvelope = JSON.parse(output.substring(start)) as JsonClaudeEnvelope;
    if (root.is_error === true || root.result === undefined || root.result.trim().length === 0) return undefined;
    const result: Map<number, QuotaWindow> = new Map<number, QuotaWindow>();
    let activeWindow: number | undefined = undefined;
    for (const line of root.result.replace(/\u001B\[[;\d]*m/g, '').split(/\r?\n/)) {
      const normalized: string = line.toLowerCase();
      if (normalized.includes('week')) activeWindow = 10080;
      else if (normalized.includes('session') || normalized.includes('5-hour') || normalized.includes('5 hour')) activeWindow = 300;
      const match: RegExpMatchArray | null = line.match(/(\d{1,3}(?:\.\d+)?)\s*%/);
      if (match === null) continue;
      const percentage: number = Number.parseFloat(match[1]);
      const remaining: number = normalized.includes('used') ? 100 - percentage :
        (normalized.includes('remaining') || normalized.includes('left') ? percentage : Number.NaN);
      const minutes: number | undefined = activeWindow ?? (normalized.includes('week') ? 10080 :
        (normalized.includes('session') || normalized.includes('5-hour') || normalized.includes('5 hour') ? 300 : undefined));
      if (minutes === undefined || !Number.isFinite(remaining)) continue;
      const parsed: QuotaWindow | undefined = validWindow(minutes, remaining);
      if (parsed !== undefined) result.set(minutes, parsed);
    }
    return result.size > 0 ? Array.from(result.values()).sort((a, b) => a.minutes - b.minutes) : undefined;
  } catch (_) {
    return undefined;
  }
}

export function parseAntigravityQuota(output: string): QuotaWindow[] | undefined {
  try {
    const start: number = output.indexOf('{');
    if (start < 0) return undefined;
    const root: JsonAntigravityEnvelope = JSON.parse(output.substring(start)) as JsonAntigravityEnvelope;
    const groups: JsonAntigravityGroup[] | undefined = root.command?.data?.groups;
    if (groups === undefined) return undefined;
    const windows: Map<number, QuotaWindow> = new Map<number, QuotaWindow>();
    for (const group of groups) {
      const isGemini: boolean = (group.name ?? '').trim().toLowerCase() === 'gemini models';
      for (const bucket of group.buckets ?? []) {
        const id: string = (bucket.id ?? '').toLowerCase();
        if (!id.includes('gemini') || bucket.remaining_fraction === undefined) continue;
        const minutes: number | undefined = id.includes('weekly') || id.includes('7d') ? 10080 :
          (id.includes('5h') || id.includes('session') ? 300 : undefined);
        if (minutes === undefined || (minutes === 10080 && !isGemini)) continue;
        const resetDate: number = bucket.reset_time === undefined ? Number.NaN : Date.parse(bucket.reset_time);
        const resetsAt: number | undefined = Number.isFinite(resetDate) ? Math.floor(resetDate / 1000) : undefined;
        const parsed: QuotaWindow | undefined = validWindow(minutes, bucket.remaining_fraction * 100, resetsAt);
        if (parsed !== undefined) windows.set(minutes, parsed);
      }
    }
    return windows.size > 0 ? Array.from(windows.values()).sort((a, b) => a.minutes - b.minutes) : undefined;
  } catch (_) {
    return undefined;
  }
}

export function parseQuotaOutput(kind: 'codex' | 'claude' | 'antigravity', output: string): QuotaWindow[] | undefined {
  if (kind === 'codex') return parseCodexQuota(output);
  if (kind === 'claude') return parseClaudeQuota(output);
  return parseAntigravityQuota(output);
}
