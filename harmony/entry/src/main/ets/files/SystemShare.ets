import fs from '@ohos.file.fs';
import { common, Want } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { DownloadedFileRecord } from '../model/Models';

/** Hands text and files to HarmonyOS system sharing; the user chooses the destination. */
export class SystemShare {
  static async shareText(context: common.UIAbilityContext, text: string, title: string = '远程开发终端文本'): Promise<void> {
    const path: string = `${context.cacheDir}/share_${Date.now()}.txt`;
    const file: fs.File = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, text);
    } finally {
      fs.closeSync(file.fd);
    }
    await SystemShare.sharePath(context, path, 'text/plain', title, text.length);
  }

  static async shareRecord(context: common.UIAbilityContext, record: DownloadedFileRecord): Promise<void> {
    await SystemShare.sharePath(context, record.localPath, record.mimeType, record.displayName, record.sizeBytes);
  }

  static async exportRecord(context: common.UIAbilityContext, record: DownloadedFileRecord): Promise<string> {
    const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    options.newFileNames = [record.displayName];
    const pickerView: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const destinations: string[] = await pickerView.save(options);
    if (destinations.length === 0) throw new Error('未选择保存位置');
    await copySandboxFileToUri(record.localPath, destinations[0]);
    return destinations[0];
  }

  private static async sharePath(context: common.UIAbilityContext, path: string, mimeType: string,
    displayName: string, sizeBytes: number): Promise<void> {
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const nested: Want = {
      action: 'ohos.want.action.sendData',
      type: mimeType,
      parameters: { keyFd: { type: 'FD', value: file.fd } }
    };
    const outer: Want = {
      action: 'ohos.want.action.select',
      parameters: {
        'ability.picker.type': mimeType,
        'ability.picker.fileNames': [displayName],
        'ability.picker.fileSizes': [sizeBytes],
        'ability.want.params.INTENT': nested
      }
    };
    try {
      await context.startAbility(outer);
      setTimeout((): void => {
        try { fs.closeSync(file.fd); } catch (_) {}
      }, 120000);
    } catch (error) {
      fs.closeSync(file.fd);
      if (error instanceof Error) throw error;
      throw new Error(String(error));
    }
  }
}

async function copySandboxFileToUri(sourcePath: string, destinationUri: string): Promise<void> {
  const input: fs.File = await fs.open(sourcePath, fs.OpenMode.READ_ONLY);
  let output: fs.File | undefined = undefined;
  try {
    output = await fs.open(destinationUri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buffer: ArrayBuffer = new ArrayBuffer(64 * 1024);
    for (;;) {
      const count: number = fs.readSync(input.fd, buffer, { length: buffer.byteLength });
      if (count <= 0) break;
      let offset: number = 0;
      while (offset < count) {
        const written: number = fs.writeSync(output.fd, buffer, { offset, length: count - offset });
        if (written <= 0) throw new Error('无法将下载文件写入所选位置');
        offset += written;
      }
    }
  } finally {
    if (output !== undefined) fs.closeSync(output.fd);
    fs.closeSync(input.fd);
  }
}
