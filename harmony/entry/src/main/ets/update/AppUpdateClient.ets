import common from '@ohos.app.ability.common';
import cryptoFramework from '@ohos.security.cryptoFramework';
import fs from '@ohos.file.fs';
import http from '@ohos.net.http';
import request from '@ohos.request';
import { HarmonyAppUpdate, httpsHost, isHapDownloadUrl, isLatestHarmonyManifest, parseHarmonyUpdateManifest } from './UpdatePolicy';

const MAX_ARTIFACT_BYTES: number = 500 * 1024 * 1024;

/** Harmony update transport accepts only a signed HAP from the manifest origin. */
export class AppUpdateClient {
  private downloadTask: request.DownloadTask | undefined = undefined;

  async check(manifestUrl: string, bundleName: string, currentVersionCode: number): Promise<HarmonyAppUpdate | undefined> {
    const manifestHost: string | undefined = httpsHost(manifestUrl);
    if (manifestHost === undefined) throw new Error('更新清单必须使用 HTTPS');
    const separator: string = manifestUrl.includes('?') ? '&' : '?';
    const url: string = `${manifestUrl}${separator}platform=harmony&bundle=${encodeURIComponent(bundleName)}&version_code=${currentVersionCode}`;
    const client: http.HttpRequest = http.createHttp();
    try {
      const response: http.HttpResponse = await client.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 10000,
        readTimeout: 30000,
        header: { 'Accept': 'application/json', 'Cache-Control': 'no-cache' }
      });
      if (response.responseCode < 200 || response.responseCode >= 300) throw new Error(`版本检查失败（HTTP ${response.responseCode}）`);
      const body: string = typeof response.result === 'string' ? response.result : '';
      const update: HarmonyAppUpdate | undefined = parseHarmonyUpdateManifest(body, currentVersionCode, bundleName, manifestHost);
      if (body.length === 0 || (update === undefined && !isLatestHarmonyManifest(body))) {
        throw new Error('Harmony 更新清单无效或服务端尚未提供 HAP 清单');
      }
      return update;
    } finally {
      client.destroy();
    }
  }

  async download(context: common.UIAbilityContext, update: HarmonyAppUpdate,
    onProgress: (progress: number) => void): Promise<string> {
    const allowedHost: string | undefined = httpsHost(update.downloadUrl);
    if (allowedHost === undefined || update.artifactType !== 'hap' || !isHapDownloadUrl(update.downloadUrl) ||
      update.size < 1 || update.size > MAX_ARTIFACT_BYTES) throw new Error('更新包不是有效的 HAP');
    const directory: string = `${context.filesDir}/updates`;
    fs.mkdirSync(directory, true);
    const target: string = `${directory}/entry-${update.versionCode}.hap`;
    try { fs.unlinkSync(target); } catch (_) {}
    const task: request.DownloadTask = await request.downloadFile(context, {
      url: update.downloadUrl,
      filePath: target,
      enableMetered: true,
      enableRoaming: false,
      description: `Remote Dev Terminal HarmonyOS ${update.versionName}`,
      header: { 'Accept': 'application/vnd.huawei.hap, application/octet-stream', 'Cache-Control': 'no-cache' }
    });
    this.downloadTask = task;
    try {
      await new Promise<void>((resolve, reject): void => {
        const onProgressChanged = (received: number, total: number): void => {
          const base: number = total > 0 ? total : update.size;
          onProgress(Math.max(0, Math.min(100, Math.floor(received * 100 / base))));
        };
        const onComplete = (): void => { resolve(); };
        const onPaused = (): void => { reject(new Error('下载已暂停')); };
        const onFailed = (code: number): void => { reject(new Error(`下载失败（${code}）`)); };
        task.on('progress', onProgressChanged);
        task.on('complete', onComplete);
        task.on('pause', onPaused);
        task.on('fail', onFailed);
      });
      const stat: fs.Stat = fs.statSync(target);
      if (stat.size !== update.size) throw new Error('HAP 下载大小与清单不一致');
      const actualHash: string = await hashFile(target);
      if (actualHash !== update.sha256.toLowerCase()) {
        fs.unlinkSync(target);
        throw new Error('HAP SHA-256 校验失败，下载文件已删除');
      }
      onProgress(100);
      return target;
    } catch (error) {
      if (error instanceof Error) throw error;
      throw new Error(String(error));
    } finally {
      this.downloadTask = undefined;
    }
  }

  async stop(): Promise<void> {
    const active: request.DownloadTask | undefined = this.downloadTask;
    if (active !== undefined) await active.suspend();
  }
}

async function hashFile(path: string): Promise<string> {
  const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
  const digest = cryptoFramework.createMd('SHA256');
  try {
    const buffer: ArrayBuffer = new ArrayBuffer(64 * 1024);
    for (;;) {
      const count: number = fs.readSync(file.fd, buffer, { length: buffer.byteLength });
      if (count <= 0) break;
      const chunk: Uint8Array = new Uint8Array(buffer.slice(0, count));
      await digest.update({ data: chunk });
    }
    const result = await digest.digest();
    return Array.from(result.data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
  } finally {
    fs.closeSync(file.fd);
  }
}
