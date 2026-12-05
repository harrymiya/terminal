import { notificationManager } from '@kit.NotificationKit';
import common from '@ohos.app.ability.common';
import util from '@ohos.util';
import { AccountSettings } from '../model/Models';
import { SessionRemoteMonitor } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { legacyHarmonyTmuxSessionName, tmuxSessionName } from '../session/SessionPolicy';

export const REMOTE_AUTO_CONFIRM_PROTOCOL_VERSION: number = 1;
const REMOTE_SIDECAR_PATH: string = '$HOME/.cache/remote-dev-terminal/auto-confirm/rdt_auto_confirm.py';
const REMOTE_SIDECAR_DIRECTORY: string = '$HOME/.cache/remote-dev-terminal/auto-confirm';
const INPUT_LEASE_TTL_SECONDS: number = 8;
const INPUT_LEASE_TTL_MILLIS: number = INPUT_LEASE_TTL_SECONDS * 1000;
// Keep the lease across normal pauses between words; otherwise slow mobile/BT
// typing repeatedly pays for an SSH exec round trip on the next key burst.
const INPUT_BURST_IDLE_MILLIS: number = 2500;
const EVENT_POLL_MILLIS: number = 6000;

export interface RemoteAutoConfirmReply {
  protocol_version: number;
  ok: boolean;
  error?: string;
  enabled?: boolean;
  monitoring_enabled?: boolean;
  status?: string;
  granted?: boolean;
  events?: RemoteAutoConfirmEvent[];
}

export interface RemoteAutoConfirmEvent {
  event_id: string;
  session_id: string;
  kind: string;
}

export interface RemoteExecResult {
  exitCode: number;
  stdout: string;
  stderr: string;
  timedOut: boolean;
}

export interface RemoteAutoConfirmGateway {
  exec(sessionId: string, command: string, timeoutMs: number): Promise<RemoteExecResult>;
}

export interface RemoteAutoConfirmFields {
  enabled?: boolean;
  monitoring_enabled?: boolean;
  delay_seconds?: number;
  session_id?: string;
  owner?: string;
  action?: string;
  ttl_seconds?: number;
  event_id?: string;
}

interface RemoteAutoConfirmRequest extends RemoteAutoConfirmFields {
  protocol_version: number;
  operation: string;
}

class HostOperationLock {
  readonly promise: Promise<void>;
  private complete: () => void = (): void => {};

  constructor() {
    this.promise = new Promise<void>((resolve): void => { this.complete = resolve; });
  }

  release(): void { this.complete(); }
}

export type RemoteInputDisposition = 'send' | 'lease' | 'block';

export function remoteAutoConfirmMonitorReady(configure: RemoteAutoConfirmReply | undefined,
  start: RemoteAutoConfirmReply | undefined): boolean {
  if (configure === undefined || start === undefined) return false;
  if (configure.protocol_version !== REMOTE_AUTO_CONFIRM_PROTOCOL_VERSION || configure.ok !== true ||
    start.protocol_version !== REMOTE_AUTO_CONFIRM_PROTOCOL_VERSION || start.ok !== true) return false;
  return configure.monitoring_enabled === true && start.status === 'running';
}

export function remoteInputDisposition(enabled: boolean, syncPending: boolean, monitorReady: boolean): RemoteInputDisposition {
  if (syncPending) return 'block';
  if (!enabled) return 'send';
  return monitorReady ? 'lease' : 'block';
}

export function shellQuoteRemote(value: string): string {
  return `'${value.replace(/'/g, "'\\''")}'`;
}

interface SessionMonitorState {
  pending: boolean;
  ready: boolean;
  error: string;
  revision: number;
  owner: string;
  paneName: string;
  queue?: RemoteInputLeaseQueue;
}

interface NotificationPublishContext {
  state: TerminalSessionState;
  event: RemoteAutoConfirmEvent;
}

