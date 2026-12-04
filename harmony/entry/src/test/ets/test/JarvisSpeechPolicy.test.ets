import { describe, expect, it } from '@ohos/hypium';
import { correctJarvisSpeech, filterSpeechForSynthesis, speechMatchesWakeWord } from '../../../main/ets/jarvis/VoicePerceptor';

export default function jarvisSpeechPolicyTest(): void {
  describe('Jarvis speech policy', () => {
    it('corrects common developer-tool recognition errors and removes leading fillers', 0, () => {
      expect(correctJarvisSpeech('嗯，扣代克斯帮我看着干活啊')).assertEqual('Codex 帮我看着干活');
    });

    it('matches a wake word after spacing and punctuation normalization', 0, () => {
      expect(speechMatchesWakeWord('Jar vis，请继续', 'Jarvis')).assertTrue();
      expect(speechMatchesWakeWord('请继续', 'Jarvis')).assertFalse();
    });

    it('removes markdown before text-to-speech without exposing code blocks', 0, () => {
      expect(filterSpeechForSynthesis('已完成 `git pull`。\n```sh\nrm -rf /\n```'))
        .assertEqual('已完成 git pull。相关代码已准备好。');
    });
  });
}
