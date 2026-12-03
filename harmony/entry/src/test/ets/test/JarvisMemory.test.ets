import { describe, expect, it } from '@ohos/hypium';
import { JarvisMemoryPersistence, MemoryManager } from '../../../main/ets/jarvis/MemoryManager';

class FakeMemoryPersistence implements JarvisMemoryPersistence {
  readonly values: Map<string, string> = new Map<string, string>();

  activeAccountName(): string { return 'local'; }

  async loadSecret(account: string, key: string): Promise<string | undefined> {
    return this.values.get(`${account}:${key}`);
  }

  async saveSecret(account: string, key: string, value: string): Promise<void> {
    this.values.set(`${account}:${key}`, value);
  }
}

export default function jarvisMemoryTest(): void {
  describe('Jarvis account-scoped memory', () => {
    it('keeps long memory isolated per signed-in account', 0, async () => {
      const persistence: FakeMemoryPersistence = new FakeMemoryPersistence();
      const alice: MemoryManager = new MemoryManager(persistence, (): string => 'alice');
      const bob: MemoryManager = new MemoryManager(persistence, (): string => 'bob');
      await alice.record('Alice prefers short spoken replies');
      expect((await alice.recall('spoken replies')).indexOf('Alice') >= 0).assertTrue();
      expect(await bob.recall('spoken replies')).assertEqual('');
    });

    it('keeps recent conversation bounded and summarizes user-visible turns', 0, async () => {
      const persistence: FakeMemoryPersistence = new FakeMemoryPersistence();
      const memory: MemoryManager = new MemoryManager(persistence, (): string => 'local');
      await memory.recordConversation('user', 'Continue the Harmony app implementation');
      await memory.recordConversation('assistant', 'I will resume the approved Harmony plan.');
      const summary: string = await memory.summarize();
      expect(summary.indexOf('Continue the Harmony app implementation') >= 0).assertTrue();
      for (let index = 0; index < 40; index++) await memory.recordConversation('user', `turn ${index}`);
      expect((await memory.getConversation()).length <= 24).assertTrue();
    });

    it('deduplicates equivalent long-memory entries and returns relevant items first', 0, async () => {
      const persistence: FakeMemoryPersistence = new FakeMemoryPersistence();
      const memory: MemoryManager = new MemoryManager(persistence, (): string => 'local');
      await memory.record('Use HarmonyOS 7 as the minimum target');
      await memory.record('Use HarmonyOS 7 as the minimum target');
      await memory.record('The favorite terminal theme is dark blue');
      const recalled: string = await memory.recall('minimum HarmonyOS target');
      expect(recalled.split('\n').length).assertEqual(1);
      expect(recalled.indexOf('minimum target') >= 0).assertTrue();
    });
  });
}