/** Keeps task monitoring remote while HarmonyOS suspends or terminates the UI process. */
export class RemoteAutoConfirmManager implements SessionRemoteMonitor {
  private readonly gateway: RemoteAutoConfirmGateway;
  private readonly sessionStates: Map<string, SessionMonitorState> = new Map<string, SessionMonitorState>();
  private readonly hostQueues: Map<string, HostOperationLock> = new Map<string, HostOperationLock>();
  private readonly uploadedHosts: Set<string> = new Set<string>();
  private readonly publishedEvents: Set<string> = new Set<string>();
  private readonly pollingHosts: Set<string> = new Set<string>();
  private readonly pollingSessions: Map<string, TerminalSessionState> = new Map<string, TerminalSessionState>();
  private context: common.UIAbilityContext | undefined = undefined;
  private sidecarSource: Uint8Array | undefined = undefined;
  private enabled: boolean = false;
  private delaySeconds: number = 3;
  private initialized: boolean = false;
  private notificationRequested: boolean = false;
  private eventTimer: number = -1;

  constructor(gateway: RemoteAutoConfirmGateway) {
    this.gateway = gateway;
  }

  async initialize(context: common.UIAbilityContext, settings: AccountSettings): Promise<void> {
    this.context = context;
    this.enabled = settings.autoEnterEnabled;
    this.delaySeconds = clampDelay(settings.autoEnterDelaySeconds);
    this.sidecarSource = await context.resourceManager.getRawFileContent('rdt_auto_confirm.py');
    this.initialized = true;
  }

  async updateSettings(settings: AccountSettings): Promise<void> {
    this.enabled = settings.autoEnterEnabled;
    this.delaySeconds = clampDelay(settings.autoEnterDelaySeconds);
    const connected: TerminalSessionState[] = Array.from(this.pollingSessions.values()).filter(
      (state: TerminalSessionState): boolean => state.connectionState === 'connected');
    await Promise.all(connected.map((state: TerminalSessionState): Promise<void> => this.reconcileSession(state)));
  }

  onSessionConnected(state: TerminalSessionState): void {
    if (isInteractiveShell(state)) {
      this.pollingSessions.delete(state.task.id);
      this.sessionStates.delete(state.task.id);
      state.setRemoteAutoConfirmStatus('Shell 交互终端无需远端监工', true);
      this.ensureEventPolling();
      return;
    }
    if (!this.initialized) {
      state.setRemoteAutoConfirmStatus('远端监工尚未初始化', false, '请重启应用后重试。');
      return;
    }
    this.pollingSessions.set(state.task.id, state);
    void this.reconcileSession(state);
  }

  onBackground(): void {
    if (this.eventTimer >= 0) clearInterval(this.eventTimer);
    this.eventTimer = -1;
    this.sessionStates.forEach((item: SessionMonitorState): void => item.queue?.suspendTimer());
    this.pollingSessions.forEach((state: TerminalSessionState): void => {
      if (state.remoteAutoConfirmReady) {
        state.setRemoteAutoConfirmStatus('远端监测继续运行 · 应用在后台', true);
      }
    });
  }

  async onSessionClosing(state: TerminalSessionState): Promise<void> {
    const monitor: SessionMonitorState | undefined = this.sessionStates.get(state.task.id);
    if (monitor?.queue !== undefined) await monitor.queue.close();
    this.sessionStates.delete(state.task.id);
    this.pollingSessions.delete(state.task.id);
    this.ensureEventPolling();
  }

  async prepareManualInput(state: TerminalSessionState): Promise<void> {
    if (isInteractiveShell(state) || !this.enabled) return;
    const monitor: SessionMonitorState | undefined = this.sessionStates.get(state.task.id);
    if (monitor === undefined || monitor.pending || !monitor.ready) return;
    const queue: RemoteInputLeaseQueue = this.inputQueue(state, monitor);
    await queue.prepare();
  }

  async sendManualInput(state: TerminalSessionState, send: () => Promise<void>): Promise<void> {
    if (isInteractiveShell(state)) {
      await send();
      return;
    }
    const monitor: SessionMonitorState | undefined = this.sessionStates.get(state.task.id);
    const disposition: RemoteInputDisposition = remoteInputDisposition(this.enabled,
      monitor?.pending ?? this.enabled, monitor?.ready ?? false);
    if (disposition === 'block') {
      throw new Error(monitor?.error || (this.enabled ? '远端自动确认监视器尚未就绪，输入未发送。' :
        '正在同步远端监视状态，稍后再试。'));
    }
    if (disposition === 'send') {
      await send();
      return;
    }
    if (monitor === undefined) throw new Error('远端输入租约尚未准备好，输入未发送。');
    await this.inputQueue(state, monitor).enqueue(send);
  }

