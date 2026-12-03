import util from '@ohos.util';
import { AccountSettings } from '../model/Models';
import { LocalStore, localStore } from '../storage/LocalStore';
import { AutoConfirmDecision, AutoConfirmRecord, describeDecision, detectPromptSignature, mergeAutoConfirmRecords } from './AutoConfirmPolicy';

export interface AutoConfirmAdapter {
  loadSettings(): Promise<AccountSettings>;
  saveSettings(settings: AccountSettings): Promise<void>;
  sendInput(sessionId: string, text: string): Promise<void>;
  taskName(sessionId: string): string;
  onPending(sessionId: string, deadline: number, signature: string, remainingSeconds: number): void;
  onCancelled(sessionId: string): void;
  onTriggered(sessionId: string, signature: string): void;
}

interface PendingConfirmation {
  signature: string;
  deadline: number;
  timerId: number;
}

/** Account-scoped prompt matcher with independent per-session countdowns. */
export class AutoConfirmEngine {
  private readonly store: LocalStore;
  private adapter: AutoConfirmAdapter | undefined = undefined;
  private enabled: boolean = false;
  private delaySeconds: number = 3;
  private settingsLoaded: boolean = false;
  private readonly pending: Map<string, PendingConfirmation> = new Map<string, PendingConfirmation>();
  private readonly handled: Map<string, string> = new Map<string, string>();

  constructor(store: LocalStore = localStore) {
    this.store = store;
  }

  configure(adapter: AutoConfirmAdapter): void {
    this.adapter = adapter;
    this.settingsLoaded = false;
    void this.refreshSettings();
  }

  async setEnabled(enabled: boolean, delaySeconds: number): Promise<void> {
    const adapter: AutoConfirmAdapter | undefined = this.adapter;
    if (adapter === undefined) throw new Error('自动确认尚未初始化');
    const settings: AccountSettings = await adapter.loadSettings();
    settings.autoEnterEnabled = enabled;
    settings.autoEnterDelaySeconds = Math.min(30, Math.max(1, Math.round(delaySeconds)));
    await adapter.saveSettings(settings);
    this.enabled = settings.autoEnterEnabled;
    this.delaySeconds = settings.autoEnterDelaySeconds;
    this.settingsLoaded = true;
    if (!enabled) for (const sessionId of Array.from(this.pending.keys())) this.cancel(sessionId);
  }

  observe(sessionId: string, visibleScreen: string): void {
    const adapter: AutoConfirmAdapter | undefined = this.adapter;
    if (adapter === undefined) return;
    if (!this.settingsLoaded) {
      void this.refreshSettings();
      return;
    }
    if (!this.enabled) {
      this.cancel(sessionId);
      return;
    }
    const signature: string | undefined = detectPromptSignature(visibleScreen);
    if (signature === undefined) {
      this.cancel(sessionId);
      this.handled.delete(sessionId);
      return;
    }
    if (this.handled.get(sessionId) === signature) return;
    const current: PendingConfirmation | undefined = this.pending.get(sessionId);
    if (current !== undefined && current.signature === signature) {
      this.publishPending(sessionId, current);
      return;
    }
    if (current !== undefined) this.clearPending(sessionId, current);
    const pending: PendingConfirmation = {
      signature,
      deadline: Date.now() + this.delaySeconds * 1000,
      timerId: 0
    };
    this.pending.set(sessionId, pending);
    this.publishPending(sessionId, pending);
    this.scheduleTick(sessionId, pending);
  }

  cancel(sessionId: string): void {
    const pending: PendingConfirmation | undefined = this.pending.get(sessionId);
    if (pending === undefined) return;
    this.handled.set(sessionId, pending.signature);
    this.clearPending(sessionId, pending);
    this.adapter?.onCancelled(sessionId);
  }

  async loadDecisionRecords(): Promise<AutoConfirmRecord[]> {
    return await this.store.loadAutoConfirmRecords();
  }

  async clearDecisionRecords(): Promise<void> {
    await this.store.saveAutoConfirmRecords([]);
  }

  private async refreshSettings(): Promise<void> {
    const adapter: AutoConfirmAdapter | undefined = this.adapter;
    if (adapter === undefined) return;
    try {
      const settings: AccountSettings = await adapter.loadSettings();
      this.enabled = settings.autoEnterEnabled;
      this.delaySeconds = Math.min(30, Math.max(1, settings.autoEnterDelaySeconds));
      this.settingsLoaded = true;
      if (!this.enabled) for (const sessionId of Array.from(this.pending.keys())) this.cancel(sessionId);
    } catch (error) {
      this.enabled = false;
      this.settingsLoaded = true;
      console.warn(`Auto-confirm settings are unavailable: ${errorText(error)}`);
    }
  }

  private publishPending(sessionId: string, pending: PendingConfirmation): void {
    const remaining: number = Math.max(0, Math.ceil((pending.deadline - Date.now()) / 1000));
    this.adapter?.onPending(sessionId, pending.deadline, pending.signature, remaining);
  }

  private scheduleTick(sessionId: string, pending: PendingConfirmation): void {
    pending.timerId = setTimeout((): void => { void this.tick(sessionId, pending); }, 1000);
  }

  private async tick(sessionId: string, pending: PendingConfirmation): Promise<void> {
    if (this.pending.get(sessionId) !== pending) return;
    if (!this.enabled) {
      this.cancel(sessionId);
      return;
    }
    if (Date.now() < pending.deadline) {
      this.publishPending(sessionId, pending);
      this.scheduleTick(sessionId, pending);
      return;
    }
    this.pending.delete(sessionId);
    this.handled.set(sessionId, pending.signature);
    this.adapter?.onCancelled(sessionId);
    try {
      await this.adapter?.sendInput(sessionId, '\r');
      await this.recordDecision(sessionId, pending.signature);
      this.adapter?.onTriggered(sessionId, pending.signature);
    } catch (error) {
      console.warn(`Auto-confirm input failed: ${errorText(error)}`);
    }
  }

  private clearPending(sessionId: string, pending: PendingConfirmation): void {
    clearTimeout(pending.timerId);
    this.pending.delete(sessionId);
  }

  private async recordDecision(sessionId: string, signature: string): Promise<void> {
    const decision: AutoConfirmDecision = describeDecision(signature);
    const existing: AutoConfirmRecord[] = await this.store.loadAutoConfirmRecords();
    const record: AutoConfirmRecord = {
      id: util.generateRandomUUID(),
      createdAt: Date.now(),
      taskName: this.adapter?.taskName(sessionId) ?? sessionId,
      prompt: signature.slice(0, 5000),
      selection: decision.selection.slice(0, 500),
      promptType: decision.promptType
    };
    await this.store.saveAutoConfirmRecords(mergeAutoConfirmRecords([record], existing));
  }
}

export const autoConfirmEngine: AutoConfirmEngine = new AutoConfirmEngine();

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}
