import common from '@ohos.app.ability.common';
import http from '@ohos.net.http';
import { KeywordSpotter, KeywordSpotterConfig, OfflineRecognizer, OfflineRecognizerConfig, OnlineStream } from 'sherpa_onnx';
import { AudioTaskService, canStartMicrophoneCapture } from './AudioTaskService';
import { SherpaModelManager } from './SherpaModelManager';
import { encodeUtf8 } from '../util/Utf8';
import { SpeakerDecision, SpeakerGuard } from './SpeakerGuard';

export interface VoicePerceptorConfig {
  asrMode: string;
  wakeWord: string;
  cloudAsrEnabled: boolean;
  cloudAsrUrl: string;
  cloudAsrModel: string;
  cloudAsrApiKey: string;
  alwaysTranscribe: boolean;
  microphonePermissionGranted: boolean;
  foregroundStart: boolean;
  continueInBackground: boolean;
}

export interface VoicePerceptorListener {
  onPartial(text: string): void;
  onText(text: string): void;
  onWake(): void;
  onError(message: string): void;
  onEnrollment?(message: string): void;
}

export class VoicePerceptorListenerAdapter implements VoicePerceptorListener {
  private readonly partialHandler: (text: string) => void;
  private readonly textHandler: (text: string) => void;
  private readonly wakeHandler: () => void;
  private readonly errorHandler: (message: string) => void;
  private readonly enrollmentHandler: ((message: string) => void) | undefined;

  constructor(partialHandler: (text: string) => void, textHandler: (text: string) => void,
    wakeHandler: () => void, errorHandler: (message: string) => void,
    enrollmentHandler?: (message: string) => void) {
    this.partialHandler = partialHandler;
    this.textHandler = textHandler;
    this.wakeHandler = wakeHandler;
    this.errorHandler = errorHandler;
    this.enrollmentHandler = enrollmentHandler;
  }

  onPartial(text: string): void { this.partialHandler(text); }
  onText(text: string): void { this.textHandler(text); }
  onWake(): void { this.wakeHandler(); }
  onError(message: string): void { this.errorHandler(message); }
  onEnrollment(message: string): void { this.enrollmentHandler?.(message); }
}

/** Text normalization and short-utterance ASR for assistant wake/command and meeting modes. */
export class VoicePerceptor {
  private readonly context: common.UIAbilityContext;
  private readonly audioTask: AudioTaskService;
  private readonly modelManager: SherpaModelManager;
  private readonly speakerGuard: SpeakerGuard | undefined;
  private config: VoicePerceptorConfig | undefined = undefined;
  private listener: VoicePerceptorListener | undefined = undefined;
  private recognizer: OfflineRecognizer | undefined = undefined;
  private keywordSpotter: KeywordSpotter | undefined = undefined;
  private keywordStream: OnlineStream | undefined = undefined;
  private readonly preRoll: Uint8Array[] = [];
  private utterance: Uint8Array[] = [];
  private speaking: boolean = false;
  private silenceMillis: number = 0;
  private utteranceMillis: number = 0;
  private awakeUntil: number = 0;
  private recognitionChain: Promise<void> = Promise.resolve();
  private running: boolean = false;

  constructor(context: common.UIAbilityContext, audioTask: AudioTaskService, modelManager: SherpaModelManager,
    speakerGuard?: SpeakerGuard) {
    this.context = context;
    this.audioTask = audioTask;
    this.modelManager = modelManager;
    this.speakerGuard = speakerGuard;
    this.audioTask.setPcmListener((pcm: ArrayBuffer): void => this.acceptPcm(pcm));
  }

  isRunning(): boolean { return this.running; }

  async hasSpeakerProfile(): Promise<boolean> { return await (this.speakerGuard?.hasProfile() ?? Promise.resolve(false)); }

  async startSpeakerEnrollment(onProgress: (percent: number) => void): Promise<string> {
    if (this.speakerGuard === undefined) throw new Error('声纹识别器尚未初始化。');
    if (!await this.modelManager.hasSpeakerModel()) await this.modelManager.installSpeakerModel(onProgress);
    return this.speakerGuard.beginEnrollment();
  }

