import { AgentPreset, HostProfile, ProjectDirectory } from '../model/Models';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { AgentMark } from '../components/AgentMark';
import { AgentQuotaBatteries, SessionQuotaBatteries } from '../components/AgentQuotaBatteries';
import { agentQuotaSession } from '../settings/QuotaPolicy';

export class HomePageCallbacks {
  onOpenWorkspace: () => void = (): void => {};
  onManageHosts: () => void = (): void => {};
  onOpenAgents: () => void = (): void => {};
  onOpenLogs: () => void = (): void => {};
  onOpenSettings: () => void = (): void => {};
  onToggleJarvis: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onSelectHost: (hostId: string) => void = (_hostId: string): void => {};
  onSelectAgent: (agentId: string) => void = (_agentId: string): void => {};
  onOpenSession: (sessionId: string) => void = (_sessionId: string): void => {};
  onAddDirectory: (hostId: string) => void = (_hostId: string): void => {};
  onOpenTask: (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset) => void =
    (_host: HostProfile, _directory: ProjectDirectory, _agent: AgentPreset): void => {};
}

@Component
export struct HomePage {
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @ObjectLink sessions: TerminalSessionState[];
  @Prop selectedHostId: string = '';
  @Prop selectedAgentId: string = '';
  @Prop jarvisListening: boolean = false;
  @Prop jarvisListeningBusy: boolean = false;
  @Prop jarvisListeningStatus: string = '';
  @Prop quotaRefreshVersion: number = 0;
  @Prop showCompactActions: boolean = false;
  @Prop callbacks: HomePageCallbacks = new HomePageCallbacks();

