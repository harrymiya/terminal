import { describe, expect, it } from '@ohos/hypium';
import { buildRemoteCliCommand } from '../../../main/ets/jarvis/RemoteCliModel';

export default function jarvisRemoteCliTest(): void {
  describe('Jarvis remote CLI command policy', () => {
    it('does not pass a Gemini model name to Codex and keeps execution read-only', 0, () => {
      const command: string = buildRemoteCliCommand('codex', 'Gemini 3.8 Flash', 'low', 'inspect project');
      expect(command.indexOf('-m') < 0).assertTrue();
      expect(command.indexOf('--sandbox read-only') >= 0).assertTrue();
      expect(command.indexOf('--skip-git-repo-check') >= 0).assertTrue();
    });

    it('quotes user prompts and supports provider-specific model flags', 0, () => {
      const prompt: string = "inspect $HOME; 'don't run commands'";
      const codex: string = buildRemoteCliCommand('codex', 'gpt-5-codex', '', prompt);
      const claude: string = buildRemoteCliCommand('claude', 'claude-sonnet', '', prompt);
      expect(codex.indexOf("-m 'gpt-5-codex'") >= 0).assertTrue();
      expect(codex.indexOf("'\\''") >= 0).assertTrue();
      expect(claude.indexOf("--model 'claude-sonnet'") >= 0).assertTrue();
    });
  });
}