  async clearSpeakerProfile(): Promise<void> { await this.speakerGuard?.clear(); }

  async onAppBackground(): Promise<void> {
    if (this.config !== undefined && !this.config.continueInBackground) await this.stop();
  }

  async ensureOfflineModel(onProgress: (percent: number) => void): Promise<void> {
    await this.modelManager.install(onProgress);
    this.recognizer = undefined;
  }

  async start(config: VoicePerceptorConfig, listener: VoicePerceptorListener): Promise<void> {
    if (!canStartMicrophoneCapture(config.microphonePermissionGranted)) throw new Error('需要先授权麦克风权限。');
    if (!config.foregroundStart) throw new Error('录音只能由前台用户操作启动。');
    if (config.asrMode !== 'cloud' && !await this.modelManager.verifyInstalled()) {
      throw new Error('请先下载并校验 Paraformer 离线语音模型。');
    }
    if (config.asrMode === 'cloud' && (!config.cloudAsrEnabled || config.cloudAsrApiKey.trim().length === 0)) {
      throw new Error('云端识别尚未启用或缺少 ASR API Key。');
    }
    if (this.running) await this.stop();
    this.config = config;
    this.listener = listener;
    this.awakeUntil = config.alwaysTranscribe ? Number.MAX_SAFE_INTEGER : 0;
    if (config.asrMode !== 'cloud') this.loadOfflineRecognizer();
    if (!config.alwaysTranscribe && isBuiltInKwsWord(config.wakeWord)) {
      try {
        await this.modelManager.ensureKeywordModel();
        this.loadKeywordSpotter();
      } catch (error) {
        this.listener.onError(`本地关键词检测未启动，将使用语音识别唤醒：${error instanceof Error ? error.message : String(error)}`);
      }
    }
    this.running = true;
    try { await this.audioTask.start(true, true, config.continueInBackground); }
    catch (error) {
      this.running = false;
      this.resetBuffer();
      throw error instanceof Error ? error : new Error(String(error));
    }
  }

  manualWake(durationMillis: number = 30000): void {
    this.awakeUntil = Date.now() + Math.max(1000, durationMillis);
    this.listener?.onWake();
  }

  async stop(): Promise<void> {
    this.running = false;
    await this.audioTask.stop();
    this.resetBuffer();
    this.preRoll.length = 0;
    if (this.keywordSpotter !== undefined && this.keywordStream !== undefined) {
      try { this.keywordSpotter.reset(this.keywordStream); } catch (_) {}
    }
    await this.recognitionChain;
  }

  async release(): Promise<void> {
    await this.stop();
    this.recognizer = undefined;
    this.keywordSpotter = undefined;
    this.keywordStream = undefined;
    this.listener = undefined;
    this.config = undefined;
  }

  private acceptPcm(buffer: ArrayBuffer): void {
    if (!this.running || buffer.byteLength < 2) return;
    const bytes: Uint8Array = new Uint8Array(buffer.slice(0));
    this.detectKeyword(bytes);
    const energy: number = pcmRms(bytes);
    const duration: number = bytes.byteLength / 32;
    if (energy >= 0.009) {
      if (!this.speaking) {
        this.speaking = true;
        this.utterance = this.preRoll.slice();
        this.utteranceMillis = this.preRoll.reduce((total: number, item: Uint8Array): number => total + item.byteLength / 32, 0);
      }
      this.utterance.push(bytes);
      this.utteranceMillis += duration;
      this.silenceMillis = 0;
    } else if (this.speaking) {
      this.utterance.push(bytes);
      this.utteranceMillis += duration;
      this.silenceMillis += duration;
    } else {
      this.preRoll.push(bytes);
      while (this.preRoll.length > 6) this.preRoll.shift();
    }
    if (this.speaking && (this.silenceMillis >= 720 || this.utteranceMillis >= 25000)) this.queueRecognition();
  }

