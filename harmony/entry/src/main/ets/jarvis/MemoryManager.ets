import { LocalStore, localStore } from '../storage/LocalStore';
import { AccountSecretStore } from '../storage/AccountSecretStore';

export interface JarvisMemoryPersistence extends AccountSecretStore {}

export interface JarvisConversationTurn {
  role: string;
  content: string;
  toolName: string;
  createdAt: number;
}

export interface JarvisMemoryEntry {
  id: string;
  content: string;
  createdAt: number;
  updatedAt: number;
}

interface StoredConversation {
  turns: JarvisConversationTurn[];
}

interface StoredMemories {
  entries: JarvisMemoryEntry[];
}

interface ScoredMemory {
  entry: JarvisMemoryEntry;
  score: number;
}

const CONVERSATION_KEY: string = 'jarvis.conversation.v1';
const MEMORY_KEY: string = 'jarvis.memory.v1';
const MAX_TURNS: number = 24;
const MAX_MEMORIES: number = 200;

/** Short dialogue and long-term memories are separately encrypted under the active account. */
export class MemoryManager {
  private readonly persistence: AccountSecretStore;
  private readonly accountProvider: () => string;
  private loadedAccount: string = '';
  private turns: JarvisConversationTurn[] = [];
  private entries: JarvisMemoryEntry[] = [];

  constructor(persistence: AccountSecretStore = localStore,
    accountProvider: () => string = (): string => persistence.activeAccountName()) {
    this.persistence = persistence;
    this.accountProvider = accountProvider;
  }

  async record(content: string): Promise<void> {
    const value: string = content.trim().replace(/\s+/g, ' ').slice(0, 1200);
    if (value.length === 0) return;
    await this.loadCurrentAccount();
    const normalized: string = value.toLocaleLowerCase();
    const existing: JarvisMemoryEntry | undefined = this.entries.find((entry: JarvisMemoryEntry): boolean =>
      entry.content.toLocaleLowerCase() === normalized);
    const now: number = Date.now();
    if (existing !== undefined) {
      existing.updatedAt = now;
    } else {
      this.entries.push({ id: `${now}-${this.entries.length}`, content: value, createdAt: now, updatedAt: now });
    }
    if (this.entries.length > MAX_MEMORIES) this.entries.splice(0, this.entries.length - MAX_MEMORIES);
    await this.saveMemories();
  }

  async forget(query: string): Promise<number> {
    await this.loadCurrentAccount();
    const terms: string[] = memoryTerms(query);
    const before: number = this.entries.length;
    this.entries = this.entries.filter((entry: JarvisMemoryEntry): boolean =>
      !entryMatches(entry.content, terms));
    if (this.entries.length !== before) await this.saveMemories();
    return before - this.entries.length;
  }

  async recall(query: string, limit: number = 5): Promise<string> {
    await this.loadCurrentAccount();
    const terms: string[] = memoryTerms(query);
    if (terms.length === 0) return '';
    const ranked: ScoredMemory[] = [];
    for (const entry of this.entries) {
      const score: number = memoryScore(entry.content, terms);
      if (score > 0) ranked.push({ entry, score });
    }
    ranked.sort((left, right): number => right.score - left.score || right.entry.updatedAt - left.entry.updatedAt);
    return ranked.slice(0, Math.max(1, Math.min(10, limit)))
      .map((item): string => `- ${item.entry.content}`).join('\n').slice(0, 3600);
  }

  async recordConversation(role: string, content: string, toolName: string = ''): Promise<void> {
    const cleanContent: string = content.trim().slice(0, 2400);
    if (cleanContent.length === 0) return;
    await this.loadCurrentAccount();
    const safeRole: string = role === 'assistant' || role === 'tool' ? role : 'user';
    this.turns.push({ role: safeRole, content: cleanContent, toolName: toolName.slice(0, 80), createdAt: Date.now() });
    if (this.turns.length > MAX_TURNS) this.turns.splice(0, this.turns.length - MAX_TURNS);
    await this.saveConversation();
  }

  async getConversation(): Promise<JarvisConversationTurn[]> {
    await this.loadCurrentAccount();
    return this.turns.map((turn: JarvisConversationTurn): JarvisConversationTurn => ({
      role: turn.role, content: turn.content, toolName: turn.toolName, createdAt: turn.createdAt
    }));
  }

  async summarize(): Promise<string> {
    await this.loadCurrentAccount();
    return this.turns.slice(-8).map((turn: JarvisConversationTurn): string => {
      const label: string = turn.role === 'user' ? '用户' : turn.role === 'tool' ? `工具 ${turn.toolName}` : 'Jarvis';
      return `${label}：${turn.content}`;
    }).join('\n').slice(0, 3600);
  }

  private async loadCurrentAccount(): Promise<void> {
    const account: string = this.accountProvider();
    if (account === this.loadedAccount) return;
    this.loadedAccount = account;
    this.turns = readTurns(await this.persistence.loadSecret(account, CONVERSATION_KEY));
    this.entries = readEntries(await this.persistence.loadSecret(account, MEMORY_KEY));
  }

  private async saveConversation(): Promise<void> {
    await this.persistence.saveSecret(this.loadedAccount, CONVERSATION_KEY, JSON.stringify({ turns: this.turns }));
  }

  private async saveMemories(): Promise<void> {
    await this.persistence.saveSecret(this.loadedAccount, MEMORY_KEY, JSON.stringify({ entries: this.entries }));
  }
}

function readTurns(serialized: string | undefined): JarvisConversationTurn[] {
  if (serialized === undefined || serialized.length === 0) return [];
  try {
    const parsed = JSON.parse(serialized) as StoredConversation;
    if (!Array.isArray(parsed.turns)) return [];
    return parsed.turns.filter((turn: JarvisConversationTurn): boolean =>
      typeof turn.role === 'string' && typeof turn.content === 'string')
      .slice(-MAX_TURNS);
  } catch (_) { return []; }
}

function readEntries(serialized: string | undefined): JarvisMemoryEntry[] {
  if (serialized === undefined || serialized.length === 0) return [];
  try {
    const parsed = JSON.parse(serialized) as StoredMemories;
    if (!Array.isArray(parsed.entries)) return [];
    return parsed.entries.filter((entry: JarvisMemoryEntry): boolean =>
      typeof entry.id === 'string' && typeof entry.content === 'string')
      .slice(-MAX_MEMORIES);
  } catch (_) { return []; }
}

function memoryTerms(value: string): string[] {
  const matches: string[] = value.toLocaleLowerCase().match(/[a-z0-9_.-]{2,}|[\u4e00-\u9fff]{2,}/g) ?? [];
  const terms: string[] = [];
  for (const match of matches) {
    const term: string = match;
    if (/^[\u4e00-\u9fff]+$/.test(term) && term.length > 5) {
      for (let index: number = 0; index < term.length - 1; index++) terms.push(term.slice(index, index + 2));
    } else {
      terms.push(term);
    }
  }
  return terms;
}

function memoryScore(content: string, terms: string[]): number {
  const normalized: string = content.toLocaleLowerCase();
  let score: number = 0;
  for (const term of terms) if (normalized.includes(term)) score++;
  return score;
}

function entryMatches(content: string, terms: string[]): boolean {
  if (terms.length === 0) return false;
  const normalized: string = content.toLocaleLowerCase();
  return terms.some((term: string): boolean => normalized.includes(term));
}
