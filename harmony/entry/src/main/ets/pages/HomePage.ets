import { AgentPreset, HostProfile, ProjectDirectory } from '../model/Models';

export class HomePageCallbacks {
  onOpenWorkspace: () => void = (): void => {};
  onManageHosts: () => void = (): void => {};
  onOpenTask: (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset) => void =
    (_host: HostProfile, _directory: ProjectDirectory, _agent: AgentPreset): void => {};
}

@Component
export struct HomePage {
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @Prop activeSessionCount: number = 0;
  @Prop callbacks: HomePageCallbacks = new HomePageCallbacks();

  build() {
    Scroll() {
      Column({ space: 18 }) {
        Column({ space: 8 }) {
          Text('远程开发工作区')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F3F6FC');
          Text('连接服务器，在手机和平板上继续终端开发。')
            .fontSize(14)
            .fontColor('#9FAFC8');
          Row({ space: 8 }) {
            Button(`活动会话 ${this.activeSessionCount}`)
              .fontSize(12)
              .onClick((): void => this.callbacks.onOpenWorkspace());
            Button('管理主机')
              .fontSize(12)
              .onClick((): void => this.callbacks.onManageHosts());
          }
        }
        .alignItems(HorizontalAlign.Start)
        .padding(20)
        .width('100%')
        .backgroundColor('#111D30')
        .border({ width: 1, color: '#263852', radius: 14 });

        if (this.hosts.length === 0) {
          Column({ space: 10 }) {
            Text('还没有配置主机').fontSize(18).fontColor('#E6EDF7');
            Text('先打开“主机管理”添加服务器、工作目录和凭据。').fontSize(13).fontColor('#9AAAC4');
            Button('打开主机管理').onClick((): void => this.callbacks.onManageHosts());
          }
          .alignItems(HorizontalAlign.Start)
          .padding(18)
          .width('100%')
          .backgroundColor('#0F1828')
          .border({ width: 1, color: '#26344B', radius: 12 });
        }

        ForEach(this.hosts, (host: HostProfile) => {
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text(host.icon.length > 0 ? host.icon : '⌘').fontSize(18);
              Column({ space: 2 }) {
                Text(host.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor('#E5EDF7');
                Text(`${host.username}@${host.lanAddress.length > 0 ? host.lanAddress : host.externalAddress}`)
                  .fontSize(11).fontColor('#94A6C1');
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1);
            }
            if (host.directories.length === 0) {
              Text('此主机还没有工作目录，请在主机管理中添加。').fontSize(12).fontColor('#D5A95E');
            }
            ForEach(host.directories, (directory: ProjectDirectory) => {
              Column({ space: 6 }) {
                Row({ space: 7 }) {
                  Text(directory.icon.length > 0 ? directory.icon : '📁').fontSize(15);
                  Column({ space: 2 }) {
                    Text(directory.name).fontSize(14).fontColor('#D9E4F3');
                    Text(directory.path).fontSize(10).fontColor('#879BB6').maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis });
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1);
                }
                Row({ space: 5 }) {
                  ForEach(this.hostAgents(host), (agent: AgentPreset) => {
                    Button(`新建 · ${agent.name}`)
                      .fontSize(10)
                      .height(32)
                      .onClick((): void => this.callbacks.onOpenTask(host, directory, agent));
                  }, (agent: AgentPreset): string => agent.id);
                }
                .width('100%');
              }
              .alignItems(HorizontalAlign.Start)
              .padding(10)
              .width('100%')
              .backgroundColor('#111A2B')
              .border({ width: 1, color: '#26364D', radius: 9 });
            }, (directory: ProjectDirectory): string => directory.id);
          }
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .width('100%')
          .backgroundColor('#0F1828')
          .border({ width: 1, color: '#26344B', radius: 12 });
        }, (host: HostProfile): string => host.id);

        if (this.hosts.length > 0 && this.agents.length === 0) {
          Text('没有可用 Agent，请在 Agent 管理中添加。').fontSize(12).fontColor('#D5A95E');
        }
      }
      .padding(16)
      .width('100%');
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  private hostAgents(host: HostProfile): AgentPreset[] {
    if (host.agents !== undefined && host.agents.length > 0) return host.agents;
    return this.agents;
  }
}