  private queueRecognition(): void {
    const bytes: Uint8Array[] = this.utterance.slice();
    const millis: number = this.utteranceMillis;
    this.resetBuffer();
    if (millis < 280) return;
    this.recognitionChain = this.recognitionChain.then(async (): Promise<void> => {
      try { await this.recognize(bytes); }
      catch (error) { this.listener?.onError(error instanceof Error ? error.message : String(error)); }
    });
  }

  private async recognize(chunks: Uint8Array[]): Promise<void> {
    const config: VoicePerceptorConfig | undefined = this.config;
    if (config === undefined) return;
    let raw: string = config.asrMode === 'cloud' ? await this.recognizeCloud(chunks, config) : this.recognizeOffline(chunks);
    raw = correctJarvisSpeech(raw);
    if (raw.length === 0) return;
    const samples: Float32Array = pcmToFloat32(joinBytes(chunks));
    if (!config.alwaysTranscribe && this.speakerGuard?.isEnrollmentPending()) {
      const enrollment = await this.speakerGuard.authorize(samples);
      if (enrollment.status.length > 0) this.listener?.onEnrollment?.(enrollment.status);
      return;
    }
    this.listener?.onPartial(raw);
    if (config.alwaysTranscribe) { this.listener?.onText(raw); return; }
    if (speechMatchesWakeWord(raw, config.wakeWord)) {
      const decision = await this.authorizeSpeaker(samples);
      if (!decision.allowed) { if (decision.status.length > 0) this.listener?.onEnrollment?.(decision.status); return; }
      this.awakeUntil = Date.now() + 12000;
      this.listener?.onWake();
      const command: string = stripWakeWord(raw, config.wakeWord).trim();
      if (command.length > 0) this.listener?.onText(command);
      return;
    }
    if (Date.now() <= this.awakeUntil) {
      const decision = await this.authorizeSpeaker(samples);
      if (decision.allowed) this.listener?.onText(raw);
      else if (decision.status.length > 0) this.listener?.onEnrollment?.(decision.status);
    }
  }

  private async authorizeSpeaker(samples: Float32Array): Promise<SpeakerDecision> {
    if (this.speakerGuard === undefined) return { allowed: true, status: '' };
    return await this.speakerGuard.authorize(samples);
  }

  private loadKeywordSpotter(): void {
    if (this.keywordSpotter !== undefined) return;
    const config: KeywordSpotterConfig = new KeywordSpotterConfig();
    config.modelConfig.transducer.encoder = this.modelManager.keywordEncoderPath();
    config.modelConfig.transducer.decoder = this.modelManager.keywordDecoderPath();
    config.modelConfig.transducer.joiner = this.modelManager.keywordJoinerPath();
    config.modelConfig.tokens = this.modelManager.keywordTokensPath();
    config.modelConfig.numThreads = 2;
    config.modelConfig.provider = 'cpu';
    config.modelConfig.modelType = 'zipformer';
    config.featConfig.sampleRate = 16000;
    config.keywordsFile = this.modelManager.keywordFilePath();
    config.keywordsScore = 1;
    config.keywordsThreshold = 0.25;
    this.keywordSpotter = new KeywordSpotter(config);
    this.keywordStream = this.keywordSpotter.createStream();
  }

  private detectKeyword(bytes: Uint8Array): void {
    const spotter: KeywordSpotter | undefined = this.keywordSpotter;
    const stream: OnlineStream | undefined = this.keywordStream;
    const config: VoicePerceptorConfig | undefined = this.config;
    if (spotter === undefined || stream === undefined || config === undefined || config.alwaysTranscribe) return;
    try {
      stream.acceptWaveform({ samples: pcmToFloat32(bytes), sampleRate: 16000 });
      while (spotter.isReady(stream)) {
        spotter.decode(stream);
        const keyword: string = correctJarvisSpeech(spotter.getResult(stream).keyword);
        if (keyword.length > 0 && speechMatchesWakeWord(keyword, config.wakeWord)) {
          this.awakeUntil = Date.now() + 12000;
          this.listener?.onWake();
          spotter.reset(stream);
          break;
        }
      }
    } catch (error) { this.listener?.onError(`关键词检测失败：${error instanceof Error ? error.message : String(error)}`); }
  }