  private inputQueue(state: TerminalSessionState, monitor: SessionMonitorState): RemoteInputLeaseQueue {
    if (monitor.queue === undefined) {
      monitor.queue = new RemoteInputLeaseQueue(
        async (action: string): Promise<RemoteAutoConfirmReply> => {
          const fields: RemoteAutoConfirmFields = {
            session_id: monitor.paneName, owner: monitor.owner, action,
            ttl_seconds: INPUT_LEASE_TTL_SECONDS
          };
          return await this.request(state, 'input-lease', fields);
        },
        (error: string): void => {
          monitor.error = error;
          state.setRemoteAutoConfirmStatus('远端输入协调失败', monitor.ready, error);
        });
    }
    return monitor.queue;
  }

  private async reconcileSession(state: TerminalSessionState): Promise<void> {
    const current: SessionMonitorState = this.getOrCreateState(state.task.id);
    current.pending = true;
    current.error = '';
    current.revision++;
    const revision: number = current.revision;
    state.setRemoteAutoConfirmStatus('正在同步远端监工…', false);
    try {
      await this.serializeHost(hostScope(state), async (): Promise<void> => {
        await this.ensureSidecar(state);
        await this.request(state, 'install');
        const configureFields: RemoteAutoConfirmFields = {
          enabled: this.enabled,
          monitoring_enabled: true,
          delay_seconds: this.delaySeconds
        };
        const configured: RemoteAutoConfirmReply = await this.request(state, 'configure', configureFields);
        if (configured.enabled !== this.enabled || configured.monitoring_enabled !== true) {
          throw new Error('远端监工配置未确认；输入将被阻止以避免误确认。');
        }
        const names: string[] = [tmuxSessionName(state.task.id), legacyHarmonyTmuxSessionName(state.task.id)];
        let started: RemoteAutoConfirmReply | undefined = undefined;
        let startError: string = '';
        for (const paneName of Array.from(new Set<string>(names))) {
          try {
            const startFields: RemoteAutoConfirmFields = { session_id: paneName };
            started = await this.request(state, 'start', startFields);
            current.paneName = paneName;
            break;
          } catch (error) {
            startError = errorText(error as Object);
            if (startError.indexOf('not available') < 0 && startError.indexOf('does not exist') < 0) {
              throw new Error(startError);
            }
          }
        }
        if (started === undefined) throw new Error(startError || '找不到可监控的远端 tmux 会话。');
        if (!remoteAutoConfirmMonitorReady(configured, started)) {
          throw new Error(started.error || '远端任务监视器未能运行。请确认 Python 3、tmux 和同一 tmux 会话可用。');
        }
        if (current.revision !== revision) return;
        current.pending = false;
        current.ready = true;
        current.error = '';
      });
      if (current.revision !== revision) return;
      state.setRemoteAutoConfirmStatus(this.enabled ? '远端任务监测就绪 · 自动确认已开启' :
        '远端任务监测就绪 · 自动确认已关闭', true);
      this.ensureEventPolling();
      await this.pollEvents(state);
    } catch (error) {
      if (current.revision !== revision) return;
      current.pending = false;
      current.ready = false;
      current.error = errorText(error as Object);
      state.setRemoteAutoConfirmStatus('远端任务监测不可用', false, current.error);
      this.ensureEventPolling();
    }
  }

  private getOrCreateState(sessionId: string): SessionMonitorState {
    let value: SessionMonitorState | undefined = this.sessionStates.get(sessionId);
    if (value === undefined) {
      value = { pending: false, ready: false, error: '', revision: 0,
        owner: util.generateRandomUUID().replace(/-/g, ''), paneName: tmuxSessionName(sessionId) };
      this.sessionStates.set(sessionId, value);
    }
    return value;
  }

