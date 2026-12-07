import { AgentPreset, HostProfile, ProjectDirectory } from '../model/Models';
import { moveItem } from '../management/ManagementPolicy';
import { HostEditor, HostEditorCallbacks } from '../components/HostEditor';
import { WorkspaceEditor, WorkspaceEditorCallbacks } from '../components/WorkspaceEditor';
import { RemoteFilePanel, RemoteFilePanelCallbacks } from '../files/RemoteFilePanel';
import { HostKeyChallenge } from '../ssh/SshNative';
import { hostPrivateKeyPassphraseSecret, hostPrivateKeySecret } from '../ssh/HostCredentials';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { sessionCoordinator } from '../session/SessionCoordinatorRuntime';

export class ManagePageCallbacks {
  onHostsChanged: (hosts: HostProfile[]) => void = (_hosts: HostProfile[]): void => {};
  onAgentsChanged: (agents: AgentPreset[]) => void = (_agents: AgentPreset[]): void => {};
  onOpenTask: (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset) => void =
    (_host: HostProfile, _directory: ProjectDirectory, _agent: AgentPreset): void => {};
  onHostKeyApproval: (challenge: HostKeyChallenge) => Promise<boolean> = async (): Promise<boolean> => false;
}

@Component
export struct ManagePage {
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @Prop callbacks: ManagePageCallbacks = new ManagePageCallbacks();
  @State private items: HostProfile[] = [];
  @State private showHostEditor: boolean = false;
  @State private editHost: HostProfile | undefined = undefined;
  @State private showWorkspaceEditor: boolean = false;
  @State private workspaceHost: HostProfile | undefined = undefined;
  @State private editDirectory: ProjectDirectory | undefined = undefined;
  @State private fileHost: HostProfile | undefined = undefined;
  @State private errorText: string = '';
  @State private busy: boolean = false;
  private readonly hostEditorCallbacks: HostEditorCallbacks = new HostEditorCallbacks();
  private readonly workspaceEditorCallbacks: WorkspaceEditorCallbacks = new WorkspaceEditorCallbacks();
  private readonly remoteCallbacks: RemoteFilePanelCallbacks = new RemoteFilePanelCallbacks();

  aboutToAppear(): void {
    this.items = this.hosts.slice();
    this.hostEditorCallbacks.onSave = (host: HostProfile, privateKey: string, passphrase: string): void => {
      void this.saveHost(host, privateKey, passphrase);
    };
    this.hostEditorCallbacks.onCancel = (): void => { this.showHostEditor = false; };
    this.workspaceEditorCallbacks.onSave = (host: HostProfile, directory: ProjectDirectory): void => {
      void this.saveWorkspace(host, directory);
    };
    this.workspaceEditorCallbacks.onCancel = (): void => { this.showWorkspaceEditor = false; };
    this.workspaceEditorCallbacks.onHostKeyApproval = (challenge: HostKeyChallenge): Promise<boolean> =>
      this.callbacks.onHostKeyApproval(challenge);
    this.remoteCallbacks.onClose = (): void => { this.fileHost = undefined; };
    this.remoteCallbacks.onUploaded = (remotePath: string): void => { void this.sendUploadedPath(remotePath); };
    this.remoteCallbacks.onHostKeyApproval = (challenge: HostKeyChallenge): Promise<boolean> =>
      this.callbacks.onHostKeyApproval(challenge);
  }

