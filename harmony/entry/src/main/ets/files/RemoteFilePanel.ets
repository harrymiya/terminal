import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { DownloadedFileRecord, HostProfile } from '../model/Models';
import { HostKeyApproval, HostKeyChallenge, SshNative } from '../ssh/SshNative';
import { localStore } from '../storage/LocalStore';
import { RemoteFileBrowser, RemoteFileEntry, RemoteFileListing } from './RemoteFileBrowser';
import { FileTransferProgress, RemoteFileTransfer } from './RemoteFileTransfer';
import { FilePreviewCallbacks, FilePreviewPanel } from './FilePreview';
import { SystemShare } from './SystemShare';
import { previewMimeType } from './RemoteFilePolicy';
import { DARK_TEXT_INPUT } from '../components/DarkTextInputModifier';

export class RemoteFilePanelCallbacks {
  onClose: () => void = (): void => {};
  onDirectorySelected: (path: string) => void = (_path: string): void => {};
  onUploaded: (remotePath: string) => void = (_remotePath: string): void => {};
  onHostKeyApproval: HostKeyApproval = async (_challenge: HostKeyChallenge): Promise<boolean> => false;
}

@Component
export struct RemoteFilePanel {
  @Prop host: HostProfile;
  @Prop selectDirectoryOnly: boolean = false;
  @Prop callbacks: RemoteFilePanelCallbacks = new RemoteFilePanelCallbacks();
  @State private currentPath: string = '';
  @State private pathDraft: string = '';
  @State private entries: RemoteFileEntry[] = [];
  @State private selectedFile: RemoteFileEntry | undefined = undefined;
  @State private downloadedRecord: DownloadedFileRecord | undefined = undefined;
  @State private showPreview: boolean = false;
  @State private progressText: string = '';
  @State private errorText: string = '';
  @State private busy: boolean = false;
  @State private isLoading: boolean = false;
  private browser: RemoteFileBrowser | undefined = undefined;
  private transfer: RemoteFileTransfer | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private readonly previewCallbacks: FilePreviewCallbacks = new FilePreviewCallbacks();

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ssh: SshNative = new SshNative(localStore);
    this.browser = new RemoteFileBrowser(localStore, ssh, (challenge: HostKeyChallenge): Promise<boolean> =>
      this.callbacks.onHostKeyApproval(challenge));
    this.transfer = new RemoteFileTransfer(localStore, ssh, this.browser, this.context);
    void this.reload('');
  }

  build() {
    if (this.showPreview && this.downloadedRecord !== undefined) {
      FilePreviewPanel({ record: this.downloadedRecord, callbacks: this.previewCallbacks });
    } else {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.selectDirectoryOnly ? '选择远端工作目录' : 'SFTP 远端文件')
              .fontSize(17).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
            Text(`${this.host.username}@${this.host.name}`)
              .fontSize(10).fontColor('#91A4C0');
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start);
          Button('关闭').fontSize(11).height(32).onClick((): void => this.callbacks.onClose());
        }
        Row({ space: 6 }) {
          Button('上级').fontSize(10).height(34).enabled(!this.busy && !this.isLoading)
            .onClick((): void => { void this.reload(parentPath(this.currentPath)); });
          TextInput({ text: this.pathDraft, placeholder: '输入远端绝对路径或 ~' }).attributeModifier(DARK_TEXT_INPUT)
            .layoutWeight(1)
            .onChange((value: string): void => { this.pathDraft = value; });
          Button('前往').fontSize(10).height(34).enabled(!this.busy && !this.isLoading)
            .onClick((): void => { void this.reload(this.pathDraft); });
        }
        Text(this.currentPath).fontSize(10).fontColor('#28D7D0').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
        if (this.errorText.length > 0) Text(this.errorText).fontSize(11).fontColor('#F0A1A1');
        if (this.progressText.length > 0) Text(this.progressText).fontSize(10).fontColor('#9AB0CC');

        if (this.selectDirectoryOnly) {
          Button(`选择此目录 · ${this.currentPath || '读取中'}`)
            .width('100%').enabled(this.currentPath.length > 0 && !this.isLoading)
            .onClick((): void => this.callbacks.onDirectorySelected(this.currentPath));
        } else {
          Row({ space: 7 }) {
            Button('上传文件/图片').fontSize(10).enabled(!this.busy && !this.isLoading)
              .onClick((): void => { void this.pickAndUpload(); });
            Button('下载选中文件').fontSize(10)
              .enabled(this.selectedFile !== undefined && !this.selectedFile.directory && !this.busy && !this.isLoading)
              .onClick((): void => { void this.downloadSelected(); });
          }
          .width('100%');
        }

        Scroll() {
          Column({ space: 4 }) {
            if (this.isLoading) Text('正在读取远端目录…').fontSize(12).fontColor('#9AAAC4');
            ForEach(this.entries, (entry: RemoteFileEntry) => {
              Row({ space: 8 }) {
                Text(entry.directory ? '📁' : (entry.symbolicLink ? '↗' : '📄')).fontSize(15);
                Column({ space: 2 }) {
                  Text(entry.name).fontSize(12).fontColor('#E2EAF6').maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis });
                  Text(entry.directory ? '目录' : formatBytes(entry.size)).fontSize(9).fontColor('#8599B5');
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start);
                if (this.selectedFile?.path === entry.path && !entry.directory) Text('已选')
                  .fontSize(9).fontColor('#28D7D0');
              }
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .width('100%')
              .backgroundColor(this.selectedFile?.path === entry.path ? '#183042' : '#101A2A')
              .border({ width: 1, color: '#26374E', radius: 8 })
              .onClick((): void => this.selectEntry(entry));
            }, (entry: RemoteFileEntry): string => entry.path);
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%');
        }
        .layoutWeight(1)
        .width('100%');

        if (this.downloadedRecord !== undefined) this.downloadActions();
      }
      .padding(12)
      .width('100%')
      .height('100%')
      .backgroundColor('#0B1020');
    }
  }

  @Builder
  private downloadActions() {
    if (this.downloadedRecord !== undefined) {
      Column({ space: 6 }) {
        Text(`已下载：${this.downloadedRecord.displayName}`).fontSize(11).fontColor('#52C8A0');
        Row({ space: 6 }) {
          if (previewMimeType(this.downloadedRecord.displayName, this.downloadedRecord.sizeBytes).length > 0) {
            Button('预览').fontSize(10).onClick((): void => {
              this.previewCallbacks.onClose = (): void => { this.showPreview = false; };
              this.showPreview = true;
            });
          }
          Button('分享').fontSize(10).onClick((): void => { void this.shareDownloaded(); });
          Button('另存到文件').fontSize(10).onClick((): void => { void this.exportDownloaded(); });
          Button('返回列表').fontSize(10).onClick((): void => { this.downloadedRecord = undefined; });
        }
      }
      .width('100%');
    }
  }

  private async reload(path: string): Promise<void> {
    if (this.browser === undefined) return;
    this.isLoading = true;
    this.errorText = '';
    this.selectedFile = undefined;
    try {
      const listing: RemoteFileListing = await this.browser.list(this.host, path);
      this.currentPath = listing.path;
      this.pathDraft = listing.path;
      this.entries = listing.entries;
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.isLoading = false;
    }
  }

  private selectEntry(entry: RemoteFileEntry): void {
    if (this.busy || this.isLoading) return;
    if (entry.directory) {
      void this.reload(entry.path);
      return;
    }
    this.selectedFile = entry;
  }

  private async pickAndUpload(): Promise<void> {
    if (this.context === undefined || this.transfer === undefined) return;
    this.busy = true;
    this.errorText = '';
    this.progressText = '';
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['图片|.png,.jpg,.jpeg,.gif,.webp,.bmp', '文件|.*'];
      const pickerView: picker.DocumentViewPicker = new picker.DocumentViewPicker(this.context);
      const uris: string[] = await pickerView.select(options);
      if (uris.length === 0) return;
      const uri: string = uris[0];
      const progress: FileTransferProgress = (transferred: number, total: number): void => {
        this.progressText = total > 0 ? `上传中 ${formatBytes(transferred)} / ${formatBytes(total)}` :
          `上传中 ${formatBytes(transferred)}`;
      };
      const remotePath: string = await this.transfer.upload(this.host, uri, progress);
      this.progressText = `已上传到 ${remotePath}`;
      this.callbacks.onUploaded(remotePath);
      void this.reload(this.currentPath);
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async downloadSelected(): Promise<void> {
    if (this.transfer === undefined || this.selectedFile === undefined) return;
    this.busy = true;
    this.errorText = '';
    this.progressText = '';
    try {
      const progress: FileTransferProgress = (transferred: number, total: number): void => {
        this.progressText = total > 0 ? `下载中 ${formatBytes(transferred)} / ${formatBytes(total)}` :
          `下载中 ${formatBytes(transferred)}`;
      };
      this.downloadedRecord = await this.transfer.download(this.host, this.selectedFile.path, progress);
      this.progressText = `已完成并通过字节数校验 · ${formatBytes(this.downloadedRecord.sizeBytes)}`;
      this.previewCallbacks.onClose = (): void => { this.showPreview = false; };
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.busy = false;
    }
  }

  private async shareDownloaded(): Promise<void> {
    if (this.context === undefined || this.downloadedRecord === undefined) return;
    try {
      await SystemShare.shareRecord(this.context, this.downloadedRecord);
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    }
  }

  private async exportDownloaded(): Promise<void> {
    if (this.context === undefined || this.downloadedRecord === undefined) return;
    try {
      const uri: string = await SystemShare.exportRecord(this.context, this.downloadedRecord);
      this.progressText = `已保存：${uri}`;
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    }
  }
}

function parentPath(path: string): string {
  if (path.length === 0 || path === '/') return '/';
  const normalized: string = path.replace(/\/+$/g, '');
  const index: number = normalized.lastIndexOf('/');
  return index <= 0 ? '/' : normalized.slice(0, index);
}

function formatBytes(value: number): string {
  if (value < 1024) return `${value} B`;
  if (value < 1024 * 1024) return `${(value / 1024).toFixed(1)} KB`;
  return `${(value / (1024 * 1024)).toFixed(1)} MB`;
}
