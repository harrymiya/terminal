import fs from '@ohos.file.fs';
import fileUri from '@ohos.file.fileuri';
import util from '@ohos.util';
import { common } from '@kit.AbilityKit';
import { DownloadedFileRecord, HostProfile } from '../model/Models';
import { RemoteFileBrowser } from './RemoteFileBrowser';
import { cleanRemoteFileName, isAllowedUploadSize, previewMimeType, uploadTargetPath, verifyDownloadedBytes } from './RemoteFilePolicy';
import { LocalStore } from '../storage/LocalStore';
import { SshNative } from '../ssh/SshNative';

export type FileTransferProgress = (transferredBytes: number, totalBytes: number) => void;

/** Transfers picked documents to SFTP and stores verified downloads in the app sandbox. */
export class RemoteFileTransfer {
  private readonly store: LocalStore;
  private readonly ssh: SshNative;
  private readonly browser: RemoteFileBrowser;
  private readonly context: common.UIAbilityContext;

  constructor(store: LocalStore, ssh: SshNative, browser: RemoteFileBrowser, context: common.UIAbilityContext) {
    this.store = store;
    this.ssh = ssh;
    this.browser = browser;
    this.context = context;
  }

  async upload(host: HostProfile, localUri: string,
    onProgress: FileTransferProgress = (_transferred: number, _total: number): void => {}): Promise<string> {
    const fileName: string = cleanRemoteFileName(lastPathSegment(localUri));
    const temporaryPath: string = `${this.context.cacheDir}/upload_${Date.now()}_${fileName}`;
    const sizeBytes: number = await copyUriToSandbox(localUri, temporaryPath);
    if (!isAllowedUploadSize(sizeBytes)) {
      await removeFileIfPresent(temporaryPath);
      throw new Error('单个文件必须大于 0 且不超过 20 MiB');
    }
    try {
      const targetPath: string = await this.browser.withConnection(host, async (connectionId: number): Promise<string> => {
        const homeListing = await this.ssh.exec(connectionId, 'printf %s "$HOME"', '', 10000);
        const homePath: string = homeListing.stdout.trim();
        if (homeListing.exitCode !== 0 || !homePath.startsWith('/')) throw new Error('无法确定远端用户目录');
        const destination: string = uploadTargetPath(homePath, fileName);
        const created = await this.ssh.exec(connectionId, 'mkdir -p -- "$HOME/.remote-dev-terminal"', '', 15000);
        if (created.exitCode !== 0) throw new Error(`无法创建远端上传目录：${created.stderr.trim()}`);
        await this.ssh.upload(connectionId, temporaryPath, destination,
          (transferred: number, total: number): void => onProgress(transferred, total > 0 ? total : sizeBytes));
        return destination;
      });
      return targetPath;
    } finally {
      await removeFileIfPresent(temporaryPath);
    }
  }

  async download(host: HostProfile, remotePath: string,
    onProgress: FileTransferProgress = (_transferred: number, _total: number): void => {}): Promise<DownloadedFileRecord> {
    if (!remotePath.startsWith('/')) throw new Error('远端文件路径无效');
    const remoteName: string = cleanRemoteFileName(lastPathSegment(remotePath));
    const directory: string = remotePath.slice(0, remotePath.lastIndexOf('/')) || '/';
    const listing = await this.browser.list(host, directory);
    const remoteEntry = listing.entries.find((entry): boolean => entry.path === remotePath);
    if (remoteEntry === undefined || remoteEntry.directory) throw new Error('远端文件不存在或不是普通文件');

    const downloadDirectory: string = `${this.context.filesDir}/RemoteDevTerminal`;
    fs.mkdirSync(downloadDirectory, true);
    const localPath: string = `${downloadDirectory}/${Date.now()}_${remoteName}`;
    let transferred: number = 0;
    try {
      await this.browser.withConnection(host, async (connectionId: number): Promise<void> => {
        await this.ssh.download(connectionId, remotePath, localPath, (current: number, total: number): void => {
          transferred = current;
          onProgress(current, total > 0 ? total : remoteEntry.size);
        });
      });
      const actualBytes: number = fs.statSync(localPath).size;
      if (remoteEntry.size > 0 || actualBytes === 0) verifyDownloadedBytes(remoteEntry.size, actualBytes);
      if (transferred > 0) verifyDownloadedBytes(transferred, actualBytes);
      const record: DownloadedFileRecord = {
        id: util.generateRandomUUID(),
        hostName: host.name,
        remotePath,
        localPath,
        uri: fileUri.getUriFromPath(localPath),
        displayName: remoteName,
        mimeType: previewMimeType(remoteName, actualBytes) || 'application/octet-stream',
        sizeBytes: actualBytes,
        downloadedAt: Date.now()
      };
      await this.store.saveDownloadedFile(record);
      onProgress(actualBytes, actualBytes);
      return record;
    } catch (error) {
      await removeFileIfPresent(localPath);
      if (error instanceof Error) throw error;
      throw new Error(String(error));
    }
  }
}

export async function copyUriToSandbox(sourceUri: string, destinationPath: string): Promise<number> {
  const input: fs.File = await fs.open(sourceUri, fs.OpenMode.READ_ONLY);
  let output: fs.File | undefined = undefined;
  try {
    const sourceStat: fs.Stat = fs.statSync(input.fd);
    if (!isAllowedUploadSize(sourceStat.size)) throw new Error('单个文件必须大于 0 且不超过 20 MiB');
    output = fs.openSync(destinationPath, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buffer: ArrayBuffer = new ArrayBuffer(64 * 1024);
    let copied: number = 0;
    for (;;) {
      const count: number = fs.readSync(input.fd, buffer, { length: buffer.byteLength });
      if (count <= 0) break;
      let offset: number = 0;
      while (offset < count) {
        const written: number = fs.writeSync(output.fd, buffer, { offset, length: count - offset });
        if (written <= 0) throw new Error('无法复制待上传文件');
        offset += written;
      }
      copied += count;
    }
    return copied;
  } finally {
    if (output !== undefined) fs.closeSync(output.fd);
    fs.closeSync(input.fd);
  }
}

async function removeFileIfPresent(path: string): Promise<void> {
  try { await fs.unlink(path); } catch (_) {}
}

function lastPathSegment(value: string): string {
  const withoutQuery: string = value.split('?')[0];
  const segments: string[] = withoutQuery.replace(/\\/g, '/').split('/');
  const segment: string = segments[segments.length - 1] ?? 'upload.bin';
  try { return decodeURIComponent(segment); } catch (_) { return segment; }
}
