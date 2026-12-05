import { AgentPreset, HostProfile, ProjectDirectory } from '../model/Models';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { AgentMark } from './AgentMark';
import { AgentQuotaBatteries, SessionQuotaBatteries } from './AgentQuotaBatteries';
import { agentQuotaSession } from '../settings/QuotaPolicy';

export class AppSidebarCallbacks {
  onRouteSelected: (route: string) => void = (_route: string): void => {};
  onToggleJarvis: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onHostSelected: (hostId: string) => void = (_hostId: string): void => {};
  onAgentSelected: (agentId: string) => void = (_agentId: string): void => {};
  onSessionSelected: (sessionId: string) => void = (_sessionId: string): void => {};
  onOpenTask: (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset) => void =
    (_host: HostProfile, _directory: ProjectDirectory, _agent: AgentPreset): void => {};
}

@Component
export struct AppSidebar {
  @Prop currentRoute: string = 'terminal';
  @Prop accountName: string = '';
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @ObjectLink sessions: TerminalSessionState[];
  @Prop selectedHostId: string = '';
  @Prop selectedAgentId: string = '';
  @Prop quotaRefreshVersion: number = 0;
  @Prop activeSessionId: string = '';
  @Prop jarvisListening: boolean = false;
  @Prop jarvisListeningBusy: boolean = false;
  @Prop callbacks: AppSidebarCallbacks = new AppSidebarCallbacks();

  build() {
    Column({ space: 0 }) {
      Column({ space: 8 }) {
        Row({ space: 4 }) {
          Column({ space: 1 }) {
            Text('REMOTE DEV').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#43E3E2');
            Text('v1.0.0').fontSize(10).fontColor('#8D99AB');
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start);
          this.topButton('⚙', 'settings');
        }
        Row({ space: 5 }) {
          this.routeButton('⊞', '终端', 'terminal');
          this.routeButton('▤', '主机', 'manage');
          this.routeButton('⌘', '开发者', 'agents');
          this.routeButton('◷', '历史', 'logs');
          this.jarvisButton();
          this.routeButton('♫', '会议', 'meetings');
        }
        .width('100%');
      }
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 13, right: 13, top: 12, bottom: 12 })
      .width('100%');

