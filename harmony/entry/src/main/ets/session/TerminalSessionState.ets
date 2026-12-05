import util from '@ohos.util';
import { QuotaWindow, TerminalTask } from '../model/Models';
import { TerminalBuffer } from '../terminal/TerminalBuffer';
import { TerminalSnapshot } from '../terminal/TerminalTypes';

export type SessionConnectionState = 'idle' | 'connecting' | 'connected' | 'disconnected' | 'closed';

/** A terminal task owns its buffer and transport state; UI views can be recreated freely. */
@Observed
export class TerminalSessionState {
  task: TerminalTask;
  readonly buffer: TerminalBuffer = new TerminalBuffer();
  snapshot: TerminalSnapshot = this.buffer.snapshot();
  status: string = '等待连接';
  connectionState: SessionConnectionState = 'idle';
  unread: boolean = false;
  needsAction: boolean = false;
  lastOutputAt: number = 0;
  quotaWindows: QuotaWindow[] = [];
  quotaLoading: boolean = false;
  autoConfirmDeadline: number = 0;
  autoConfirmPrompt: string = '';
  autoConfirmRemainingSeconds: number = 0;
  remoteAutoConfirmStatus: string = '远端监工未同步';
  remoteAutoConfirmError: string = '';
  remoteAutoConfirmReady: boolean = false;
  private connectionId: number = 0;
  private generation: number = 0;
  private receiveFrameTimer: number = -1;
  private receiveFramePending: boolean = false;
  private readonly decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private readonly listeners: Set<() => void> = new Set<() => void>();

  constructor(task: TerminalTask) {
    this.task = copyTask(task);
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    listener();
    return (): void => { this.listeners.delete(listener); };
  }

  notifyChanged(): void {
    this.publish();
  }

  connectionToken(): number {
    return this.generation;
  }

  beginConnection(): number {
    this.generation++;
    this.connectionState = 'connecting';
    this.status = '正在连接 SSH…';
    this.publish();
    return this.generation;
  }

  isCurrentConnection(token: number): boolean {
    return token === this.generation && this.connectionState !== 'closed';
  }

  setConnection(connectionId: number, token: number, routeLabel: string): void {
    if (!this.isCurrentConnection(token)) return;
    this.connectionId = connectionId;
    this.connectionState = 'connected';
    this.status = `已连接 · ${routeLabel}`;
    this.publish();
  }

  currentConnectionId(): number {
    return this.connectionId;
  }

  clearConnection(token?: number): number {
    if (token !== undefined && token !== this.generation) return 0;
    const current = this.connectionId;
    this.connectionId = 0;
    return current;
  }

  interruptPendingConnection(reason: string): boolean {
    if (this.connectionState !== 'connecting') return false;
    this.invalidateConnection(reason);
    return true;
  }

  invalidateConnection(reason: string): number {
    if (this.connectionState === 'closed') return 0;
    this.generation++;
    const current = this.connectionId;
    this.connectionId = 0;
    this.connectionState = 'disconnected';
    this.status = reason;
    this.publish();
    return current;
  }

  receive(bytes: Uint8Array): void {
    if (bytes.length === 0 || this.connectionState === 'closed') return;
    const text: string = this.decoder.decodeToString(bytes, { stream: true });
    this.receiveText(text);
  }

  /** Applies already-decoded SSH output and publishes at most once per display frame. */
  receiveText(text: string): void {
    if (text.length === 0 || this.connectionState === 'closed') return;
    this.buffer.feed(text);
    this.lastOutputAt = Date.now();
    if (this.receiveFramePending) return;
    this.receiveFramePending = true;
    this.receiveFrameTimer = setTimeout((): void => this.publishReceivedFrame(), 16);
  }

  flushPendingOutputFrame(): void {
    if (!this.receiveFramePending) return;
    clearTimeout(this.receiveFrameTimer);
    this.receiveFrameTimer = -1;
    this.receiveFramePending = false;
    this.snapshot = this.buffer.snapshot();
    this.publish();
  }

  setStatus(status: string, state: SessionConnectionState): void {
    if (this.connectionState === 'closed') return;
    this.status = status;
    this.connectionState = state;
    this.publish();
  }

  setUnread(unread: boolean): void {
    if (this.unread === unread) return;
    this.unread = unread;
    this.publish();
  }

  setRemoteAutoConfirmStatus(status: string, ready: boolean, error: string = ''): void {
    this.remoteAutoConfirmStatus = status;
    this.remoteAutoConfirmReady = ready;
    this.remoteAutoConfirmError = error;
    this.publish();
  }

  updateTask(task: TerminalTask): void {
    this.task = copyTask(task);
    this.publish();
  }

  markClosed(): number {
    this.flushPendingOutputFrame();
    this.generation++;
    this.connectionState = 'closed';
    this.status = '已关闭本地标签';
    const current = this.connectionId;
    this.connectionId = 0;
    this.publish();
    return current;
  }

  private publish(): void {
    this.listeners.forEach((listener: () => void): void => listener());
  }

  private publishReceivedFrame(): void {
    this.receiveFrameTimer = -1;
    this.receiveFramePending = false;
    this.snapshot = this.buffer.snapshot();
    this.publish();
  }
}

function copyTask(task: TerminalTask): TerminalTask {
  return {
    id: task.id,
    host: task.host,
    directory: task.directory,
    agent: task.agent,
    displayName: task.displayName,
    titleSource: task.titleSource
  };
}
