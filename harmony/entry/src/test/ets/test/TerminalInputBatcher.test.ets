import { describe, expect, it } from '@ohos/hypium';
import { TerminalInputBatcher } from '../../../main/ets/terminal/TerminalInputBatcher';

export default function terminalInputBatcherTests(): void {
  describe('TerminalInputBatcher', (): void => {
    it('combines typed characters and flushes them before Enter', 0, (): void => {
      const sent: string[] = [];
      const batcher: TerminalInputBatcher = new TerminalInputBatcher((text: string): void => { sent.push(text); }, 1000);

      batcher.enqueue('c');
      batcher.enqueue('d');
      batcher.enqueue('s');
      expect(sent.length).assertEqual(0);

      batcher.enqueue('\r');
      expect(sent.length).assertEqual(2);
      expect(sent[0]).assertEqual('cds');
      expect(sent[1]).assertEqual('\r');
      batcher.dispose();
    });

    it('flushes pending text before an immediate control sequence', 0, (): void => {
      const sent: string[] = [];
      const batcher: TerminalInputBatcher = new TerminalInputBatcher((text: string): void => { sent.push(text); }, 1000);

      batcher.enqueue('x');
      batcher.enqueue('\u001b[A');
      expect(sent.length).assertEqual(2);
      expect(sent[0]).assertEqual('x');
      expect(sent[1]).assertEqual('\u001b[A');
      batcher.dispose();
    });

    it('flushes a typed burst after its short idle window', 0, async (): Promise<void> => {
      const sent: string[] = [];
      const batcher: TerminalInputBatcher = new TerminalInputBatcher((text: string): void => { sent.push(text); }, 10);

      batcher.enqueue('o');
      batcher.enqueue('k');
      await new Promise<void>((resolve): void => { setTimeout(resolve, 30); });

      expect(sent.length).assertEqual(1);
      expect(sent[0]).assertEqual('ok');
      batcher.dispose();
    });
  });
}
