import { AccountSecretStore } from '../../storage/AccountSecretStore';

export interface MeetingSegment {
  text: string;
  isFinal: boolean;
  time: number;
}

export interface MeetingRecord {
  id: string;
  title: string;
  startedAt: number;
  endedAt: number;
  durationMillis: number;
  transcript: string;
  segments: MeetingSegment[];
  summary: string | undefined;
  status: string;
  titleManuallyEdited: boolean;
}

export function appendMeetingSegment(record: MeetingRecord, text: string, isFinal: boolean, time: number): MeetingRecord {
  const value: string = text.trim();
  if (value.length === 0) return record;
  const segments: MeetingSegment[] = record.segments.map((segment: MeetingSegment): MeetingSegment => ({
    text: segment.text, isFinal: segment.isFinal, time: segment.time
  }));
  const last: MeetingSegment | undefined = segments.length > 0 ? segments[segments.length - 1] : undefined;
  if (last !== undefined && !last.isFinal && !isFinal) {
    segments[segments.length - 1] = { text: value, isFinal: false, time };
  } else if (last !== undefined && !last.isFinal && isFinal) {
    segments[segments.length - 1] = { text: value, isFinal: true, time };
  } else if (last === undefined || !isFinal || last.text !== value) {
    segments.push({ text: value, isFinal, time });
  }
  const transcript: string = segments.map((segment: MeetingSegment): string => segment.text).join('\n');
  return {
    id: record.id, title: record.title, startedAt: record.startedAt, endedAt: record.endedAt,
    durationMillis: record.durationMillis, transcript, segments, summary: record.summary,
    status: record.status, titleManuallyEdited: record.titleManuallyEdited
  };
}

export function recoverInterruptedMeeting(record: MeetingRecord, recoveredAt: number): MeetingRecord {
  if (record.status !== 'recording') return cloneMeeting(record);
  return {
    id: record.id, title: record.title, startedAt: record.startedAt, endedAt: recoveredAt,
    durationMillis: Math.max(record.durationMillis, recoveredAt - record.startedAt), transcript: record.transcript,
    segments: record.segments.map((segment: MeetingSegment): MeetingSegment => ({
      text: segment.text, isFinal: segment.isFinal, time: segment.time
    })), summary: record.summary, status: 'interrupted', titleManuallyEdited: record.titleManuallyEdited
  };
}

/** Account-scoped meeting repository. Each encrypted secret stores one meeting to keep writes bounded. */
export class MeetingStore {
  private readonly secrets: AccountSecretStore;
  private readonly indexKey: string = 'jarvis.meetings.index.v1';
  private readonly recordPrefix: string = 'jarvis.meeting.v1.';

  constructor(secrets: AccountSecretStore) { this.secrets = secrets; }

  async save(record: MeetingRecord): Promise<void> {
    const account: string = this.secrets.activeAccountName();
    const storageKey: string = this.key(record.id);
    const previous: string | undefined = await this.secrets.loadSecret(account, storageKey);
    const oldCount: number = readSegmentCount(previous);
    for (let index: number = oldCount; index < record.segments.length; index++) {
      await this.saveSegment(account, record.id, index, record.segments[index]);
    }
    if (record.segments.length > 0 && record.segments.length <= oldCount) {
      const lastIndex: number = record.segments.length - 1;
      await this.saveSegment(account, record.id, lastIndex, record.segments[lastIndex]);
    }
    for (let index: number = record.segments.length; index < oldCount; index++) {
      await this.secrets.saveSecret(account, this.segmentKey(record.id, index), '');
    }
    const envelope: StoredMeetingEnvelope = {
      id: record.id, title: record.title, startedAt: record.startedAt, endedAt: record.endedAt,
      durationMillis: record.durationMillis, summary: record.summary, status: record.status,
      titleManuallyEdited: record.titleManuallyEdited, segmentCount: record.segments.length
    };
    await this.secrets.saveSecret(account, storageKey, JSON.stringify(envelope));
    const ids: string[] = await this.loadIds(account);
    if (!ids.includes(record.id)) ids.unshift(record.id);
    await this.secrets.saveSecret(account, this.indexKey, JSON.stringify(ids.slice(0, 500)));
  }

  async get(id: string): Promise<MeetingRecord | undefined> {
    const value: string | undefined = await this.secrets.loadSecret(this.secrets.activeAccountName(), this.key(id));
    if (value === undefined || value.length === 0) return undefined;
    try { return await this.decodeRecord(this.secrets.activeAccountName(), value, id); } catch (_) { return undefined; }
  }

