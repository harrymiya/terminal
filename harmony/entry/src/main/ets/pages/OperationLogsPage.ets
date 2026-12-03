import util from '@ohos.util';
import { AgentPreset, HostProfile, OperationLogEntry, TerminalTask } from '../model/Models';
import { restoreTaskFromLog } from '../history/OperationLogPolicy';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { SessionCoordinator } from '../session/SessionCoordinator';

export class OperationLogsPageCallbacks {
  onBack: () => void = (): void => {};
  onOpenTerminal: () => void = (): void => {};
}

@Component
export struct OperationLogsPage {
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @Prop coordinator: SessionCoordinator;
  @Prop callbacks: OperationLogsPageCallbacks = new OperationLogsPageCallbacks();
  @State private logs: OperationLogEntry[] = [];
  @State private message: string = '';
  @State private busy: boolean = false;

  aboutToAppear(): void { void this.loadLogs(); }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('历史记录').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#F3F6FC').layoutWeight(1);
          Button('返回').fontSize(11).onClick((): void => this.callbacks.onBack());
          Button(this.busy ? '同步中…' : '同步').fontSize(11).enabled(!this.busy)
            .onClick((): void => { void this.refresh(); });
        }
        if (this.message.length > 0) Text(this.message).fontSize(11).fontColor('#91A4C0');
        if (this.logs.length === 0) {
          Text('暂无操作记录。新建会话或从历史恢复后，会在本机保存并参加账号同步。')
            .fontSize(13).fontColor('#91A4C0').padding(12);
        }
        ForEach(this.logs, (entry: OperationLogEntry) => {
          this.logCard(entry);
        }, (entry: OperationLogEntry): string => entry.id);
      }
      .alignItems(HorizontalAlign.Start)
      .padding(14)
      .width('100%');
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  @Builder
  private logCard(entry: OperationLogEntry) {
    Column({ space: 7 }) {
      Row({ space: 6 }) {
        Text(formatLogDate(entry.createdAt)).fontSize(11).fontColor('#28D7D0');
        Text(entry.action === 'resume' ? '恢复' : '会话').fontSize(10).fontColor('#91A4C0');
        Blank();
        Text(entry.client.toUpperCase()).fontSize(9).fontColor('#7385A0');
      }
      Text(`${entry.agentIcon || '✳'} ${entry.sessionName || `${entry.directoryName} · ${entry.agentName}`}`)
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor('#EAF0F8').maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis });
      Text(`${entry.hostName} · ${entry.sshUsername} · ${entry.directoryPath}`)
        .fontSize(10).fontColor('#9BACCA').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis });
      Button('恢复此会话').fontSize(11).onClick((): void => { void this.restore(entry); });
    }
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .width('100%')
    .backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  private async loadLogs(): Promise<void> {
    this.logs = await localStore.loadOperationLogs(localStore.activeAccountName(), 200);
  }

  private async refresh(): Promise<void> {
    this.busy = true;
    this.message = '';
    try {
      await syncCoordinator.syncNow();
      await this.loadLogs();
      this.message = '历史记录已同步';
    } catch (error) {
      this.message = `同步失败，已保留本地记录：${errorText(error)}`;
    } finally {
      this.busy = false;
    }
  }

  private async restore(entry: OperationLogEntry): Promise<void> {
    const normalizedId: string = entry.sessionId.replace(/-/g, '').toLowerCase();
    const existing = this.coordinator.sessions.find((session): boolean =>
      session.task.id.replace(/-/g, '').toLowerCase() === normalizedId);
    if (existing !== undefined) {
      this.coordinator.focus(existing.task.id);
      this.callbacks.onOpenTerminal();
      return;
    }
    const task: TerminalTask | undefined = restoreTaskFromLog(entry, this.hosts, this.agents);
    if (task === undefined) {
      this.message = `找不到主机 ${entry.hostName}，请先添加该主机后再恢复`;
      return;
    }
    const resumed: OperationLogEntry = {
      id: util.generateRandomUUID().replace(/-/g, ''),
      createdAt: Date.now(), updatedAt: Date.now(), hostId: task.host.id, hostName: task.host.name,
      sshUsername: task.host.username, directoryId: task.directory.id, directoryName: task.directory.name,
      directoryPath: task.directory.path, agentId: task.agent.id, agentName: task.agent.name,
      agentCommand: task.agent.command, sessionId: task.id, sessionName: task.displayName,
      client: 'harmony', action: 'resume', account: localStore.activeAccountName().trim().toLowerCase() || 'local',
      agentIcon: task.agent.icon, titleSource: task.titleSource
    };
    await localStore.saveOperationLog(resumed);
    await this.coordinator.restoreTask(task);
    this.callbacks.onOpenTerminal();
  }
}

function formatLogDate(value: number): string {
  const date: Date = new Date(value);
  return `${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')} ` +
    `${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}:${String(date.getSeconds()).padStart(2, '0')}`;
}

function errorText(error: Object): string { return error instanceof Error ? error.message : String(error); }