  private loadOfflineRecognizer(): void {
    if (this.recognizer !== undefined) return;
    const config: OfflineRecognizerConfig = new OfflineRecognizerConfig();
    config.modelConfig.paraformer.model = this.modelManager.modelPath();
    config.modelConfig.tokens = this.modelManager.tokensPath();
    config.modelConfig.modelType = 'paraformer';
    config.modelConfig.provider = 'cpu';
    config.modelConfig.numThreads = 2;
    config.featConfig.sampleRate = 16000;
    this.recognizer = new OfflineRecognizer(config);
  }

  private recognizeOffline(chunks: Uint8Array[]): string {
    this.loadOfflineRecognizer();
    const recognizer: OfflineRecognizer | undefined = this.recognizer;
    if (recognizer === undefined) throw new Error('离线识别器初始化失败。');
    const bytes: Uint8Array = joinBytes(chunks);
    const samples: Float32Array = pcmToFloat32(bytes);
    const stream = recognizer.createStream();
    stream.acceptWaveform({ samples, sampleRate: 16000 });
    recognizer.decode(stream);
    return recognizer.getResult(stream).text;
  }

  private async recognizeCloud(chunks: Uint8Array[], config: VoicePerceptorConfig): Promise<string> {
    const baseUrl: string = config.cloudAsrUrl.trim().replace(/\/$/, '');
    if (!/^https:\/\//i.test(baseUrl)) throw new Error('云端 ASR 地址必须使用 HTTPS。');
    const endpoint: string = /\/v1$/i.test(baseUrl) ? `${baseUrl}/audio/transcriptions` : `${baseUrl}/v1/audio/transcriptions`;
    const boundary: string = `RdtJarvis${Date.now().toString(16)}`;
    const prefix: Uint8Array = encodeUtf8(`--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="speech.wav"\r\nContent-Type: audio/wav\r\n\r\n`);
    const model: Uint8Array = encodeUtf8(`\r\n--${boundary}\r\nContent-Disposition: form-data; name="model"\r\n\r\n${config.cloudAsrModel}\r\n--${boundary}--\r\n`);
    const wav: Uint8Array = makeWav(joinBytes(chunks));
    const body: Uint8Array = joinBytes([prefix, wav, model]);
    const client: http.HttpRequest = http.createHttp();
    try {
      const response: http.HttpResponse = await client.request(endpoint, {
        method: http.RequestMethod.POST,
        header: { 'Authorization': `Bearer ${config.cloudAsrApiKey}`, 'Content-Type': `multipart/form-data; boundary=${boundary}` },
        extraData: body.buffer,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000, readTimeout: 45000, usingCache: false, maxRedirects: 2
      });
      if (response.responseCode < 200 || response.responseCode >= 300) throw new Error(`云端 ASR 请求失败（HTTP ${response.responseCode}）。`);
      const result: string = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
      const parsed = JSON.parse(result) as CloudRecognitionResponse;
      return parsed.text ?? parsed.transcript ?? '';
    } finally { client.destroy(); }
  }

  private resetBuffer(): void {
    this.utterance = [];
    this.speaking = false;
    this.silenceMillis = 0;
    this.utteranceMillis = 0;
  }
}

interface CloudRecognitionResponse { text?: string; transcript?: string; }

function pcmRms(bytes: Uint8Array): number {
  const view: DataView = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const count: number = Math.floor(bytes.byteLength / 2);
  if (count === 0) return 0;
  let sum: number = 0;
  for (let index: number = 0; index < count; index++) {
    const sample: number = view.getInt16(index * 2, true) / 32768;
    sum += sample * sample;
  }
  return Math.sqrt(sum / count);
}

function pcmToFloat32(bytes: Uint8Array): Float32Array {
  const view: DataView = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const samples: Float32Array = new Float32Array(Math.floor(bytes.byteLength / 2));
  for (let index: number = 0; index < samples.length; index++) samples[index] = view.getInt16(index * 2, true) / 32768;
  return samples;
}

function joinBytes(parts: Uint8Array[]): Uint8Array {
  const length: number = parts.reduce((sum: number, part: Uint8Array): number => sum + part.byteLength, 0);
  const output: Uint8Array = new Uint8Array(length);
  let offset: number = 0;
  for (const part of parts) { output.set(part, offset); offset += part.byteLength; }
  return output;
}

function makeWav(pcm: Uint8Array): Uint8Array {
  const output: Uint8Array = new Uint8Array(44 + pcm.byteLength);
  const view: DataView = new DataView(output.buffer);
  writeFourCc(output, 0, 'RIFF');
  view.setUint32(4, 36 + pcm.byteLength, true);
  writeFourCc(output, 8, 'WAVE');
  writeFourCc(output, 12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, 16000, true);
  view.setUint32(28, 32000, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  writeFourCc(output, 36, 'data');
  view.setUint32(40, pcm.byteLength, true);
  output.set(pcm, 44);
  return output;
}

function writeFourCc(output: Uint8Array, offset: number, value: string): void {
  for (let index: number = 0; index < value.length; index++) output[offset + index] = value.charCodeAt(index);
}

function stripWakeWord(text: string, wakeWord: string): string {
  const wake: string = normalizeForWakeWord(wakeWord);
  const chars: string[] = Array.from(text);
  let normalized: string = '';
  let end: number = 0;
  for (let index: number = 0; index < chars.length; index++) {
    const character: string = chars[index];
    if (/[\s\p{P}\p{S}]/u.test(character)) continue;
    normalized += character.toLowerCase();
    if (normalized.length >= wake.length) { end = index + 1; break; }
  }
  if (normalized !== wake) return text;
  return chars.slice(end).join('').replace(/^[\s,，。！？、:：]+/, '');
}

/** Text normalization shared by offline/cloud recognition and spoken responses. */
export function correctJarvisSpeech(value: string): string {
  let result: string = value.normalize('NFKC');
  const corrections: Array<Array<string>> = [
    ['扣代克斯', 'Codex'], ['扣代克', 'Codex'], ['扣得克斯', 'Codex'], ['扣德克斯', 'Codex'],
    ['代码克斯', 'Codex'], ['科代克斯', 'Codex'], ['贾维斯', 'Jarvis'], ['加维斯', 'Jarvis'],
    ['鸿蒙系统', 'HarmonyOS'], ['鸿蒙', 'HarmonyOS'], ['阿克斯', 'ArkTS'], ['阿克 TS', 'ArkTS'],
    ['希维吉', 'hvigor'], ['欧艾奇', 'OHPM'], ['吉特', 'Git']
  ];
  for (const pair of corrections) result = result.replace(new RegExp(escapeRegExp(pair[0]), 'gi'), pair[1]);
  return result.replace(/Codex(?=[\u4e00-\u9fff])/g, 'Codex ')
    .replace(/^[\s,，。！？、嗯呃啊哎唉那个然后所以]+/g, '')
    .replace(/[\s,，。！？、嗯呃啊哎唉]+$/g, '').replace(/[,，、]{2,}/g, '，').trim();
}

export function speechMatchesWakeWord(value: string, wakeWord: string): boolean {
  const normalizedText: string = normalizeForWakeWord(correctJarvisSpeech(value));
  const normalizedWakeWord: string = normalizeForWakeWord(wakeWord);
  return normalizedWakeWord.length > 0 && normalizedText.includes(normalizedWakeWord);
}

export function filterSpeechForSynthesis(value: string): string {
  return value.replace(/```[\s\S]*?```/g, '相关代码已准备好。')
    .replace(/`([^`]+)`/g, '$1').replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1').replace(/^\s{0,3}#{1,6}\s*/gm, '')
    .replace(/[>*_~|]/g, '').replace(/\s+/g, ' ').replace(/([。！？.!?])\s+/g, '$1').trim().slice(0, 900);
}

function normalizeForWakeWord(value: string): string {
  return value.toLowerCase().replace(/[\s\p{P}\p{S}]/gu, '');
}

function isBuiltInKwsWord(value: string): boolean {
  const normalized: string = normalizeForWakeWord(correctJarvisSpeech(value));
  return normalized === 'jarvis' || normalized === '贾维斯';
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}
