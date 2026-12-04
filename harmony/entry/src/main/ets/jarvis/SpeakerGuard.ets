import { SpeakerEmbeddingExtractor, SpeakerEmbeddingExtractorConfig } from 'sherpa_onnx';
import { AccountSecretStore } from '../storage/AccountSecretStore';
import { SherpaModelManager } from './SherpaModelManager';

export interface SpeakerDecision { allowed: boolean; status: string; }

/** Optional speaker check for assistant commands. Profiles are account-scoped encrypted embeddings, never recordings. */
export class SpeakerGuard {
  private readonly secrets: AccountSecretStore;
  private readonly models: SherpaModelManager;
  private readonly profileKey: string = 'jarvis.speaker.profile.v1';
  private extractor: SpeakerEmbeddingExtractor | undefined = undefined;
  private enrollmentUntil: number = 0;

  constructor(secrets: AccountSecretStore, models: SherpaModelManager) {
    this.secrets = secrets;
    this.models = models;
  }

  beginEnrollment(): string {
    this.enrollmentUntil = Date.now() + 20000;
    return '请在 20 秒内对着麦克风连续说至少 3 秒，用于录入本人声纹。';
  }

  isEnrollmentPending(): boolean { return this.enrollmentUntil > Date.now(); }

  async hasProfile(): Promise<boolean> {
    const value: string | undefined = await this.secrets.loadSecret(this.secrets.activeAccountName(), this.profileKey);
    return value !== undefined && value.length > 0;
  }

  async clear(): Promise<void> {
    this.enrollmentUntil = 0;
    await this.secrets.saveSecret(this.secrets.activeAccountName(), this.profileKey, '');
  }

  async authorize(samples: Float32Array): Promise<SpeakerDecision> {
    const account: string = this.secrets.activeAccountName();
    const saved: string | undefined = await this.secrets.loadSecret(account, this.profileKey);
    const enrollment: boolean = this.enrollmentUntil > 0;
    if (enrollment && this.enrollmentUntil <= Date.now()) {
      this.enrollmentUntil = 0;
      return { allowed: false, status: '声纹录入超时，请重新开始。' };
    }
    if (enrollment) {
      if (samples.length < 48000) return { allowed: false, status: '请连续说至少 3 秒以完成声纹录入。' };
      try {
        const embedding: Float32Array = await this.embedding(samples);
        await this.secrets.saveSecret(account, this.profileKey, JSON.stringify(Array.from(embedding)));
        this.enrollmentUntil = 0;
        return { allowed: false, status: '本人声纹已加密录入；这段录音不会作为 Jarvis 命令发送。' };
      } catch (error) {
        this.enrollmentUntil = 0;
        return { allowed: false, status: `声纹录入失败：${error instanceof Error ? error.message : String(error)}` };
      }
    }
    if (saved === undefined || saved.length === 0) return { allowed: true, status: '' };
    if (samples.length < 16000) return { allowed: false, status: '本人声纹校验需要至少 1 秒语音，请重新说一次。' };
    try {
      const reference: number[] = JSON.parse(saved) as number[];
      const candidate: Float32Array = await this.embedding(samples);
      const similarity: number = cosineSimilarity(reference, candidate);
      const threshold: number = 0.30;
      return similarity >= threshold ? { allowed: true, status: '' } :
        { allowed: false, status: '声音与已录入的本人声纹不匹配，已忽略本次 Jarvis 指令。' };
    } catch (error) {
      return { allowed: false, status: `声纹校验失败，本次 Jarvis 指令已忽略：${error instanceof Error ? error.message : String(error)}` };
    }
  }

  private async embedding(samples: Float32Array): Promise<Float32Array> {
    if (!await this.models.hasSpeakerModel()) throw new Error('请先下载并校验声纹模型。');
    if (this.extractor === undefined) {
      const config: SpeakerEmbeddingExtractorConfig = new SpeakerEmbeddingExtractorConfig();
      config.model = this.models.speakerModelPath();
      config.numThreads = 2;
      config.provider = 'cpu';
      this.extractor = new SpeakerEmbeddingExtractor(config);
    }
    const extractor: SpeakerEmbeddingExtractor | undefined = this.extractor;
    if (extractor === undefined) throw new Error('声纹识别器初始化失败。');
    const stream = extractor.createStream();
    stream.acceptWaveform({ samples, sampleRate: 16000 });
    stream.inputFinished();
    if (!extractor.isReady(stream)) throw new Error('语音过短，无法提取声纹。');
    const result: Float32Array = extractor.compute(stream);
    if (result.length === 0 || !Array.from(result).every((value: number): boolean => Number.isFinite(value))) {
      throw new Error('声纹嵌入无效。');
    }
    return result;
  }
}

function cosineSimilarity(reference: number[], sample: Float32Array): number {
  if (reference.length === 0 || reference.length !== sample.length) return 1;
  let dot: number = 0;
  let leftEnergy: number = 0;
  let rightEnergy: number = 0;
  for (let index: number = 0; index < reference.length; index++) {
    const left: number = reference[index];
    const right: number = sample[index];
    dot += left * right;
    leftEnergy += left * left;
    rightEnergy += right * right;
  }
  const denominator: number = Math.sqrt(leftEnergy * rightEnergy);
  return denominator > 0 ? dot / denominator : -1;
}
