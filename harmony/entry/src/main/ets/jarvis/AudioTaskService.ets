import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { wantAgent } from '@kit.AbilityKit';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import { audio } from '@kit.AudioKit';
import { common } from '@kit.AbilityKit';

export interface AudioTaskStatus {
  active: boolean;
  kind: string;
  message: string;
}

export function canStartMicrophoneCapture(permissionGranted: boolean): boolean {
  return permissionGranted;
}

export function canContinueAudioInBackground(permissionGranted: boolean, taskActive: boolean): boolean {
  return permissionGranted && taskActive;
}

export async function requestMicrophonePermission(context: common.UIAbilityContext): Promise<boolean> {
  const manager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
  const result = await manager.requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
  return result.authResults.length === 1 && result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
}

/** Owns the user-visible Harmony continuous task and raw PCM microphone lifecycle. */
export class AudioTaskService {
  private readonly context: common.UIAbilityContext;
  private capturer: audio.AudioCapturer | undefined = undefined;
  private taskActive: boolean = false;
  private onPcm: (pcm: ArrayBuffer) => void;

  constructor(context: common.UIAbilityContext, onPcm: (pcm: ArrayBuffer) => void) {
    this.context = context;
    this.onPcm = onPcm;
  }

  isActive(): boolean { return this.capturer !== undefined; }

  isBackgroundTaskActive(): boolean { return this.taskActive; }

  setPcmListener(listener: (pcm: ArrayBuffer) => void): void { this.onPcm = listener; }

  async start(permissionGranted: boolean, fromForeground: boolean, continueInBackground: boolean = true): Promise<void> {
    if (!canStartMicrophoneCapture(permissionGranted)) throw new Error('需要先授权麦克风权限。');
    if (!fromForeground) throw new Error('录音必须由前台的用户操作启动。');
    if (this.capturer !== undefined) return;
    if (continueInBackground) await this.startVisibleTask();
    try {
      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
        capturerFlags: 0
      };
      const capturerOptions: audio.AudioCapturerOptions = { streamInfo, capturerInfo };
      const capturer: audio.AudioCapturer = await audio.createAudioCapturer(capturerOptions);
      this.capturer = capturer;
      capturer.on('readData', (buffer: ArrayBuffer): void => this.onPcm(buffer));
      await capturer.start();
    } catch (error) {
      await this.stop();
      throw new Error(`麦克风启动失败：${error instanceof Error ? error.message : String(error)}`);
    }
  }

  async stop(): Promise<void> {
    const capturer: audio.AudioCapturer | undefined = this.capturer;
    this.capturer = undefined;
    let stopError: Error | undefined = undefined;
    if (capturer !== undefined) {
      try {
        if (capturer.state === audio.AudioState.STATE_RUNNING) await capturer.stop();
      } catch (error) {
        stopError = error instanceof Error ? error : new Error(String(error));
      }
      try { await capturer.release(); }
      catch (error) { stopError = error instanceof Error ? error : new Error(String(error)); }
    }
    if (this.taskActive) {
      this.taskActive = false;
      try { await backgroundTaskManager.stopBackgroundRunning(this.context); }
      catch (error) { if (stopError === undefined) stopError = error instanceof Error ? error : new Error(String(error)); }
    }
    if (stopError !== undefined) throw stopError;
  }

  async release(): Promise<void> { await this.stop(); }

  private async startVisibleTask(): Promise<void> {
    if (this.taskActive) return;
    const wantAgentInfo: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: this.context.abilityInfo.bundleName,
        abilityName: this.context.abilityInfo.name }],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent = await wantAgent.getWantAgent(wantAgentInfo);
    await backgroundTaskManager.startBackgroundRunning(this.context, ['audioRecording'], agent);
    this.taskActive = true;
  }
}
