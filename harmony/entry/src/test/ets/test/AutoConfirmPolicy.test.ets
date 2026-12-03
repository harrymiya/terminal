import { describe, expect, it } from '@ohos/hypium';
import { detectPromptSignature, describeDecision, mergeAutoConfirmRecords, AutoConfirmRecord } from '../../../main/ets/settings/AutoConfirmPolicy';

export default function autoConfirmPolicyTest(): void {
  describe('Auto-confirm policy', () => {
    it('recognizes default yes and enter-to-confirm prompts', 0, () => {
      expect(detectPromptSignature('Proceed with changes?\n[Y/n]')).assertContain('[Y/n]');
      expect(detectPromptSignature('Press Enter to continue')).assertContain('Press Enter');
    });

    it('does not approve a focused negative menu option', 0, () => {
      expect(detectPromptSignature('Allow access?\n  Yes\n❯ No, cancel')).assertEqual(undefined);
    });

    it('explains affirmative menu and yes-default decisions', 0, () => {
      const menuDecision = describeDecision('Allow access?\n❯ Yes, proceed');
      expect(menuDecision.selection).assertEqual('选择并确认：Yes, proceed');
      expect(menuDecision.promptType).assertEqual('选择题');
      const yesDecision = describeDecision('Continue? [Y/n]');
      expect(yesDecision.selection).assertEqual('默认选择：是（回车确认）');
      expect(yesDecision.promptType).assertEqual('是否继续');
    });

    it('normalizes spinner noise and retains at most 200 newest records', 0, () => {
      const records: AutoConfirmRecord[] = [];
      for (let i = 0; i < 205; i++) records.push({ id: `${i}`, createdAt: i, taskName: 'task', prompt: 'prompt', selection: 'yes', promptType: 'default' });
      const merged = mergeAutoConfirmRecords(records, []);
      expect(merged.length).assertEqual(200);
      expect(merged[0].id).assertEqual('204');
      expect(detectPromptSignature('Continue (2.5s) ⠋\n[Y/n]')).assertContain('[Y/n]');
    });
  });
}