  private async ensureSidecar(state: TerminalSessionState): Promise<void> {
    const key: string = hostScope(state);
    if (this.uploadedHosts.has(key)) return;
    const source: Uint8Array | undefined = this.sidecarSource;
    if (source === undefined || source.length === 0) throw new Error('应用中没有打包远端监工组件。');
    const base64: string = new util.Base64Helper().encodeToStringSync(source);
    const temporaryName: string = `rdt_auto_confirm.py.tmp.${util.generateRandomUUID().replace(/-/g, '')}`;
    const initialization: string = `umask 077; d="${REMOTE_SIDECAR_DIRECTORY}"; mkdir -p -- "$d" && chmod 700 "$d" && : > "$d/${temporaryName}" && chmod 600 "$d/${temporaryName}"`;
    await this.execute(state, initialization, 15000);
    try {
      const chunkSize: number = 8000;
      for (let offset: number = 0; offset < base64.length; offset += chunkSize) {
        const chunk: string = base64.slice(offset, offset + chunkSize);
        const append: string = `python3 -c 'import base64,sys; open(sys.argv[1],"ab").write(base64.b64decode(sys.argv[2]))' "${REMOTE_SIDECAR_DIRECTORY}/${temporaryName}" ${shellQuoteRemote(chunk)}`;
        await this.execute(state, append, 15000);
      }
      const publish: string = `python3 -c 'import sys; compile(open(sys.argv[1],encoding="utf-8").read(),sys.argv[1],"exec")' "${REMOTE_SIDECAR_DIRECTORY}/${temporaryName}" && chmod 700 "${REMOTE_SIDECAR_DIRECTORY}/${temporaryName}" && mv -f -- "${REMOTE_SIDECAR_DIRECTORY}/${temporaryName}" "${REMOTE_SIDECAR_PATH}"`;
      await this.execute(state, publish, 15000);
      this.uploadedHosts.add(key);
    } finally {
      const cleanup: string = `rm -f -- "${REMOTE_SIDECAR_DIRECTORY}/${temporaryName}"`;
      try { await this.execute(state, cleanup, 5000); }
      catch (_cleanupError) { /* A published sidecar is already safe; stale partial files are inert. */ }
    }
  }

  private async request(state: TerminalSessionState, operation: string,
    fields: RemoteAutoConfirmFields = {}): Promise<RemoteAutoConfirmReply> {
    const request: RemoteAutoConfirmRequest = {
      protocol_version: REMOTE_AUTO_CONFIRM_PROTOCOL_VERSION, operation
    };
    if (fields.enabled !== undefined) request.enabled = fields.enabled;
    if (fields.monitoring_enabled !== undefined) request.monitoring_enabled = fields.monitoring_enabled;
    if (fields.delay_seconds !== undefined) request.delay_seconds = fields.delay_seconds;
    if (fields.session_id !== undefined) request.session_id = fields.session_id;
    if (fields.owner !== undefined) request.owner = fields.owner;
    if (fields.action !== undefined) request.action = fields.action;
    if (fields.ttl_seconds !== undefined) request.ttl_seconds = fields.ttl_seconds;
    if (fields.event_id !== undefined) request.event_id = fields.event_id;
    const delimiter: string = `RDT_REQUEST_${util.generateRandomUUID().replace(/-/g, '')}`;
    const command: string = `python3 "${REMOTE_SIDECAR_PATH}" <<'${delimiter}'\n${JSON.stringify(request)}\n${delimiter}`;
    const result: RemoteExecResult = await this.execute(state, command, operation === 'install' ? 20000 : 15000);
    const line: string | undefined = result.stdout.split(/\r?\n/).reverse().find((item: string): boolean => item.trim().startsWith('{'));
    if (line === undefined) throw new Error(result.stderr.trim() || `远端监工操作失败，退出码 ${result.exitCode}。`);
    let reply: RemoteAutoConfirmReply;
    try { reply = JSON.parse(line) as RemoteAutoConfirmReply; }
    catch (_error) { throw new Error('远端监工返回了无效 JSON。'); }
    if (reply.protocol_version !== REMOTE_AUTO_CONFIRM_PROTOCOL_VERSION) {
      throw new Error('远端监工协议版本不兼容，请更新鸿蒙和 Windows 客户端。');
    }
    if (reply.ok !== true) throw new Error(reply.error || '远端监工操作失败。');
    return reply;
  }

