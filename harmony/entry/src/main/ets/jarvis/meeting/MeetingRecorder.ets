import { MeetingRecord, MeetingSegment, MeetingStore, appendMeetingSegment } from './MeetingStore';
import { VoicePerceptor, VoicePerceptorConfig, VoicePerceptorListener, VoicePerceptorListenerAdapter } from '../VoicePerceptor';

export interface MeetingRecorderListener {
  onChange(record: MeetingRecord): void;
  onError(message: string): void;
}

/** Serializes meeting capture through the shared microphone and persists each transcript update encrypted. */
export class MeetingRecorder {
  private readonly store: MeetingStore;
  private readonly perceptor: VoicePerceptor;
  private current: MeetingRecord | undefined = undefined;
  private captureConfig: VoicePerceptorConfig | undefined = undefined;
  private listener: MeetingRecorderListener | undefined = undefined;
  private captureStartedAt: number = 0;
  private persistChain: Promise<void> = Promise.resolve();

  constructor(store: MeetingStore, perceptor: VoicePerceptor) {
    this.store = store;
    this.perceptor = perceptor;
  }

  isActive(): boolean { return this.current?.status === 'recording' || this.current?.status === 'paused'; }
  isRecording(): boolean { return this.current?.status === 'recording'; }
  elapsedDurationMillis(now: number = Date.now()): number { return this.elapsedDuration(now); }
  currentRecord(): MeetingRecord | undefined { return this.current === undefined ? undefined : cloneRecord(this.current); }

  async start(title: string, config: VoicePerceptorConfig, listener: MeetingRecorderListener): Promise<MeetingRecord> {
    if (this.isActive()) throw new Error('已有会议录音正在进行。');
    if (this.perceptor.isRunning()) await this.perceptor.stop();
    const now: number = Date.now();
    const record: MeetingRecord = {
      id: `meeting-${now}-${Math.random().toString(36).slice(2, 8)}`,
      title: title.trim().slice(0, 120) || `会议 ${new Date(now).toLocaleString()}`,
      startedAt: now, endedAt: 0, durationMillis: 0, transcript: '', segments: [],
      summary: undefined, status: 'recording', titleManuallyEdited: title.trim().length > 0
    };
    this.current = record;
    this.captureConfig = copyConfig(config, true);
    this.listener = listener;
    await this.store.save(record);
    try {
      await this.startCapture();
      this.emit();
      return cloneRecord(record);
    } catch (error) {
      record.status = 'failed';
      record.endedAt = Date.now();
      this.captureStartedAt = 0;
      await this.store.save(record);
      this.emit();
      throw error instanceof Error ? error : new Error(String(error));
    }
  }

  async pause(): Promise<void> {
    const record: MeetingRecord | undefined = this.current;
    if (record === undefined || record.status !== 'recording') return;
    await this.perceptor.stop();
    record.durationMillis = this.elapsedDuration();
    this.captureStartedAt = 0;
    record.endedAt = 0;
    record.status = 'paused';
    await this.flush();
    this.emit();
  }

  async resume(): Promise<void> {
    const record: MeetingRecord | undefined = this.current;
    if (record === undefined || record.status !== 'paused') return;
    record.status = 'recording';
    record.endedAt = 0;
    try { await this.startCapture(); }
    catch (error) {
      record.status = 'paused';
      this.captureStartedAt = 0;
      await this.flush();
      throw error instanceof Error ? error : new Error(String(error));
    }
    this.emit();
  }

  async stop(): Promise<MeetingRecord | undefined> {
    const record: MeetingRecord | undefined = this.current;
    if (record === undefined || !this.isActive()) return record === undefined ? undefined : cloneRecord(record);
    let stopError: Error | undefined = undefined;
    if (record.status === 'recording') {
      try { await this.perceptor.stop(); }
      catch (error) { stopError = error instanceof Error ? error : new Error(String(error)); }
      record.durationMillis = this.elapsedDuration();
      this.captureStartedAt = 0;
    }
    record.endedAt = Date.now();
    record.status = stopError === undefined ? 'completed' : 'completed_with_audio_error';
    await this.flush();
    this.captureConfig = undefined;
    this.emit();
    if (stopError !== undefined) throw stopError;
    return cloneRecord(record);
  }

