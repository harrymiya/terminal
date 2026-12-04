import common from '@ohos.app.ability.common';
import cryptoFramework from '@ohos.security.cryptoFramework';
import fs from '@ohos.file.fs';
import request from '@ohos.request';

export const SHERPA_MODEL_COMMIT: string = '63ddc3cd0f2810b68289a7b3876e62ef5d53d6df';
export const SHERPA_MODEL_SIZE: number = 81828675;
const SHERPA_MODEL_SHA256: string = '3ef6c19369b912f7caf3cef8e545c5ccd1a33d9d7ec792a46668dc41c4b229ec';
const SHERPA_TOKENS_SIZE: number = 75352;
const SHERPA_TOKENS_SHA256: string = '4b2d964e18b9cf139b473003b6698fb2ed9a2a5ec55b93daa677b28f578897aa';
const MODEL_REPOSITORY: string = 'csukuangfj/sherpa-onnx-paraformer-zh-small-2024-03-09';
const KWS_FILES: Array<KwsFile> = [
  { name: 'encoder.onnx', size: 4777666, sha256: 'DD784973FC9D2FABB3B800D6DCD20FC3B0CA84F8E2415AFE54B032878E447F4D' },
  { name: 'decoder.onnx', size: 181069, sha256: 'ED83454004D5BD16D831EAF00ADCD181ED7734886AAB6EF440F3FFA5AA3CFE3B' },
  { name: 'joiner.onnx', size: 65242, sha256: 'F79760052B87239E325F0567C752AD3130B30D92EFFB847D4307743C20C59A24' },
  { name: 'tokens.txt', size: 1627, sha256: '72316508D9119696145ABC6F1F8CDC46287535C34E5CE7E595F845CB1499CF2E' },
  { name: 'keywords.txt', size: 28, sha256: '2E3FB9E42EABA7A10251CA8E77D668800399E6BE24D466BDFD631A9E3DB299A4' }
];
const SPEAKER_MODEL_COMMIT: string = '8be2a75c9ed7a590538b268e46fbb65e1aa9d208';
const SPEAKER_MODEL_SIZE: number = 28281138;
const SPEAKER_MODEL_SHA256: string = 'f682b514c05d947ee3fa91cd6ec6c5c7543479a128373fa29b1faedccd21fd11';
const SPEAKER_MODEL_REPOSITORY: string = 'csukuangfj/speaker-embedding-models';

interface KwsFile { name: string; size: number; sha256: string; }

/** Downloads a pinned, checksummed Chinese/English Paraformer model on demand. */
export class SherpaModelManager {
  private readonly context: common.UIAbilityContext;
  private activeDownloads: request.DownloadTask[] = [];

  constructor(context: common.UIAbilityContext) { this.context = context; }

  directory(): string { return `${this.context.filesDir}/sherpa-onnx-paraformer-zh-small-2024-03-09`; }

  keywordDirectory(): string { return `${this.context.filesDir}/sherpa-onnx-kws-zipformer-wenetspeech-3.3M-2024-01-01`; }

  keywordEncoderPath(): string { return `${this.keywordDirectory()}/encoder.onnx`; }

  keywordDecoderPath(): string { return `${this.keywordDirectory()}/decoder.onnx`; }

  keywordJoinerPath(): string { return `${this.keywordDirectory()}/joiner.onnx`; }

  keywordTokensPath(): string { return `${this.keywordDirectory()}/tokens.txt`; }

  keywordFilePath(): string { return `${this.keywordDirectory()}/keywords.txt`; }

  speakerModelPath(): string { return `${this.context.filesDir}/3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx`; }

  modelPath(): string { return `${this.directory()}/model.int8.onnx`; }

  tokensPath(): string { return `${this.directory()}/tokens.txt`; }

  isInstalled(): boolean {
    try {
      return fs.statSync(this.modelPath()).size === SHERPA_MODEL_SIZE &&
        fs.statSync(this.tokensPath()).size === SHERPA_TOKENS_SIZE;
    } catch (_) { return false; }
  }

  async install(onProgress: (percent: number) => void): Promise<void> {
    if (await this.verifyExisting()) { onProgress(100); return; }
    fs.mkdirSync(this.directory(), true);
    const base: string = `https://huggingface.co/${MODEL_REPOSITORY}/resolve/${SHERPA_MODEL_COMMIT}`;
    await this.downloadVerified(`${base}/model.int8.onnx`, this.modelPath(), SHERPA_MODEL_SIZE,
      SHERPA_MODEL_SHA256, 0, onProgress);
    await this.downloadVerified(`${base}/tokens.txt`, this.tokensPath(), SHERPA_TOKENS_SIZE,
      SHERPA_TOKENS_SHA256, 83, onProgress);
    if (!await this.verifyExisting()) throw new Error('Sherpa 离线模型安装后校验失败。');
    onProgress(100);
  }

  async verifyInstalled(): Promise<boolean> { return await this.verifyExisting(); }

