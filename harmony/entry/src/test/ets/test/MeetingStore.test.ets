import { describe, expect, it } from '@ohos/hypium';
import { AccountSecretStore } from '../../../main/ets/storage/AccountSecretStore';
import { MeetingRecord, MeetingStore, appendMeetingSegment, recoverInterruptedMeeting } from '../../../main/ets/jarvis/meeting/MeetingStore';

class FakeMeetingSecrets implements AccountSecretStore {
  private account: string = 'alice';
  private readonly values: Map<string, string> = new Map<string, string>();
  activeAccountName(): string { return this.account; }
  async loadSecret(account: string, key: string): Promise<string | undefined> { return this.values.get(`${account}:${key}`); }
  async saveSecret(account: string, key: string, value: string): Promise<void> { this.values.set(`${account}:${key}`, value); }
  storedSecret(account: string, key: string): string | undefined { return this.values.get(`${account}:${key}`); }
  switchAccount(account: string): void { this.account = account; }
}

function meeting(id: string): MeetingRecord {
  return { id, title: '会话评审', startedAt: 100, endedAt: 0, durationMillis: 0, transcript: '',
    segments: [], summary: undefined, status: 'recording', titleManuallyEdited: false };
}

export default function meetingStoreTest(): void {
  describe('account-scoped meeting store', () => {
    it('replaces partial text with one final segment and deduplicates repeated final callbacks', 0, () => {
      let record: MeetingRecord = appendMeetingSegment(meeting('m1'), '我们先看一下', false, 1000);
      record = appendMeetingSegment(record, '我们先看一下当前版本', true, 2000);
      record = appendMeetingSegment(record, '我们先看一下当前版本', true, 2200);
      expect(record.segments.length).assertEqual(1);
      expect(record.transcript).assertEqual('我们先看一下当前版本');
    });

    it('marks a recording interrupted after process recovery and isolates accounts', 0, async () => {
      const secrets: FakeMeetingSecrets = new FakeMeetingSecrets();
      const store: MeetingStore = new MeetingStore(secrets);
      await store.save(meeting('m2'));
      expect((await store.get('m2'))?.status).assertEqual('recording');
      secrets.switchAccount('bob');
      expect(await store.get('m2')).assertEqual(undefined);
      secrets.switchAccount('alice');
      await store.recoverInterrupted();
      expect((await store.get('m2'))?.status).assertEqual('interrupted');
    });

    it('preserves manually edited titles when summarization proposes a replacement', 0, () => {
      const record: MeetingRecord = { id: 'm3', title: '我手动命名', startedAt: 100, endedAt: 0,
        durationMillis: 0, transcript: '', segments: [], summary: undefined, status: 'recording', titleManuallyEdited: true };
      const recovered: MeetingRecord = recoverInterruptedMeeting(record, 9000);
      expect(recovered.title).assertEqual('我手动命名');
      expect(recovered.status).assertEqual('interrupted');
    });

    it('stores transcript segments separately from encrypted meeting metadata', 0, async () => {
      const secrets: FakeMeetingSecrets = new FakeMeetingSecrets();
      const store: MeetingStore = new MeetingStore(secrets);
      let record: MeetingRecord = appendMeetingSegment(meeting('m4'), '第一句会议内容', true, 200);
      record = appendMeetingSegment(record, '第二句会议结论', true, 400);
      await store.save(record);
      const metadata: string | undefined = secrets.storedSecret('alice', 'jarvis.meeting.v1.m4');
      expect(metadata?.includes('第一句会议内容')).assertFalse();
      expect((await store.get('m4'))?.transcript).assertEqual('第一句会议内容\n第二句会议结论');
      expect((await store.get('m4'))?.segments.length).assertEqual(2);
    });
  });
}