  async generateSummary(summarize: (transcript: string) => Promise<string>): Promise<string> {
    const record: MeetingRecord | undefined = this.current;
    if (record === undefined) throw new Error('没有可总结的会议。');
    const result: string = await summarize(record.transcript);
    record.summary = result.trim();
    await this.flush();
    this.emit();
    return record.summary;
  }

  async load(): Promise<MeetingRecord[]> { return await this.store.list(); }

  async shutdown(): Promise<void> {
    if (this.current?.status === 'recording') await this.pause();
    await this.flush();
  }

  async onAppBackground(): Promise<void> {
    if (this.current?.status === 'recording' && this.captureConfig !== undefined && !this.captureConfig.continueInBackground) {
      await this.pause();
    }
  }

  private async startCapture(): Promise<void> {
    const config: VoicePerceptorConfig | undefined = this.captureConfig;
    if (config === undefined) throw new Error('会议录音配置已丢失。');
    this.captureStartedAt = Date.now();
    const listener: VoicePerceptorListener = new VoicePerceptorListenerAdapter(
      (text: string): void => this.append(text, false),
      (text: string): void => this.append(text, true),
      (): void => {},
      (message: string): void => this.listener?.onError(message)
    );
    await this.perceptor.start(config, listener);
  }

  private append(text: string, isFinal: boolean): void {
    const record: MeetingRecord | undefined = this.current;
    if (record === undefined || record.status !== 'recording') return;
    this.current = appendMeetingSegment(record, text, isFinal, Date.now());
    this.persistChain = this.persistChain.then(async (): Promise<void> => {
      const current: MeetingRecord | undefined = this.current;
      if (current !== undefined) {
        const persisted: MeetingRecord = cloneRecord(current);
        persisted.durationMillis = this.elapsedDuration();
        await this.store.save(persisted);
      }
    }).catch((error: Error): void => this.listener?.onError(`会议文本保存失败：${error.message}`));
    this.emit();
  }

  private elapsedDuration(now: number = Date.now()): number {
    const record: MeetingRecord | undefined = this.current;
    if (record === undefined) return 0;
    return record.durationMillis + (record.status === 'recording' && this.captureStartedAt > 0 ?
      Math.max(0, now - this.captureStartedAt) : 0);
  }

  private async flush(): Promise<void> {
    await this.persistChain;
    if (this.current !== undefined) await this.store.save(this.current);
  }

  private emit(): void {
    if (this.current !== undefined) this.listener?.onChange(cloneRecord(this.current));
  }
}

function copyConfig(value: VoicePerceptorConfig, alwaysTranscribe: boolean): VoicePerceptorConfig {
  return {
    asrMode: value.asrMode, wakeWord: value.wakeWord, cloudAsrEnabled: value.cloudAsrEnabled,
    cloudAsrUrl: value.cloudAsrUrl, cloudAsrModel: value.cloudAsrModel, cloudAsrApiKey: value.cloudAsrApiKey,
    alwaysTranscribe, microphonePermissionGranted: value.microphonePermissionGranted,
    foregroundStart: value.foregroundStart, continueInBackground: value.continueInBackground
  };
}

function cloneRecord(record: MeetingRecord): MeetingRecord {
  return {
    id: record.id, title: record.title, startedAt: record.startedAt, endedAt: record.endedAt,
    durationMillis: record.durationMillis, transcript: record.transcript,
    segments: record.segments.map((item: MeetingSegment): MeetingSegment => ({
      text: item.text, isFinal: item.isFinal, time: item.time
    })),
    summary: record.summary, status: record.status, titleManuallyEdited: record.titleManuallyEdited
  };
}