  async list(): Promise<MeetingRecord[]> {
    const account: string = this.secrets.activeAccountName();
    const ids: string[] = await this.loadIds(account);
    const rows: MeetingRecord[] = [];
    for (const id of ids) {
      const value: string | undefined = await this.secrets.loadSecret(account, this.key(id));
      if (value === undefined || value.length === 0) continue;
      try { rows.push(await this.decodeRecord(account, value, id)); } catch (_) {}
    }
    rows.sort((left: MeetingRecord, right: MeetingRecord): number => right.startedAt - left.startedAt);
    return rows;
  }

  async delete(id: string): Promise<void> {
    const account: string = this.secrets.activeAccountName();
    const stored: string | undefined = await this.secrets.loadSecret(account, this.key(id));
    const count: number = readSegmentCount(stored);
    for (let index: number = 0; index < count; index++) {
      await this.secrets.saveSecret(account, this.segmentKey(id, index), '');
    }
    await this.secrets.saveSecret(account, this.key(id), '');
    const ids: string[] = await this.loadIds(account);
    await this.secrets.saveSecret(account, this.indexKey, JSON.stringify(ids.filter((item: string): boolean => item !== id)));
  }

  async rename(id: string, title: string): Promise<MeetingRecord | undefined> {
    const record: MeetingRecord | undefined = await this.get(id);
    if (record === undefined) return undefined;
    record.title = title.trim().slice(0, 120) || record.title;
    record.titleManuallyEdited = true;
    await this.save(record);
    return record;
  }

  async recoverInterrupted(recoveredAt: number = Date.now()): Promise<number> {
    let recovered: number = 0;
    for (const record of await this.list()) {
      if (record.status === 'recording') {
        await this.save(recoverInterruptedMeeting(record, recoveredAt));
        recovered++;
      }
    }
    return recovered;
  }

  private async loadIds(account: string): Promise<string[]> {
    const value: string | undefined = await this.secrets.loadSecret(account, this.indexKey);
    if (value === undefined || value.length === 0) return [];
    try {
      const parsed = JSON.parse(value) as string[];
      return Array.isArray(parsed) ? parsed.filter((id: string): boolean => typeof id === 'string' && id.length > 0) : [];
    } catch (_) { return []; }
  }

  private async decodeRecord(account: string, value: string, id: string): Promise<MeetingRecord> {
    const parsed = JSON.parse(value) as StoredMeetingEnvelope;
    if (parsed.segmentCount === undefined) return normalizeMeeting(parsed as MeetingRecord);
    const segments: MeetingSegment[] = [];
    for (let index: number = 0; index < parsed.segmentCount; index++) {
      const serialized: string | undefined = await this.secrets.loadSecret(account, this.segmentKey(id, index));
      if (serialized === undefined || serialized.length === 0) continue;
      try { segments.push(JSON.parse(serialized) as MeetingSegment); } catch (_) {}
    }
    const record: MeetingRecord = {
      id: parsed.id ?? id, title: parsed.title ?? '会议', startedAt: parsed.startedAt ?? 0,
      endedAt: parsed.endedAt ?? 0, durationMillis: parsed.durationMillis ?? 0,
      transcript: segments.map((segment: MeetingSegment): string => segment.text).join('\n'),
      segments, summary: parsed.summary, status: parsed.status ?? 'completed',
      titleManuallyEdited: parsed.titleManuallyEdited ?? false
    };
    return normalizeMeeting(record);
  }

  private key(id: string): string { return `${this.recordPrefix}${encodeURIComponent(id)}`; }
  private segmentKey(id: string, index: number): string { return `${this.key(id)}.segment.${index}`; }
  private async saveSegment(account: string, id: string, index: number, segment: MeetingSegment): Promise<void> {
    await this.secrets.saveSecret(account, this.segmentKey(id, index), JSON.stringify(segment));
  }
}

interface StoredMeetingEnvelope {
  id?: string;
  title?: string;
  startedAt?: number;
  endedAt?: number;
  durationMillis?: number;
  summary?: string;
  status?: string;
  titleManuallyEdited?: boolean;
  segmentCount?: number;
  transcript?: string;
  segments?: MeetingSegment[];
}

function readSegmentCount(value: string | undefined): number {
  if (value === undefined || value.length === 0) return 0;
  try {
    const parsed = JSON.parse(value) as StoredMeetingEnvelope;
    return parsed.segmentCount ?? 0;
  } catch (_) { return 0; }
}

function normalizeMeeting(record: MeetingRecord): MeetingRecord {
  const segments: MeetingSegment[] = Array.isArray(record.segments) ? record.segments : [];
  return {
    id: record.id, title: record.title, startedAt: record.startedAt, endedAt: record.endedAt,
    durationMillis: record.durationMillis, transcript: record.transcript ?? segments.map((item): string => item.text).join('\n'),
    segments, summary: record.summary, status: record.status, titleManuallyEdited: record.titleManuallyEdited
  };
}

function cloneMeeting(record: MeetingRecord): MeetingRecord {
  return normalizeMeeting(record);
}
