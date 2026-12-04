import fs from '@ohos.file.fs';
import fileUri from '@ohos.file.fileuri';
import webview from '@ohos.web.webview';
import { DownloadedFileRecord } from '../model/Models';
import { previewMimeType } from './RemoteFilePolicy';

export type PreviewKind = 'image' | 'text' | 'html' | 'pdf';

export interface FilePreviewDocument {
  record: DownloadedFileRecord;
  mimeType: string;
  kind: PreviewKind;
  text: string;
}

/** Loads supported local download formats for the native preview panel. */
export class FilePreview {
  static async open(record: DownloadedFileRecord): Promise<FilePreviewDocument> {
    const mimeType: string = previewMimeType(record.displayName, record.sizeBytes);
    if (mimeType.length === 0) throw new Error('此文件类型或大小暂不支持预览');
    let kind: PreviewKind = 'text';
    if (mimeType.startsWith('image/')) kind = 'image';
    else if (mimeType === 'text/html') kind = 'html';
    else if (mimeType === 'application/pdf') kind = 'pdf';
    const text: string = kind === 'text' ? await fs.readText(record.localPath) : '';
    return { record, mimeType, kind, text };
  }
}

export class FilePreviewCallbacks {
  onClose: () => void = (): void => {};
}

@Component
export struct FilePreviewPanel {
  @Prop record: DownloadedFileRecord;
  @Prop callbacks: FilePreviewCallbacks = new FilePreviewCallbacks();
  @State private kind: PreviewKind = 'text';
  @State private mimeType: string = '';
  @State private previewText: string = '';
  @State private loadError: string = '';
  private readonly webController: webview.WebviewController = new webview.WebviewController();

  aboutToAppear(): void {
    void this.loadDocument();
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.record.displayName).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#E7EEF8')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
          Text(`${this.mimeType || this.record.mimeType} · ${formatBytes(this.record.sizeBytes)}`)
            .fontSize(10).fontColor('#91A4C0');
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start);
        Button('关闭').fontSize(11).height(32).onClick((): void => this.callbacks.onClose());
      }
      .width('100%');

      if (this.loadError.length > 0) {
        Text(this.loadError).fontSize(13).fontColor('#F1A2A2');
      } else if (this.kind === 'image') {
        Image(fileUri.getUriFromPath(this.record.localPath))
          .width('100%').height('100%').objectFit(ImageFit.Contain);
      } else if (this.kind === 'text') {
        Scroll() {
          Text(this.previewText)
            .fontSize(12)
            .fontColor('#D5DFEE')
            .fontFamily('monospace')
            .width('100%');
        }
        .width('100%')
        .layoutWeight(1);
      } else {
        Web({ src: fileUri.getUriFromPath(this.record.localPath), controller: this.webController })
          .width('100%')
          .layoutWeight(1);
      }
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor('#0B1020');
  }

  private async loadDocument(): Promise<void> {
    try {
      const document: FilePreviewDocument = await FilePreview.open(this.record);
      this.kind = document.kind;
      this.mimeType = document.mimeType;
      this.previewText = document.text;
    } catch (error) {
      this.loadError = error instanceof Error ? error.message : String(error);
    }
  }
}

function formatBytes(value: number): string {
  if (value < 1024) return `${value} B`;
  if (value < 1024 * 1024) return `${(value / 1024).toFixed(1)} KB`;
  return `${(value / (1024 * 1024)).toFixed(1)} MB`;
}
