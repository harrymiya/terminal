import { AgentPreset, HostProfile, defaultAgentPresets } from '../model/Models';
import { moveItem } from '../management/ManagementPolicy';
import { AgentEditor, AgentEditorCallbacks } from '../components/AgentEditor';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { AgentMark } from '../components/AgentMark';

export class AgentsPageCallbacks {
  onAgentsChanged: (agents: AgentPreset[]) => void = (_agents: AgentPreset[]): void => {};
  onHostsChanged: (hosts: HostProfile[]) => void = (_hosts: HostProfile[]): void => {};
}

@Component
export struct AgentsPage {
  @Prop agents: AgentPreset[] = [];
  @Prop callbacks: AgentsPageCallbacks = new AgentsPageCallbacks();
  @State private items: AgentPreset[] = [];
  @State private showEditor: boolean = false;
  @State private editAgent: AgentPreset | undefined = undefined;
  @State private errorText: string = '';
  @State private busy: boolean = false;
  private readonly editorCallbacks: AgentEditorCallbacks = new AgentEditorCallbacks();

  aboutToAppear(): void {
    this.items = this.agents.length > 0 ? this.agents.slice() : defaultAgentPresets();
    this.editorCallbacks.onSave = (agent: AgentPreset): void => { void this.save(agent); };
    this.editorCallbacks.onCancel = (): void => { this.showEditor = false; };
  }

  build() {
    if (this.showEditor) {
      AgentEditor({ agent: this.editAgent, callbacks: this.editorCallbacks });
    } else {
      Scroll() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text('Agent 管理').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
              Text('管理全局启动器；主机可单独选择其中的 Agent。')
                .fontSize(10).fontColor('#91A4C0');
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start);
            Button('＋ 添加').fontSize(11).fontColor('#A3E7D0').backgroundColor('#1D3A34')
              .onClick((): void => this.beginEdit(undefined));
          }
          if (this.errorText.length > 0) Text(this.errorText).fontSize(11).fontColor('#F1A2A2');
          ForEach(this.items, (agent: AgentPreset, index: number) => {
            this.agentCard(agent, index);
          }, (agent: AgentPreset): string => agent.id);
        }
        .alignItems(HorizontalAlign.Start)
        .padding(14)
        .width('100%');
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0B1020');
    }
  }

  @Builder
  private agentCard(agent: AgentPreset, index: number) {
    Row({ space: 8 }) {
      AgentMark({ icon: agent.icon, iconSize: 26 });
      Column({ space: 3 }) {
        Text(agent.name).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#EAF0F8');
        Text(agent.command).fontSize(10).fontColor('#91A4C0').maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start);
      Button('↑').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
        .enabled(index > 0).onClick((): void => { void this.reorder(index, -1); });
      Button('↓').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
        .enabled(index < this.items.length - 1)
        .onClick((): void => { void this.reorder(index, 1); });
      Button('编辑').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
        .onClick((): void => this.beginEdit(agent));
      Button('删除').fontSize(10).fontColor('#F2A3A3').backgroundColor('#3A2028')
        .onClick((): void => this.confirmDelete(agent));
    }
    .padding(12)
    .width('100%')
    .backgroundColor('#111B2B')
    .border({ width: 1, color: '#26374E', radius: 10 });
  }

  private beginEdit(agent: AgentPreset | undefined): void {
    this.errorText = '';
    this.editAgent = agent;
    this.showEditor = true;
  }

  private async save(agent: AgentPreset): Promise<void> {
    this.busy = true;
    this.errorText = '';
    try {
      const exists: boolean = this.items.some((candidate: AgentPreset): boolean => candidate.id === agent.id);
      const next: AgentPreset[] = exists ? this.items.map((candidate: AgentPreset): AgentPreset =>
        candidate.id === agent.id ? agent : candidate) : [...this.items, agent];
      await localStore.saveAgents(next);
      await syncCoordinator.markAgentsDirty();
      this.items = next;
      this.callbacks.onAgentsChanged(next);
      this.showEditor = false;
      await this.trySync();
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async reorder(index: number, direction: number): Promise<void> {
    this.items = moveItem(this.items, index, direction);
    await localStore.saveAgents(this.items);
    await syncCoordinator.markAgentsDirty();
    this.callbacks.onAgentsChanged(this.items);
    await this.trySync();
  }

  private confirmDelete(agent: AgentPreset): void {
    AlertDialog.show({
      title: '删除 Agent',
      message: `删除“${agent.name}”配置？使用该 Agent 的主机配置也会同步移除这项覆盖。`,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '删除', action: (): void => { void this.removeAgent(agent); } }
    });
  }

  private async removeAgent(agent: AgentPreset): Promise<void> {
    this.errorText = '';
    this.busy = true;
    try {
      const nextAgents: AgentPreset[] = this.items.filter((candidate: AgentPreset): boolean => candidate.id !== agent.id);
      if (nextAgents.length === 0) throw new Error('至少保留一个 Agent');
      await localStore.saveAgents(nextAgents);
      await syncCoordinator.markAgentsDirty();
      const hosts: HostProfile[] = await localStore.loadHosts();
      let hostsChanged: boolean = false;
      for (const host of hosts) {
        const current: AgentPreset[] | undefined = host.agents;
        if (current === undefined || !current.some((candidate: AgentPreset): boolean => candidate.id === agent.id)) continue;
        host.agents = current.filter((candidate: AgentPreset): boolean => candidate.id !== agent.id);
        if (host.agents.length === 0) host.agents = undefined;
        await syncCoordinator.markHostDirty(host.id);
        hostsChanged = true;
      }
      if (hostsChanged) {
        await localStore.saveHosts(hosts);
        this.callbacks.onHostsChanged(hosts);
      }
      this.items = nextAgents;
      this.callbacks.onAgentsChanged(nextAgents);
      await this.trySync();
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async trySync(): Promise<void> {
    try {
      await syncCoordinator.syncNow();
    } catch (_) {
      // Local edits stay queued when the device is offline or not authenticated.
    }
  }
}