  private async execute(state: TerminalSessionState, command: string, timeoutMs: number): Promise<RemoteExecResult> {
    const result: RemoteExecResult = await this.gateway.exec(state.task.id, command, timeoutMs);
    if (result.timedOut) throw new Error('远端 SSH 操作超时。');
    if (result.exitCode !== 0) {
      const detail: string = result.stderr.trim() || result.stdout.trim();
      throw new Error(detail.length > 0 ? detail : `远端 SSH 命令退出码 ${result.exitCode}。`);
    }
    return result;
  }

  private async pollEvents(state: TerminalSessionState): Promise<void> {
    const monitor: SessionMonitorState | undefined = this.sessionStates.get(state.task.id);
    if (monitor === undefined || !monitor.ready || state.connectionState !== 'connected') return;
    const scope: string = hostScope(state);
    if (this.pollingHosts.has(scope)) return;
    this.pollingHosts.add(scope);
    try {
      const response: RemoteAutoConfirmReply = await this.request(state, 'events');
      const sessionName: string = monitor.paneName;
      const events: RemoteAutoConfirmEvent[] = (response.events ?? []).filter(
        (event: RemoteAutoConfirmEvent): boolean => event.session_id === sessionName);
      for (const event of events) {
        if (!this.publishedEvents.has(event.event_id)) await this.publishEvent({ state, event });
        const ackFields: RemoteAutoConfirmFields = { event_id: event.event_id };
        await this.request(state, 'ack', ackFields);
        this.publishedEvents.add(event.event_id);
      }
    } catch (error) {
      monitor.error = errorText(error as Object);
      state.setRemoteAutoConfirmStatus('远端任务监测已连接 · 事件同步待重试', true, monitor.error);
    } finally {
      this.pollingHosts.delete(scope);
    }
  }

  private async publishEvent(value: NotificationPublishContext): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) throw new Error('系统通知服务尚未初始化。');
    if (!await notificationManager.isNotificationEnabled()) {
      if (!this.notificationRequested) {
        this.notificationRequested = true;
        await notificationManager.requestEnableNotification(context);
      }
      if (!await notificationManager.isNotificationEnabled()) throw new Error('系统通知未启用，远端任务事件将保留待重试。');
    }
    const failed: boolean = value.event.kind === 'failed';
    const host: string = value.state.task.host.name;
    const task: string = `${value.state.task.directory.name} · ${value.state.task.agent.name}`;
    const text: string = `${host} · ${task}`.slice(0, 250);
    const request: notificationManager.NotificationRequest = {
      id: stableNotificationId(value.event.event_id),
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: failed ? '远端任务失败' : '远端任务已完成', text }
      }
    };
    await notificationManager.publish(request);
  }

  private ensureEventPolling(): void {
    const hasReadySession: boolean = Array.from(this.sessionStates.values()).some(
      (item: SessionMonitorState): boolean => item.ready);
    if (!hasReadySession || this.pollingSessions.size === 0) {
      if (this.eventTimer >= 0) clearInterval(this.eventTimer);
      this.eventTimer = -1;
      return;
    }
    if (this.eventTimer >= 0) return;
    this.eventTimer = setInterval((): void => {
      const ready: TerminalSessionState[] = Array.from(this.pollingSessions.values()).filter(
        (state: TerminalSessionState): boolean => this.sessionStates.get(state.task.id)?.ready === true &&
          state.connectionState === 'connected');
      ready.forEach((state: TerminalSessionState): void => { void this.pollEvents(state); });
    }, EVENT_POLL_MILLIS);
  }

  private async serializeHost<T>(key: string, operation: () => Promise<T>): Promise<T> {
    const previous: HostOperationLock | undefined = this.hostQueues.get(key);
    const current: HostOperationLock = new HostOperationLock();
    this.hostQueues.set(key, current);
    if (previous !== undefined) await previous.promise.catch((): void => {});
    try { return await operation(); }
    finally {
      current.release();
      if (this.hostQueues.get(key) === current) this.hostQueues.delete(key);
    }
  }
}

class RemoteInputLeaseQueue {
  private readonly request: (action: string) => Promise<RemoteAutoConfirmReply>;
  private readonly onError: (error: string) => void;
  private chain: Promise<void> = Promise.resolve();
  private lastInputAt: number = 0;
  private leaseUntil: number = 0;
  private generation: number = 0;
  private releaseTimer: number = -1;
  private closed: boolean = false;

