import { QuotaWindow } from '../model/Models';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { sessionCoordinator } from '../session/SessionCoordinatorRuntime';
import { agentQuotaExecutable, parseQuotaOutput, quotaKind } from './QuotaPolicy';
import { shellQuote } from '../session/SessionPolicy';

const MAX_PARALLEL_READS: number = 4;
const CACHE_LIFETIME_MULTIPLIER: number = 10;

interface QuotaProbeTarget {
  session: TerminalSessionState;
  key: string;
}

interface CodexQuotaEnvelope { result: Object; }

/** Reads quotas over the already trusted SSH session and limits concurrent remote probes. */
export class QuotaReader {
  private readonly attemptedAt: Map<string, number> = new Map<string, number>();
  private readonly successfulAt: Map<string, number> = new Map<string, number>();
  private readonly inFlight: Set<string> = new Set<string>();
  private readonly cached: Map<string, QuotaWindow[]> = new Map<string, QuotaWindow[]>();

  async read(session: TerminalSessionState): Promise<QuotaWindow[] | undefined> {
    if (session.connectionState !== 'connected') return undefined;
    const executable: string | undefined = agentQuotaExecutable(session.task.agent.command);
    const kind = quotaKind(session.task.agent.command);
    if (executable === undefined || kind === undefined) return undefined;
    const output = await sessionCoordinator.execInSession(session.task.id, this.remoteCommand(kind, executable), 30000);
    if (output.timedOut || output.exitCode !== 0) {
      console.warn(`Quota probe failed: kind=${kind}, timedOut=${output.timedOut}, exitCode=${output.exitCode}, stdoutChars=${output.stdout.length}, stderrChars=${output.stderr.length}`);
      return undefined;
    }
    if (kind === 'codex') {
      const lines: string[] = output.stdout.split(/\r?\n/);
      for (const line of lines) {
        const start: number = line.indexOf('{');
        if (start < 0) continue;
        try {
          const message = JSON.parse(line.substring(start)) as CodexRpcMessage;
          if (message.id === 2) {
            if (message.result === undefined) {
              console.warn(`Codex quota RPC returned without a result; responseFields=${Object.keys(message).join(',')}`);
              continue;
            }
            const envelope: CodexQuotaEnvelope = { result: message.result };
            const parsed = parseQuotaOutput(kind, JSON.stringify(envelope));
            if (parsed !== undefined) return parsed;
            console.warn(`Codex quota response did not contain supported windows; resultFields=${Object.keys(message.result).join(',')}`);
          }
        } catch (_) {
          continue;
        }
      }
      const responseIds: RegExpMatchArray | null = output.stdout.match(/"id"\s*:\s*(?:"[^"]+"|\d+)/g);
      const stderrLower: string = output.stderr.toLowerCase();
      const stderrHint: string = stderrLower.includes('not found') ? 'command-not-found' :
        (stderrLower.includes('auth') || stderrLower.includes('login') ? 'authentication' :
        (stderrLower.includes('error') ? 'remote-error' : (output.stderr.length > 0 ? 'other' : 'none')));
      console.warn(`Codex quota response was not found; stdoutChars=${output.stdout.length}, responseIds=${responseIds?.join(',') ?? 'none'}, stderrHint=${stderrHint}`);
      return undefined;
    }
    return parseQuotaOutput(kind, output.stdout);
  }

  async poll(sessions: TerminalSessionState[], intervalSeconds: number): Promise<void> {
    const interval: number = Math.min(300, Math.max(15, Math.round(intervalSeconds))) * 1000;
    const now: number = Date.now();
    const eligible: QuotaProbeTarget[] = [];
    for (const session of sessions) {
      if (session.connectionState !== 'connected' || quotaKind(session.task.agent.command) === undefined) continue;
      const command: string = agentQuotaExecutable(session.task.agent.command) ?? '';
      const key: string = `${session.task.host.id}:${session.task.host.username}:${command}`;
      const last: number | undefined = this.attemptedAt.get(key);
      if (this.inFlight.has(key) || (last !== undefined && now - last < interval)) continue;
      eligible.push({ session, key });
    }
    eligible.sort((left, right): number => (this.attemptedAt.get(left.key) ?? 0) - (this.attemptedAt.get(right.key) ?? 0));
    let started: number = 0;
    for (const target of eligible) {
      if (started >= MAX_PARALLEL_READS) break;
      started++;
      this.inFlight.add(target.key);
      this.attemptedAt.set(target.key, now);
      target.session.quotaLoading = true;
      target.session.notifyChanged();
      void this.read(target.session).then((windows): void => {
        if (windows !== undefined) {
          this.cached.set(target.key, windows);
          this.successfulAt.set(target.key, Date.now());
        }
        const cached: QuotaWindow[] | undefined = this.cached.get(target.key);
        const successful: number | undefined = this.successfulAt.get(target.key);
        if (cached !== undefined && successful !== undefined && Date.now() - successful < interval * CACHE_LIFETIME_MULTIPLIER) {
          target.session.quotaWindows = cached;
        } else {
          target.session.quotaWindows = [];
          this.cached.delete(target.key);
        }
        target.session.quotaLoading = false;
        target.session.notifyChanged();
      }).catch((error: Error): void => {
        console.warn(`Quota read failed: ${error.message}`);
        const cached: QuotaWindow[] | undefined = this.cached.get(target.key);
        const successful: number | undefined = this.successfulAt.get(target.key);
        target.session.quotaWindows = cached !== undefined && successful !== undefined &&
          Date.now() - successful < interval * CACHE_LIFETIME_MULTIPLIER ? cached : [];
        target.session.quotaLoading = false;
        target.session.notifyChanged();
      }).finally((): void => { this.inFlight.delete(target.key); });
    }
    const staleKeys: string[] = [];
    this.attemptedAt.forEach((last: number, key: string): void => {
      if (!this.inFlight.has(key) && now - last >= interval * CACHE_LIFETIME_MULTIPLIER) staleKeys.push(key);
    });
    for (const key of staleKeys) {
      this.attemptedAt.delete(key);
      this.cached.delete(key);
      this.successfulAt.delete(key);
    }
  }

  private remoteCommand(kind: 'codex' | 'claude' | 'antigravity', executable: string): string {
    const invocation: string = /^[A-Za-z0-9_]+$/.test(executable) ? executable : shellQuote(executable);
    let command: string;
    if (kind === 'codex') {
      const initialize: string = '{"id":1,"method":"initialize","params":{"clientInfo":{"name":"remote_dev_terminal_harmony","version":"1.0"}}}';
      const initialized: string = '{"method":"initialized","params":{}}';
      const request: string = '{"id":2,"method":"account/rateLimits/read","params":{}}';
      const flush: string = '{"id":3,"method":"account/read","params":{"refreshToken":false}}';
      command = `{ printf '%s\\n' ${shellQuote(initialize)}; sleep 1; printf '%s\\n' ${shellQuote(initialized)} ${shellQuote(request)} ${shellQuote(flush)}; sleep 12; } | ${invocation} app-server --listen stdio://`;
    } else {
      command = `${invocation} -p "/usage" --output-format json`;
    }
    return `"\${SHELL:-/bin/bash}" -l -i -c ${shellQuote(command)}`;
  }
}

interface CodexRpcMessage {
  id?: number;
  result?: Object;
  error?: Object;
}

export const quotaReader: QuotaReader = new QuotaReader();