  build() {
    Row({ space: 0 }) {
      Blank().layoutWeight(1);
      Column({ space: 0 }) {
        this.brandHeader();
        Scroll() {
          Column({ space: 17 }) {
            if (this.sessions.length > 0) this.sessionSection();
            this.hostSection();
            this.agentSection();
            this.directorySection();
          }
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 17, right: 17, top: 14, bottom: 24 })
          .width('100%');
        }
        .scrollBar(BarState.Auto)
        .layoutWeight(1)
        .width('100%');
      }
      .width('100%')
      .height('100%')
      .constraintSize({ maxWidth: this.showCompactActions ? 680 : 1600 })
      .backgroundColor('#090E13');
      Blank().layoutWeight(1);
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#090E13');
  }

  @Builder
  private brandHeader() {
    Row({ space: 4 }) {
      Column({ space: 0 }) {
        Text('REMOTE DEV')
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor('#43E3E2');
        Text('v1.0.0')
          .fontSize(11)
          .fontColor('#8995A8');
        if (this.jarvisListeningStatus.length > 0 && this.jarvisListeningStatus !== '未持续监听') {
          Text(this.jarvisListeningStatus).fontSize(8).fontColor('#80DCC0').maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1);
      this.headerAction('▤', '主机', (): void => this.callbacks.onManageHosts());
      this.headerAction('⌘', '开发者', (): void => this.callbacks.onOpenAgents());
      this.headerAction('◷', '历史', (): void => this.callbacks.onOpenLogs());
      this.headerAction('⚙', '设置', (): void => this.callbacks.onOpenSettings());
      this.headerAction(this.jarvisListening ? '◉' : '◉',
        this.jarvisListeningBusy ? '启动中' : (this.jarvisListening ? '监听中' : 'Jarvis'),
        (): void => this.callbacks.onToggleJarvis(!this.jarvisListening), !this.jarvisListeningBusy);
    }
    .padding({ left: 18, right: 14, top: 14, bottom: 12 })
    .width('100%')
    .backgroundColor('#090E13');
  }

  @Builder
  private headerAction(icon: string, label: string, action: () => void, enabled: boolean = true) {
    Button() {
      Column({ space: 1 }) {
        Text(icon).fontSize(20).fontColor(label === 'Jarvis' || label === '监听中' ? '#28D7D0' : '#A8B2C2');
        Text(label).fontSize(8).fontColor('#8D99AB');
      }
      .justifyContent(FlexAlign.Center)
      .width('100%')
      .height('100%');
    }
    .width(39)
    .height(44)
    .padding(0)
    .backgroundColor('#090E13')
    .enabled(enabled)
    .onClick(action);
  }

  @Builder
  private sessionSection() {
    Column({ space: 9 }) {
      this.sectionTitle('远端实例', `${this.sessions.length}`, (): void => this.callbacks.onOpenWorkspace(), '全部');
      ForEach(homeSessionRows(this.sessions), (row: TerminalSessionState[]) => {
        Row({ space: 8 }) {
          ForEach(row, (session: TerminalSessionState) => {
            Button() {
              Column({ space: 8 }) {
                Row({ space: 7 }) {
                  AgentMark({ icon: session.task.agent.icon, iconSize: 22 });
                  Text(session.task.displayName).fontSize(13).fontColor('#E6EDF7').maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1);
                  Text('●').fontSize(9).fontColor(session.connectionState === 'connected' ? '#82B2FF' : '#D5A95E');
                }
                Row({ space: 4 }) {
                  Text(`${session.task.host.name} · ${session.task.directory.name}`)
                    .fontSize(10).fontColor('#9CA8BA').maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1);
                  Text(session.connectionState === 'connected' ? '点按接入' : session.status)
                    .fontSize(10).fontColor('#82B2FF').maxLines(1);
                }
              }
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 11, right: 11, top: 10, bottom: 10 })
              .width('100%');
            }
            .layoutWeight(1)
            .height(78)
            .backgroundColor('#131A23')
            .border({ width: 1, color: '#536681', radius: 16 })
            .onClick((): void => this.callbacks.onOpenSession(session.task.id));
          }, (session: TerminalSessionState): string => session.task.id);
          if (row.length === 1) Blank().layoutWeight(1);
        }
        .width('100%');
      }, (row: TerminalSessionState[]): string => row[0].task.id);
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%');
  }

  @Builder
  private hostSection() {
    Column({ space: 9 }) {
      this.sectionTitle('连接主机', `${this.hosts.length} 台`, (): void => this.callbacks.onManageHosts(), '＋ 添加');
      if (this.hosts.length === 0) {
        Column({ space: 7 }) {
          Text('把开发环境放进口袋').fontSize(16).fontWeight(FontWeight.Medium).fontColor('#E7EDF5');
          Text('点击右上角“添加”，配置 SSH 主机并保存常用目录。')
            .fontSize(12).fontColor('#9CA8BA');
        }
        .alignItems(HorizontalAlign.Start)
        .padding(16)
        .width('100%')
        .backgroundColor('#131A23')
        .border({ width: 1, color: '#303B4B', radius: 14 });
      } else {
        ForEach(homeHostRows(this.hosts), (row: HostProfile[]) => {
          Row({ space: 8 }) {
            ForEach(row, (host: HostProfile) => {
              Button() {
                Column({ space: 8 }) {
                  Row({ space: 7 }) {
                    Text(host.icon.length > 0 ? host.icon : '⌘').fontSize(18);
                    Text(host.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#E8EEF8')
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1);
                    Text(this.selectedHostId === host.id ? '●' : '●').fontSize(9)
                      .fontColor(this.selectedHostId === host.id ? '#80DBBD' : '#82B2FF');
                  }
                  Text(`${host.lanAddress.length > 0 ? `内网 ${host.lanAddress}` : host.address}:${host.lanPort || host.port}`)
                    .fontSize(10).fontColor(this.selectedHostId === host.id ? '#80DBBD' : '#9CA8BA')
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                }
                .alignItems(HorizontalAlign.Start)
                .padding({ left: 11, right: 11, top: 10, bottom: 10 })
                .width('100%');
              }
              .layoutWeight(1)
              .height(78)
              .backgroundColor(this.selectedHostId === host.id ? '#1B332F' : '#131A23')
              .border({ width: 1, color: this.selectedHostId === host.id ? '#80CBB3' : '#536681', radius: 16 })
              .onClick((): void => this.callbacks.onSelectHost(host.id));
            }, (host: HostProfile): string => host.id);
            if (row.length === 1) Blank().layoutWeight(1);
          }
          .width('100%');
        }, (row: HostProfile[]): string => row[0].id);
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%');
  }

  @Builder
  private agentSection() {
    Column({ space: 9 }) {
      this.sectionTitle('开发者', `${this.activeAgents().length} 个`, (): void => this.callbacks.onOpenAgents(), '编辑');
      if (this.activeAgents().length === 0) {
        this.emptyMessage('还没有开发者', '添加 codex、opencode 或其他远程命令。', (): void => this.callbacks.onOpenAgents());
      } else {
        ForEach(homeAgentRows(this.activeAgents()), (row: AgentPreset[]) => {
          Row({ space: 8 }) {
            ForEach(row, (agent: AgentPreset) => {
              Button() {
                Column({ space: 4 }) {
                  Row({ space: 7 }) {
                    AgentMark({ icon: agent.icon, iconSize: 22 });
                    Text(agent.name).fontSize(13).fontColor(this.selectedAgentId === agent.id ? '#EAF2FA' : '#ABB6C7')
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1);
                  }
                  if (agentQuotaSession(this.sessions, agent, this.selectedHostId) !== undefined) {
                    SessionQuotaBatteries({
                      windows: agentQuotaSession(this.sessions, agent, this.selectedHostId)!.quotaWindows,
                      compact: true });
                  } else {
                    AgentQuotaBatteries({ windows: [], compact: true });
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .padding({ left: 10, right: 10 })
                .width('100%')
                .height('100%');
              }
              .layoutWeight(1)
              .height(68)
              .backgroundColor(this.selectedAgentId === agent.id ? '#1B332F' : '#131A23')
              .border({ width: this.selectedAgentId === agent.id ? 2 : 1,
                color: this.selectedAgentId === agent.id ? '#80DCC0' : '#303B4B', radius: 15 })
              .onClick((): void => this.callbacks.onSelectAgent(agent.id));
            }, (agent: AgentPreset): string => agent.id);
            if (row.length === 1) Blank().layoutWeight(1);
          }
          .width('100%');
        }, (row: AgentPreset[]): string => row[0].id);
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%');
  }

  @Builder
  private directorySection() {
    Column({ space: 9 }) {
      this.sectionTitle('开发目录', `${this.activeHost()?.directories.length ?? 0} 个`,
        (): void => this.addDirectory(), '＋ 添加目录');
      if (this.activeHost() === undefined) {
        this.emptyMessage('先选择一台主机', '选择主机后，这里会显示可直接启动任务的开发目录。',
          (): void => this.callbacks.onManageHosts());
      } else if (this.activeHost()!.directories.length === 0) {
        this.emptyMessage('保存你的第一个项目目录', '例如 /workspace/my-app', (): void => this.addDirectory());
      } else {
        ForEach(this.activeHost()!.directories, (directory: ProjectDirectory) => {
          Button() {
            Row({ space: 11 }) {
              Text(directory.icon.length > 0 ? directory.icon : '📁').fontSize(24);
              Column({ space: 4 }) {
                Text(directory.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor('#E7EDF5');
                Text(directory.path).fontSize(11).fontColor('#9CA8BA').maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis });
                Text(this.selectedAgent() === undefined ? '选择开发者后新建任务' :
                  `${this.selectedAgent()!.name} · 新建任务`)
                  .fontSize(11).fontColor('#80DCC0');
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1);
              Text('›').fontSize(28).fontColor('#80DCC0');
            }
            .padding(13)
            .width('100%');
          }
          .width('100%')
          .backgroundColor('#131A23')
          .border({ width: 1, color: '#303B4B', radius: 16 })
          .onClick((): void => this.startTask(directory));
        }, (directory: ProjectDirectory): string => directory.id);
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%');
  }

  @Builder
  private sectionTitle(title: string, count: string, action: () => void, actionLabel: string) {
    Row() {
      Text(title).fontSize(19).fontWeight(FontWeight.Bold).fontColor('#F1F4F8');
      Text(count).fontSize(13).fontColor('#98A4B5').padding({ left: 3 });
      Blank();
      Button(actionLabel).fontSize(13).fontColor('#80DCC0').height(34).padding({ left: 6, right: 6 })
        .backgroundColor('#090E13').onClick(action);
    }
    .width('100%');
  }

  @Builder
  private emptyMessage(title: string, detail: string, action: () => void) {
    Button() {
      Column({ space: 5 }) {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#E7EDF5');
        Text(detail).fontSize(11).fontColor('#9CA8BA');
      }
      .alignItems(HorizontalAlign.Start)
      .padding(14)
      .width('100%');
    }
    .width('100%')
    .backgroundColor('#131A23')
    .border({ width: 1, color: '#303B4B', radius: 14 })
    .onClick(action);
  }

  private activeHost(): HostProfile | undefined {
    return this.hosts.find((host: HostProfile): boolean => host.id === this.selectedHostId) ?? this.hosts[0];
  }

  private selectedAgent(): AgentPreset | undefined {
    return this.activeAgents().find((agent: AgentPreset): boolean => agent.id === this.selectedAgentId) ?? this.activeAgents()[0];
  }

  private activeAgents(): AgentPreset[] {
    const host: HostProfile | undefined = this.activeHost();
    return host !== undefined && host.agents !== undefined && host.agents.length > 0 ? host.agents : this.agents;
  }

  private addDirectory(): void {
    const host: HostProfile | undefined = this.activeHost();
    if (host !== undefined) this.callbacks.onAddDirectory(host.id);
    else this.callbacks.onManageHosts();
  }

  private startTask(directory: ProjectDirectory): void {
    const host: HostProfile | undefined = this.activeHost();
    const agent: AgentPreset | undefined = this.selectedAgent();
    if (host === undefined) {
      this.callbacks.onManageHosts();
    } else if (agent === undefined) {
      this.callbacks.onOpenAgents();
    } else {
      this.callbacks.onOpenTask(host, directory, agent);
    }
  }
}

function homeSessionRows(items: TerminalSessionState[]): TerminalSessionState[][] {
  const rows: TerminalSessionState[][] = [];
  for (let index = 0; index < items.length; index += 2) {
    rows.push(items.slice(index, Math.min(index + 2, items.length)));
  }
  return rows;
}

function homeHostRows(items: HostProfile[]): HostProfile[][] {
  const rows: HostProfile[][] = [];
  for (let index = 0; index < items.length; index += 2) {
    rows.push(items.slice(index, Math.min(index + 2, items.length)));
  }
  return rows;
}

function homeAgentRows(items: AgentPreset[]): AgentPreset[][] {
  const rows: AgentPreset[][] = [];
  for (let index = 0; index < items.length; index += 2) {
    rows.push(items.slice(index, Math.min(index + 2, items.length)));
  }
  return rows;
}