  constructor(request: (action: string) => Promise<RemoteAutoConfirmReply>, onError: (error: string) => void) {
    this.request = request;
    this.onError = onError;
  }

  enqueue(send: () => Promise<void>): Promise<void> {
    if (this.closed) return Promise.reject(new Error('远端输入协调已关闭。'));
    this.lastInputAt = Date.now();
    if (this.releaseTimer >= 0) clearTimeout(this.releaseTimer);
    this.releaseTimer = -1;
    const queued: Promise<void> = this.chain.catch((): void => {}).then(async (): Promise<void> => {
      if (this.closed) throw new Error('远端输入协调已关闭。');
      if (this.leaseUntil === 0) await this.requireGrant('acquire');
      else if (Date.now() >= this.leaseUntil - 2000) await this.requireGrant('renew');
      await send();
      this.leaseUntil = Date.now() + INPUT_LEASE_TTL_MILLIS;
      this.scheduleRelease();
    });
    this.chain = queued.catch((error: Object): void => {
      this.onError(errorText(error));
      void this.release();
    });
    return queued;
  }

  prepare(): Promise<void> {
    if (this.closed) return Promise.reject(new Error('远端输入协调已关闭。'));
    this.lastInputAt = Date.now();
    if (this.releaseTimer >= 0) clearTimeout(this.releaseTimer);
    this.releaseTimer = -1;
    const queued: Promise<void> = this.chain.catch((): void => {}).then(async (): Promise<void> => {
      if (this.closed) throw new Error('远端输入协调已关闭。');
      if (this.leaseUntil === 0) await this.requireGrant('acquire');
      else if (Date.now() >= this.leaseUntil - 2000) await this.requireGrant('renew');
      this.scheduleRelease();
    });
    this.chain = queued.catch((error: Object): void => {
      this.onError(errorText(error));
      void this.release();
    });
    return queued;
  }

  suspendTimer(): void {
    if (this.releaseTimer >= 0) clearTimeout(this.releaseTimer);
    this.releaseTimer = -1;
  }

  async close(): Promise<void> {
    this.closed = true;
    this.suspendTimer();
    await this.chain.catch((): void => {});
    await this.release();
  }

  private async requireGrant(action: string): Promise<void> {
    const response: RemoteAutoConfirmReply = await this.request(action);
    if (response.granted !== true) throw new Error('远端输入租约未授予；输入未发送。');
    this.leaseUntil = Date.now() + INPUT_LEASE_TTL_MILLIS;
  }

  private scheduleRelease(): void {
    this.generation++;
    const current: number = this.generation;
    this.suspendTimer();
    this.releaseTimer = setTimeout((): void => {
      this.releaseTimer = -1;
      const queued: Promise<void> = this.chain.catch((): void => {}).then(async (): Promise<void> => {
        if (this.closed || current !== this.generation || Date.now() - this.lastInputAt < INPUT_BURST_IDLE_MILLIS ||
          this.leaseUntil === 0) return;
        await this.release();
      });
      this.chain = queued.catch((error: Object): void => this.onError(errorText(error)));
    }, INPUT_BURST_IDLE_MILLIS);
  }

  private async release(): Promise<void> {
    if (this.leaseUntil === 0) return;
    this.leaseUntil = 0;
    try { await this.request('release'); }
    catch (error) { this.onError(errorText(error as Object)); }
  }
}

function isInteractiveShell(state: TerminalSessionState): boolean {
  return state.task.agent.id.toLowerCase() === 'shell' || state.task.agent.name.trim().toLowerCase() === 'shell' ||
    state.task.agent.command.trim().toLowerCase() === 'bash -l';
}

function hostScope(state: TerminalSessionState): string {
  return `${state.task.host.id}\u0000${state.task.host.username}`;
}

function stableNotificationId(value: string): number {
  let hash: number = 17;
  for (let index: number = 0; index < value.length; index++) hash = ((hash * 31) + value.charCodeAt(index)) | 0;
  return 400000000 + Math.abs(hash % 1000000000);
}

function clampDelay(value: number): number { return Math.max(1, Math.min(30, Math.round(value || 3))); }

function errorText(error: Object): string { return error instanceof Error ? error.message : String(error); }
