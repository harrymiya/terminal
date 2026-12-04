import { describe, expect, it } from '@ohos/hypium';
import { canContinueAudioInBackground, canStartMicrophoneCapture } from '../../../main/ets/jarvis/AudioTaskService';

export default function audioLifecyclePolicyTest(): void {
  describe('visible audio lifecycle policy', () => {
    it('requires user microphone permission before any capture starts', 0, () => {
      expect(canStartMicrophoneCapture(false)).assertFalse();
      expect(canStartMicrophoneCapture(true)).assertTrue();
    });

    it('continues recording in background only while the system recording task is active', 0, () => {
      expect(canContinueAudioInBackground(false, true)).assertFalse();
      expect(canContinueAudioInBackground(true, false)).assertFalse();
      expect(canContinueAudioInBackground(true, true)).assertTrue();
    });
  });
}
