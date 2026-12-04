import { textToSpeech } from '@kit.CoreSpeechKit';
import util from '@ohos.util';
import { filterSpeechForSynthesis } from './VoicePerceptor';

interface SpeechEngineExtraParams extends Record<string, Object> {
  style: string;
  locate: string;
  name: string;
  isBackStage: boolean;
}

export interface VoiceSynthesisOptions {
  speed: number;
  pitch: number;
  volume: number;
  allowBackgroundPlayback: boolean;
}

/** Uses the device's offline HarmonyOS TTS engine with adjustable speed/pitch and interruption. */
export class VoiceSynthesizer {
  private engine: textToSpeech.TextToSpeechEngine | undefined = undefined;
  private sequence: number = 0;
  private readonly engineName: string = 'remote_dev_terminal_jarvis';

  async speak(text: string, options: VoiceSynthesisOptions): Promise<void> {
    const cleaned: string = filterSpeechForSynthesis(text);
    if (cleaned.length === 0) return;
    const engine: textToSpeech.TextToSpeechEngine = await this.getEngine(options.allowBackgroundPlayback);
    const params: textToSpeech.SpeakParams = {
      requestId: `jarvis-${Date.now()}-${this.sequence++}`,
      extraParams: {
        speed: clamp(options.speed, 0.5, 2), pitch: clamp(options.pitch, 0.5, 2),
        volume: clamp(options.volume, 0, 2), languageContext: 'zh-CN', audioType: 'pcm'
      }
    };
    engine.speak(cleaned, params);
  }

  async interrupt(): Promise<void> {
    this.engine?.stop();
  }

  async release(): Promise<void> {
    const engine: textToSpeech.TextToSpeechEngine | undefined = this.engine;
    this.engine = undefined;
    engine?.shutdown();
  }

  private async getEngine(allowBackgroundPlayback: boolean): Promise<textToSpeech.TextToSpeechEngine> {
    if (this.engine !== undefined) return this.engine;
    const extraParams: SpeechEngineExtraParams = {
      style: 'interaction-broadcast', locate: 'CN', name: this.engineName,
      isBackStage: allowBackgroundPlayback
    };
    this.engine = await textToSpeech.createEngine({ language: 'zh-CN', person: 13, online: 1, extraParams });
    this.engine.setListener({
      onStart: (_requestId: string, _response: textToSpeech.StartResponse): void => {},
      onComplete: (_requestId: string, _response: textToSpeech.CompleteResponse): void => {},
      onStop: (_requestId: string, _response: textToSpeech.StopResponse): void => {},
      onError: (_requestId: string, _code: number, message: string): void => { console.warn(`Jarvis TTS: ${message}`); },
      onData: (_requestId: string, _audio: ArrayBuffer, _response: textToSpeech.SynthesisResponse): void => {}
    });
    return this.engine;
  }
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.min(maximum, Math.max(minimum, Number.isFinite(value) ? value : 1));
}
