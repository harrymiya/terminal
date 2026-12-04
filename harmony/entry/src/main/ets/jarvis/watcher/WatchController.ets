import { notificationManager } from '@kit.NotificationKit';
import common from '@ohos.app.ability.common';
import { SessionCoordinator } from '../../session/SessionCoordinator';
import { TerminalSessionState } from '../../session/TerminalSessionState';
import { TerminalRow } from '../../terminal/TerminalTypes';
import { classifyWorkspaceTaskState, WorkspaceTaskObservation, WorkspaceTaskTracker } from './WorkspaceTaskTracker';

export interface WatchTransitionListener {
  onTransition(kind: string, observation: WorkspaceTaskObservation): void;
  onStatus(message: string): void;
}

/** Polls selected SSH workspaces with adaptive backoff and emits one notification per state transition. */
export class WatchController {
  private readonly sessions: SessionCoordinator;
  private readonly context: common.UIAbilityContext;
  private readonly tracker: WorkspaceTaskTracker = new WorkspaceTaskTracker();
  private readonly watchedIds: Set<string> = new Set<string>();
  private listener: WatchTransitionListener | undefined = undefined;
  private timer: number = -1;
  private delayMillis: number = 2000;
  private polling: boolean = false;

  constructor(sessions: SessionCoordinator, context: common.UIAbilityContext) {
    this.sessions = sessions;
    this.context = context;
  }

  isRunning(): boolean { return this.watchedIds.size > 0; }

  status(): string {
    if (!this.isRunning()) return '后台监工未启动。';
    return `正在监工 ${this.watchedIds.size} 个工作区；轮询间隔 ${Math.round(this.delayMillis / 1000)} 秒。`;
  }

  async start(sessionId: string = '', listener?: WatchTransitionListener): Promise<string> {
    const available: TerminalSessionState[] = this.sessions.sessions;
    if (sessionId.trim().length > 0) {
      if (!available.some((state: TerminalSessionState): boolean => state.task.id === sessionId)) {
        throw new Error('找不到要监工的 SSH 会话。');
      }
      this.watchedIds.add(sessionId);
    } else {
      for (const state of available) this.watchedIds.add(state.task.id);
    }
    if (this.watchedIds.size === 0) throw new Error('当前没有可监工的 SSH 会话。');
    if (listener !== undefined) this.listener = listener;
    try { await this.requestNotificationAccess(); }
    catch (error) { this.listener?.onStatus(`通知权限暂不可用：${error instanceof Error ? error.message : String(error)}`); }
    this.delayMillis = 2000;
    await this.pollNow();
    this.scheduleNext();
    const message: string = this.status();
    this.listener?.onStatus(message);
    return message;
  }

  stop(sessionId: string = ''): string {
    if (sessionId.trim().length > 0) this.watchedIds.delete(sessionId);
    else this.watchedIds.clear();
    if (!this.isRunning()) {
      if (this.timer >= 0) clearTimeout(this.timer);
      this.timer = -1;
      this.tracker.clear();
    }
    const message: string = this.status();
    this.listener?.onStatus(message);
    return message;
  }

  async refresh(): Promise<void> { await this.pollNow(); }

  private scheduleNext(): void {
    if (!this.isRunning()) return;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = setTimeout((): void => {
      this.timer = -1;
      void this.pollNow().finally((): void => this.scheduleNext());
    }, this.delayMillis);
  }

  private async pollNow(): Promise<void> {
    if (this.polling || !this.isRunning()) return;
    this.polling = true;
    try {
      const states: TerminalSessionState[] = this.sessions.sessions.filter((state: TerminalSessionState): boolean =>
        this.watchedIds.has(state.task.id));
      const observations: WorkspaceTaskObservation[] = states.map((state: TerminalSessionState): WorkspaceTaskObservation => observationFrom(state));
      const transitions = this.tracker.update(observations);
      for (const transition of transitions) {
        this.listener?.onTransition(transition.kind, transition.observation);
        await this.publishTransition(transition.kind, transition.observation);
      }
      const ids: Set<string> = new Set<string>(states.map((state: TerminalSessionState): string => state.task.id));
      for (const id of Array.from(this.watchedIds)) if (!ids.has(id)) this.watchedIds.delete(id);
      this.delayMillis = transitions.length > 0 ? 2000 : Math.min(30000, Math.ceil(this.delayMillis * 1.5));
      if (this.listener !== undefined) this.listener.onStatus(this.status());
    } catch (error) {
      this.delayMillis = Math.min(30000, Math.ceil(this.delayMillis * 1.7));
      this.listener?.onStatus(`监工轮询失败：${error instanceof Error ? error.message : String(error)}`);
    } finally { this.polling = false; }
  }

  private async requestNotificationAccess(): Promise<void> {
    if (await notificationManager.isNotificationEnabled()) return;
    await notificationManager.requestEnableNotification(this.context);
  }

  private async publishTransition(kind: string, observation: WorkspaceTaskObservation): Promise<void> {
    if (!await notificationManager.isNotificationEnabled()) return;
    const title: string = kind === 'needs_action' ? '工作区需要处理' :
      kind === 'completed' ? '工作区任务已完成' : kind === 'failed' ? '工作区任务失败' : 'SSH 会话已断开';
    const text: string = `${observation.hostName} · ${observation.workspacePath} · ${observation.agentCommand}`;
    const request: notificationManager.NotificationRequest = {
      id: notificationId(observation.sessionId, kind),
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title, text: text.slice(0, 250) }
      }
    };
    await notificationManager.publish(request);
  }
}

function observationFrom(state: TerminalSessionState): WorkspaceTaskObservation {
  const outputTail: string = state.snapshot.screen.slice(-28).map((row: TerminalRow): string =>
    row.map((cell): string => cell.text).join('').trimEnd()).join('\n').slice(-2400);
  const status: string = classifyWorkspaceTaskState(state.connectionState, state.needsAction, outputTail);
  return {
    sessionId: state.task.id, hostId: state.task.host.id, hostName: state.task.host.name,
    workspaceName: state.task.directory.name, workspacePath: state.task.directory.path,
    agentCommand: state.task.agent.command, status,
    needsAction: state.needsAction || status === 'needs_action', outputTail
  };
}

function notificationId(sessionId: string, kind: string): number {
  let hash: number = 17;
  const value: string = `${sessionId}:${kind}`;
  for (let index: number = 0; index < value.length; index++) hash = ((hash * 31) + value.charCodeAt(index)) | 0;
  return 30000 + Math.abs(hash % 1000000000);
}