  build() {
    if (this.fileHost !== undefined) {
      RemoteFilePanel({ host: this.fileHost, callbacks: this.remoteCallbacks });
    } else if (this.showHostEditor) {
      HostEditor({ host: this.editHost, globalAgents: this.agents, callbacks: this.hostEditorCallbacks });
    } else if (this.showWorkspaceEditor && this.workspaceHost !== undefined) {
      WorkspaceEditor({ host: this.workspaceHost, directory: this.editDirectory,
        callbacks: this.workspaceEditorCallbacks });
    } else {
      Scroll() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text('主机与工作目录').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
              Text(`${this.items.length} 台主机 · 密码与 SSH 私钥使用系统密钥库加密保存`)
                .fontSize(10).fontColor('#91A4C0');
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start);
            Button('＋ 添加主机').fontSize(11).onClick((): void => this.beginHostEdit(undefined));
          }
          if (this.errorText.length > 0) Text(this.errorText).fontSize(11).fontColor('#F1A2A2');
          if (this.items.length === 0) {
            Text('还没有主机。添加主机后可以维护内外网 SSH 地址、工作目录和 SFTP 文件。')
              .fontSize(13).fontColor('#93A6C3').padding(14);
          }
          ForEach(this.items, (host: HostProfile, index: number) => {
            this.hostCard(host, index);
          }, (host: HostProfile): string => host.id);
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
  private hostCard(host: HostProfile, index: number) {
    Column({ space: 7 }) {
      Row({ space: 7 }) {
        Text(host.icon).fontSize(19);
        Column({ space: 2 }) {
          Text(host.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#EAF0F8');
          Text(`${host.username} · ${host.lanAddress.length > 0 ? `LAN ${host.lanAddress}:${host.lanPort}` : ''}${host.lanAddress.length > 0 && host.externalAddress.length > 0 ? ' · ' : ''}${host.externalAddress.length > 0 ? `外网 ${host.externalAddress}:${host.externalPort}` : ''}`)
            .fontSize(9).fontColor('#8FA3C0').maxLines(2);
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start);
        Button('↑').fontSize(10).enabled(index > 0).onClick((): void => { void this.reorderHost(index, -1); });
        Button('↓').fontSize(10).enabled(index < this.items.length - 1)
          .onClick((): void => { void this.reorderHost(index, 1); });
      }
      Row({ space: 6 }) {
        Button('SFTP 文件').fontSize(10).enabled(!this.busy).onClick((): void => { this.fileHost = host; });
        Button('＋目录').fontSize(10).enabled(!this.busy).onClick((): void => this.beginWorkspaceEdit(host, undefined));
        Button('编辑主机').fontSize(10).enabled(!this.busy).onClick((): void => this.beginHostEdit(host));
        Button('删除').fontSize(10).enabled(!this.busy).fontColor('#F2A3A3')
          .onClick((): void => this.confirmDeleteHost(host));
      }
      .width('100%');
      if (host.directories.length === 0) {
        Text('没有工作目录').fontSize(10).fontColor('#7185A2');
      }
      ForEach(host.directories, (directory: ProjectDirectory, directoryIndex: number) => {
        this.workspaceRow(host, directory, directoryIndex);
      }, (directory: ProjectDirectory): string => directory.id);
    }
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .width('100%')
    .backgroundColor('#111B2B')
    .border({ width: 1, color: '#26374E', radius: 10 });
  }

  @Builder
  private workspaceRow(host: HostProfile, directory: ProjectDirectory, index: number) {
    Row({ space: 6 }) {
      Text(`${directory.icon} ${directory.name}`).fontSize(10).fontColor('#CBD7E8').layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
      Text(directory.path).fontSize(9).fontColor('#7F93B1').layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
      Button('↑').fontSize(9).enabled(index > 0).onClick((): void => { void this.reorderWorkspace(host, index, -1); });
      Button('↓').fontSize(9).enabled(index < host.directories.length - 1)
        .onClick((): void => { void this.reorderWorkspace(host, index, 1); });
      Button('启动').fontSize(9).enabled(this.hostAgents(host).length > 0)
        .onClick((): void => this.openWorkspace(host, directory));
      Button('编辑').fontSize(9).onClick((): void => this.beginWorkspaceEdit(host, directory));
      Button('×').fontSize(10).fontColor('#F2A3A3')
        .onClick((): void => this.confirmDeleteWorkspace(host, directory));
    }
    .padding({ left: 4, right: 4, top: 3, bottom: 3 })
    .width('100%');
  }

  private beginHostEdit(host: HostProfile | undefined): void {
    this.errorText = '';
    this.editHost = host;
    this.showHostEditor = true;
  }

  private beginWorkspaceEdit(host: HostProfile, directory: ProjectDirectory | undefined): void {
    this.errorText = '';
    this.workspaceHost = host;
    this.editDirectory = directory;
    this.showWorkspaceEditor = true;
  }

  private hostAgents(host: HostProfile): AgentPreset[] {
    if (host.agents !== undefined && host.agents.length > 0) return host.agents;
    return this.agents;
  }

  private openWorkspace(host: HostProfile, directory: ProjectDirectory): void {
    const available: AgentPreset[] = this.hostAgents(host);
    const selected: AgentPreset | undefined = available.find((agent: AgentPreset): boolean =>
      agent.id === host.selectedAgent || agent.command === host.selectedAgent ||
      agent.command === host.selectedAgentCommand);
    const agent: AgentPreset | undefined = selected ?? available[0];
    if (agent === undefined) return;
    this.callbacks.onOpenTask(host, directory, agent);
  }

  private async saveHost(host: HostProfile, privateKey: string, passphrase: string): Promise<void> {
    this.busy = true;
    this.errorText = '';
    try {
      const previous: HostProfile | undefined = this.items.find((candidate: HostProfile): boolean => candidate.id === host.id);
      const next: HostProfile[] = previous === undefined ? [...this.items, host] :
        this.items.map((candidate: HostProfile): HostProfile => candidate.id === host.id ? host : candidate);
      await localStore.saveHosts(next);
      const account: string = localStore.activeAccountName();
      await localStore.saveSecret(account, hostPrivateKeySecret(host.id), privateKey);
      await localStore.saveSecret(account, hostPrivateKeyPassphraseSecret(host.id), passphrase);
      await sessionCoordinator.updateHostProfile(host);
      await syncCoordinator.markHostDirty(host.id);
      if (previous === undefined && host.directories.length > 0) await syncCoordinator.markWorkspaceDirty(host.id);
      this.items = next;
      this.callbacks.onHostsChanged(next);
      this.showHostEditor = false;
      await this.trySync();
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async saveWorkspace(host: HostProfile, directory: ProjectDirectory): Promise<void> {
    this.busy = true;
    try {
      const exists: boolean = host.directories.some((candidate: ProjectDirectory): boolean => candidate.id === directory.id);
      const directories: ProjectDirectory[] = exists ? host.directories.map((candidate: ProjectDirectory): ProjectDirectory =>
        candidate.id === directory.id ? directory : candidate) : [...host.directories, directory];
      const updated: HostProfile = copyHostWithDirectories(host, directories);
      const next: HostProfile[] = this.items.map((candidate: HostProfile): HostProfile =>
        candidate.id === host.id ? updated : candidate);
      await localStore.saveHosts(next);
      await syncCoordinator.markHostDirty(host.id);
      await syncCoordinator.markWorkspaceDirty(host.id);
      this.items = next;
      this.callbacks.onHostsChanged(next);
      this.showWorkspaceEditor = false;
      this.workspaceHost = undefined;
      this.errorText = '';
      await this.trySync();
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async removeWorkspace(host: HostProfile, directoryId: string): Promise<void> {
    this.busy = true;
    try {
      const directories: ProjectDirectory[] = host.directories.filter((directory: ProjectDirectory): boolean =>
        directory.id !== directoryId);
      const updated: HostProfile = copyHostWithDirectories(host, directories);
      const next: HostProfile[] = this.items.map((candidate: HostProfile): HostProfile =>
        candidate.id === host.id ? updated : candidate);
      await localStore.saveHosts(next);
      await syncCoordinator.markHostDirty(host.id);
      await syncCoordinator.markWorkspaceDirty(host.id);
      this.items = next;
      this.callbacks.onHostsChanged(next);
      this.errorText = '';
      await this.trySync();
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async reorderWorkspace(host: HostProfile, index: number, direction: number): Promise<void> {
    this.busy = true;
    try {
      const updated: HostProfile = copyHostWithDirectories(host, moveItem(host.directories, index, direction));
      const next: HostProfile[] = this.items.map((candidate: HostProfile): HostProfile =>
        candidate.id === host.id ? updated : candidate);
      await localStore.saveHosts(next);
      await syncCoordinator.markHostDirty(host.id);
      await syncCoordinator.markWorkspaceOrderDirty(host.id);
      this.items = next;
      this.callbacks.onHostsChanged(next);
      this.errorText = '';
      await this.trySync();
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async reorderHost(index: number, direction: number): Promise<void> {
    this.busy = true;
    try {
      const next: HostProfile[] = moveItem(this.items, index, direction);
      await localStore.saveHosts(next);
      this.items = next;
      this.callbacks.onHostsChanged(next);
      this.errorText = '';
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private confirmDeleteWorkspace(host: HostProfile, directory: ProjectDirectory): void {
    AlertDialog.show({
      title: '删除工作目录',
      message: `从“${host.name}”移除“${directory.name}” (${directory.path})？`,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '删除', action: (): void => { void this.removeWorkspace(host, directory.id); } }
    });
  }

  private confirmDeleteHost(host: HostProfile): void {
    const activeCount: number = sessionCoordinator.sessions.filter((state): boolean => state.task.host.id === host.id).length;
    AlertDialog.show({
      title: '删除主机',
      message: `删除“${host.name}”及其已保存的 SSH 凭据${activeCount > 0 ? `，并关闭 ${activeCount} 个本地会话` : ''}？同步成功后也会从账号配置中删除。`,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '删除', action: (): void => { void this.deleteHost(host); } }
    });
  }

  private async deleteHost(host: HostProfile): Promise<void> {
    this.errorText = '';
    this.busy = true;
    try {
      for (const session of sessionCoordinator.sessions) {
        if (session.task.host.id === host.id) await sessionCoordinator.close(session.task.id, false);
      }
      const next: HostProfile[] = this.items.filter((candidate: HostProfile): boolean => candidate.id !== host.id);
      await localStore.saveHosts(next);
      const account: string = localStore.activeAccountName();
      await localStore.removeSecret(account, hostPrivateKeySecret(host.id));
      await localStore.removeSecret(account, hostPrivateKeyPassphraseSecret(host.id));
      await syncCoordinator.markHostDeleted(host.id);
      this.items = next;
      this.callbacks.onHostsChanged(next);
      await this.trySync();
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async sendUploadedPath(remotePath: string): Promise<void> {
    const sessionId: string = sessionCoordinator.activeSessionId;
    if (sessionId.length === 0) return;
    const session = sessionCoordinator.sessions.find((candidate): boolean =>
      candidate.task.id === sessionId && this.fileHost !== undefined && candidate.task.host.id === this.fileHost.id);
    if (session === undefined) return;
    try {
      await sessionCoordinator.send(sessionId, remotePath);
      this.errorText = `已将远端路径输入当前会话：${remotePath}`;
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    }
  }

  private async trySync(): Promise<void> {
    try {
      await syncCoordinator.syncNow();
    } catch (_) {
      // The durable queue remains available for the next online sync or account login.
    }
  }
}

function copyHostWithDirectories(host: HostProfile, directories: ProjectDirectory[]): HostProfile {
  return {
    id: host.id,
    name: host.name,
    address: host.address,
    port: host.port,
    username: host.username,
    password: host.password,
    icon: host.icon,
    directories,
    syncFingerprint: host.syncFingerprint,
    syncId: host.syncId,
    lanAddress: host.lanAddress,
    externalAddress: host.externalAddress,
    legacyAddress: host.legacyAddress,
    lanPort: host.lanPort,
    externalPort: host.externalPort,
    agents: host.agents,
    selectedAgent: host.selectedAgent,
    selectedAgentCommand: host.selectedAgentCommand,
    legacyKeys: host.legacyKeys,
    syncDeleted: host.syncDeleted,
    syncCanonicalId: host.syncCanonicalId
  };
}
