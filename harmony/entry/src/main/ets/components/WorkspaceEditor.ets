import { HostProfile, ProjectDirectory } from '../model/Models';
import { normalizeWorkspace } from '../management/ManagementPolicy';
import { HostKeyApproval } from '../ssh/SshNative';
import { RemoteFilePanel, RemoteFilePanelCallbacks } from '../files/RemoteFilePanel';
import { DARK_TEXT_INPUT } from './DarkTextInputModifier';

export class WorkspaceEditorCallbacks {
  onSave: (host: HostProfile, directory: ProjectDirectory) => void =
    (_host: HostProfile, _directory: ProjectDirectory): void => {};
  onCancel: () => void = (): void => {};
  onHostKeyApproval: HostKeyApproval = async (): Promise<boolean> => false;
}

@Component
export struct WorkspaceEditor {
  @Prop host: HostProfile;
  @Prop directory: ProjectDirectory | undefined = undefined;
  @Prop callbacks: WorkspaceEditorCallbacks = new WorkspaceEditorCallbacks();
  @State private name: string = '';
  @State private path: string = '';
  @State private icon: string = '📁';
  @State private showRemotePicker: boolean = false;
  @State private errorText: string = '';
  private readonly remoteCallbacks: RemoteFilePanelCallbacks = new RemoteFilePanelCallbacks();

  aboutToAppear(): void {
    this.name = this.directory?.name ?? '';
    this.path = this.directory?.path ?? '';
    this.icon = this.directory?.icon ?? '📁';
    this.remoteCallbacks.onClose = (): void => { this.showRemotePicker = false; };
    this.remoteCallbacks.onDirectorySelected = (path: string): void => {
      this.path = path;
      this.showRemotePicker = false;
    };
    this.remoteCallbacks.onHostKeyApproval = (challenge): Promise<boolean> => this.callbacks.onHostKeyApproval(challenge);
  }

  build() {
    if (this.showRemotePicker) {
      RemoteFilePanel({
        host: this.host,
        selectDirectoryOnly: true,
        callbacks: this.remoteCallbacks
      });
    } else {
      Scroll() {
        Column({ space: 10 }) {
          Text(this.directory === undefined ? '添加工作目录' : '编辑工作目录')
            .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
          TextInput({ text: this.name, placeholder: '显示名称' }).attributeModifier(DARK_TEXT_INPUT)
            .onChange((value: string): void => { this.name = value; });
          Row({ space: 7 }) {
            TextInput({ text: this.path, placeholder: '远端绝对路径，例如 /srv/work 或 ~/work' }).attributeModifier(DARK_TEXT_INPUT)
              .layoutWeight(1)
              .onChange((value: string): void => { this.path = value; });
            Button('浏览远端').fontSize(11).onClick((): void => { this.showRemotePicker = true; });
          }
          TextInput({ text: this.icon, placeholder: '图标' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.icon = value; });
          Text('路径必须使用 / 开头的绝对路径或 ~/ 开头的用户目录路径。')
            .fontSize(10).fontColor('#879BB6');
          if (this.errorText.length > 0) Text(this.errorText).fontSize(12).fontColor('#F0A1A1');
          Row({ space: 8 }) {
            Button('保存目录').onClick((): void => this.save());
            Button('取消').onClick((): void => this.callbacks.onCancel());
          }
        }
        .alignItems(HorizontalAlign.Start)
        .padding(18)
        .width('100%');
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0B1020');
    }
  }

  private save(): void {
    try {
      const normalized: ProjectDirectory = normalizeWorkspace({
        id: this.directory?.id ?? createId(), name: this.name, path: this.path, icon: this.icon
      });
      this.errorText = '';
      this.callbacks.onSave(this.host, normalized);
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    }
  }
}

function createId(): string {
  return `${Date.now()}_${Math.floor(Math.random() * 1000000)}`;
}