      Divider().color('#26364D');
      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 6 }) {
            this.sectionHeader('主机', `${this.hosts.length} 台`, (): void => this.callbacks.onRouteSelected('manage'));
            if (this.hosts.length === 0) {
              this.emptyCard('＋ 添加主机', (): void => this.callbacks.onRouteSelected('manage'));
            }
            ForEach(this.hosts, (host: HostProfile) => {
              Button() {
                Row({ space: 8 }) {
                  Text(host.icon.length > 0 ? host.icon : '⌘').fontSize(16);
                  Column({ space: 2 }) {
                    Text(host.name).fontSize(12).fontWeight(FontWeight.Medium).fontColor('#E8EEF8')
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                    Text(`${host.lanAddress.length > 0 ? host.lanAddress : host.address}:${host.lanPort || host.port}`)
                      .fontSize(9).fontColor('#99A6B9').maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis });
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start);
                  Text('●').fontSize(8).fontColor(host.syncFingerprint.length > 0 ? '#80DCC0' : '#82B2FF');
                }
                .padding({ left: 9, right: 9, top: 8, bottom: 8 })
                .width('100%');
              }
              .width('100%')
              .height(50)
              .backgroundColor(this.selectedHostId === host.id ? '#1B332F' : '#151D29')
              .border({ width: 1, color: this.selectedHostId === host.id ? '#78C9B2' : '#2E3A4D', radius: 9 })
              .onClick((): void => this.callbacks.onHostSelected(host.id));
            }, (host: HostProfile): string => host.id);
          }

          if (this.sessions.length > 0) {
            Column({ space: 6 }) {
              this.sectionHeader('工作实例', `${this.sessions.length} 个`, (): void => this.callbacks.onRouteSelected('terminal'));
              ForEach(this.sessions, (session: TerminalSessionState) => {
                SidebarSessionEntry({
                  session: session,
                  active: this.activeSessionId === session.task.id,
                  callbacks: this.callbacks
                });
              }, (session: TerminalSessionState): string => session.task.id);
            }
          }

          Column({ space: 6 }) {
            this.sectionHeader('开发者', `${this.activeAgents().length} 个`, (): void => this.callbacks.onRouteSelected('agents'));
            if (this.activeAgents().length === 0) {
              this.emptyCard('＋ 添加开发者', (): void => this.callbacks.onRouteSelected('agents'));
            }
            ForEach(this.activeAgents(), (agent: AgentPreset) => {
              Button() {
                Row({ space: 8 }) {
                  AgentMark({ icon: agent.icon, iconSize: 21 });
                  Column({ space: 2 }) {
                    Text(agent.name).fontSize(12).fontColor('#E1E9F4').maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis });
                    if (agentQuotaSession(this.sessions, agent, this.selectedHost()?.id ?? '') !== undefined) {
                      SessionQuotaBatteries({
                        windows: agentQuotaSession(this.sessions, agent, this.selectedHost()?.id ?? '')!.quotaWindows,
                        compact: true });
                    } else {
                      AgentQuotaBatteries({ windows: [], compact: true });
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start);
                  if (this.selectedAgentId === agent.id) Text('●').fontSize(8).fontColor('#80DCC0');
                }
                .padding({ left: 9, right: 9, top: 8, bottom: 8 })
                .width('100%');
              }
              .width('100%')
              .backgroundColor(this.selectedAgentId === agent.id ? '#1B332F' : '#151D29')
              .border({ width: 1, color: this.selectedAgentId === agent.id ? '#78C9B2' : '#2E3A4D', radius: 9 })
              .onClick((): void => this.callbacks.onAgentSelected(agent.id));
            }, (agent: AgentPreset): string => agent.id);
          }

          Column({ space: 6 }) {
            this.sectionHeader('工作区 · 点击直达', `${this.selectedHost()?.directories.length ?? 0} 个`,
              (): void => this.callbacks.onRouteSelected('manage'));
            if (this.selectedHost() === undefined || this.selectedHost()!.directories.length === 0) {
              this.emptyCard('＋ 添加开发目录', (): void => this.callbacks.onRouteSelected('manage'));
            } else {
              ForEach(this.selectedHost()!.directories, (directory: ProjectDirectory) => {
                Button() {
                  Row({ space: 7 }) {
                    Text(directory.icon.length > 0 ? directory.icon : '📁').fontSize(15);
                    Column({ space: 2 }) {
                      Text(directory.name).fontSize(11).fontColor('#E4EBF5').maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis });
                      Text(directory.path).fontSize(9).fontColor('#91A0B5').maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis });
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start);
                  }
                  .padding({ left: 8, right: 8, top: 7, bottom: 7 })
                  .width('100%');
                }
                .width('100%')
                .backgroundColor('#151D29')
                .border({ width: 1, color: '#2E3A4D', radius: 9 })
                .onClick((): void => this.openDirectory(directory));
              }, (directory: ProjectDirectory): string => directory.id);
            }
          }
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 12, right: 12, top: 12, bottom: 16 })
        .width('100%');
      }
      .scrollBar(BarState.Auto)
      .layoutWeight(1)
      .width('100%');

      Divider().color('#26364D');
      Text(this.accountName.length > 0 ? `当前账号 · ${this.accountName}` : '本机工作区')
        .fontSize(10)
        .fontColor('#A8B6CC')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 15, right: 12, top: 12, bottom: 13 })
        .width('100%');
    }
    .width(300)
    .height('100%')
    .backgroundColor('#101720')
    .border({ width: { right: 1 }, color: '#26364D' });
  }

  @Builder
  private routeButton(icon: string, title: string, route: string) {
    Button() {
      Column({ space: 1 }) {
        Text(icon).fontSize(16).fontColor(route === this.currentRoute ? '#28D7D0' : '#9BA9BC');
        Text(title).fontSize(8).fontColor(route === this.currentRoute ? '#28D7D0' : '#9BA9BC');
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center);
    }
    .layoutWeight(1)
    .height(40)
    .padding(0)
    .backgroundColor(route === this.currentRoute ? '#173344' : '#131C2B')
    .onClick((): void => this.callbacks.onRouteSelected(route));
  }

  @Builder
  private jarvisButton() {
    Button() {
      Column({ space: 1 }) {
        Text('◉').fontSize(16).fontColor(this.jarvisListening ? '#28D7D0' : '#9BA9BC');
        Text(this.jarvisListeningBusy ? '启动中' : (this.jarvisListening ? '监听中' : 'Jarvis'))
          .fontSize(8).fontColor(this.jarvisListening ? '#28D7D0' : '#9BA9BC');
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center);
    }
    .layoutWeight(1)
    .height(40)
    .padding(0)
    .enabled(!this.jarvisListeningBusy)
    .backgroundColor(this.jarvisListening ? '#173344' : '#131C2B')
    .onClick((): void => this.callbacks.onToggleJarvis(!this.jarvisListening));
  }

  @Builder
  private topButton(icon: string, route: string) {
    Button() {
      Text(icon).fontSize(17).fontColor('#D8E1EF').width('100%').textAlign(TextAlign.Center);
    }
    .width(31)
    .height(34)
    .padding(0)
    .backgroundColor(route === this.currentRoute ? '#173344' : '#131C2B')
    .onClick((): void => this.callbacks.onRouteSelected(route));
  }

  @Builder
  private sectionHeader(title: string, count: string, action: () => void) {
    Row() {
      Text(title).fontSize(12).fontWeight(FontWeight.Medium).fontColor('#DCE5F1').layoutWeight(1);
      Text(count).fontSize(10).fontColor('#8292A9');
      Button('›').width(25).height(25).fontSize(18).fontColor('#8FA3BD')
        .backgroundColor('#101720').onClick(action);
    }
    .width('100%');
  }

  @Builder
  private emptyCard(label: string, action: () => void) {
    Button(label).width('100%').height(38).fontSize(11).fontColor('#80DCC0')
      .backgroundColor('#151D29').border({ width: 1, color: '#2E3A4D', radius: 9 }).onClick(action);
  }

  private selectedHost(): HostProfile | undefined {
    return this.hosts.find((host: HostProfile): boolean => host.id === this.selectedHostId) ?? this.hosts[0];
  }

  private activeAgents(): AgentPreset[] {
    const host: HostProfile | undefined = this.selectedHost();
    return host !== undefined && host.agents !== undefined && host.agents.length > 0 ? host.agents : this.agents;
  }

  private openDirectory(directory: ProjectDirectory): void {
    const host: HostProfile | undefined = this.selectedHost();
    const agent: AgentPreset | undefined = this.activeAgents().find((item: AgentPreset): boolean =>
      item.id === this.selectedAgentId) ?? this.activeAgents()[0];
    if (host !== undefined && agent !== undefined) this.callbacks.onOpenTask(host, directory, agent);
    else this.callbacks.onRouteSelected('agents');
  }
}

@Component
struct SidebarSessionEntry {
  @ObjectLink session: TerminalSessionState;
  @Prop active: boolean = false;
  @Prop callbacks: AppSidebarCallbacks = new AppSidebarCallbacks();

  build() {
    Button() {
      Row({ space: 7 }) {
        Text('●').fontSize(8).fontColor(this.sessionColor());
        AgentMark({ icon: this.session.task.agent.icon, iconSize: 20 });
        Column({ space: 2 }) {
          Text(this.session.task.displayName).fontSize(11).fontColor('#E5EDF7').maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          Text(this.session.status).fontSize(9).fontColor('#95A3B7').maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start);
      }
      .padding({ left: 8, right: 8, top: 7, bottom: 7 })
      .width('100%');
    }
    .width('100%')
    .backgroundColor(this.active ? '#1B332F' : '#151D29')
    .border({ width: 1, color: this.active ? '#78C9B2' : '#2E3A4D', radius: 9 })
    .onClick((): void => this.callbacks.onSessionSelected(this.session.task.id));
  }

  private sessionColor(): string {
    if (this.session.connectionState === 'connected') return '#80DCC0';
    if (this.session.connectionState === 'connecting') return '#82B2FF';
    return '#D5A95E';
  }
}