  async ensureKeywordModel(): Promise<void> {
    fs.mkdirSync(this.keywordDirectory(), true);
    for (const item of KWS_FILES) {
      const target: string = `${this.keywordDirectory()}/${item.name}`;
      if (await verifyFile(target, item.size, item.sha256)) continue;
      const content: Uint8Array = await this.context.resourceManager.getRawFileContent(`sherpa_kws/${item.name}`);
      const partial: string = `${target}.partial`;
      const file: fs.File = fs.openSync(partial, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try { fs.writeSync(file.fd, content.slice().buffer); }
      finally { fs.closeSync(file.fd); }
      if (!await verifyFile(partial, item.size, item.sha256)) {
        try { fs.unlinkSync(partial); } catch (_) {}
        throw new Error(`随应用提供的 KWS 文件校验失败：${item.name}`);
      }
      try { fs.unlinkSync(target); } catch (_) {}
      fs.renameSync(partial, target);
    }
  }

  async installSpeakerModel(onProgress: (percent: number) => void): Promise<void> {
    if (await verifyFile(this.speakerModelPath(), SPEAKER_MODEL_SIZE, SPEAKER_MODEL_SHA256)) {
      onProgress(100);
      return;
    }
    const url: string = `https://huggingface.co/${SPEAKER_MODEL_REPOSITORY}/resolve/${SPEAKER_MODEL_COMMIT}/3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx`;
    await this.downloadVerified(url, this.speakerModelPath(), SPEAKER_MODEL_SIZE, SPEAKER_MODEL_SHA256, 0, onProgress);
    if (!await verifyFile(this.speakerModelPath(), SPEAKER_MODEL_SIZE, SPEAKER_MODEL_SHA256)) {
      throw new Error('声纹模型下载后校验失败。');
    }
    onProgress(100);
  }

  async hasSpeakerModel(): Promise<boolean> {
    return await verifyFile(this.speakerModelPath(), SPEAKER_MODEL_SIZE, SPEAKER_MODEL_SHA256);
  }

  async cancel(): Promise<void> {
    const active: request.DownloadTask[] = this.activeDownloads.slice();
    this.activeDownloads = [];
    for (const task of active) {
      try { await task.suspend(); } catch (_) {}
    }
  }

  private async verifyExisting(): Promise<boolean> {
    try {
      if (fs.statSync(this.modelPath()).size !== SHERPA_MODEL_SIZE ||
        fs.statSync(this.tokensPath()).size !== SHERPA_TOKENS_SIZE) return false;
      return await hashFile(this.modelPath()) === SHERPA_MODEL_SHA256 &&
        await hashFile(this.tokensPath()) === SHERPA_TOKENS_SHA256;
    } catch (_) { return false; }
  }

  private async downloadVerified(url: string, target: string, expectedSize: number, expectedHash: string,
    progressOffset: number, onProgress: (percent: number) => void): Promise<void> {
    const partial: string = `${target}.partial`;
    try { fs.unlinkSync(partial); } catch (_) {}
    const task: request.DownloadTask = await request.downloadFile(this.context, {
      url, filePath: partial, enableMetered: true, enableRoaming: false,
      header: { 'Accept': 'application/octet-stream', 'Cache-Control': 'no-cache' }
    });
    this.activeDownloads.push(task);
    try {
      await new Promise<void>((resolve, reject): void => {
        task.on('progress', (received: number, total: number): void => {
          const ratio: number = Math.max(0, Math.min(1, received / (total > 0 ? total : expectedSize)));
          onProgress(Math.floor(progressOffset + ratio * (progressOffset === 0 ? 82 : 17)));
        });
        task.on('complete', (): void => resolve());
        task.on('pause', (): void => reject(new Error('离线语音模型下载已暂停。')));
        task.on('fail', (code: number): void => reject(new Error(`离线语音模型下载失败（${code}）。`)));
      });
      if (fs.statSync(partial).size !== expectedSize || await hashFile(partial) !== expectedHash) {
        throw new Error('下载的语音模型未通过 SHA-256 校验，文件已删除。');
      }
      try { fs.unlinkSync(target); } catch (_) {}
      fs.renameSync(partial, target);
    } catch (error) {
      try { fs.unlinkSync(partial); } catch (_) {}
      throw error instanceof Error ? error : new Error(String(error));
    } finally {
      this.activeDownloads = this.activeDownloads.filter((item: request.DownloadTask): boolean => item !== task);
    }
  }
}

async function hashFile(path: string): Promise<string> {
  const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
  const digest = cryptoFramework.createMd('SHA256');
  try {
    const buffer: ArrayBuffer = new ArrayBuffer(128 * 1024);
    for (;;) {
      const count: number = fs.readSync(file.fd, buffer, { length: buffer.byteLength });
      if (count <= 0) break;
      await digest.update({ data: new Uint8Array(buffer.slice(0, count)) });
    }
    const result = await digest.digest();
    return Array.from(result.data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
  } finally { fs.closeSync(file.fd); }
}

async function verifyFile(path: string, size: number, sha256: string): Promise<boolean> {
  try { return fs.statSync(path).size === size && await hashFile(path) === sha256; }
  catch (_) { return false; }
}
