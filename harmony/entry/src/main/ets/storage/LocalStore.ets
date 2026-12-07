import common from '@ohos.app.ability.common';
import { AccountSecretStore } from './AccountSecretStore';
import preferences from '@ohos.data.preferences';
import util from '@ohos.util';
import {
  AccountSettings,
  AgentPreset,
  DownloadedFileRecord,
  HostProfile,
  OperationLogEntry,
  TerminalTask,
  WechatFriendOpenIdMapping,
  defaultAccountSettings,
  defaultAgentPresets,
  deserializeAccountSettings,
  deserializeAgentPresets,
  deserializeHostProfiles,
  deserializeHostProfilesForMigration,
  normalizeAccountName,
  serializeAccountSettings,
  serializeAgentPresets,
  serializeHostProfiles
} from '../model/Models';
import { SecretVault } from './SecretVault';
import { SessionStore } from './SessionStore';
import { PendingSessionMutation, SessionMutationMethod, SyncSessionItem } from '../sync/SyncConflict';
import { AutoConfirmRecord, mergeAutoConfirmRecords } from '../settings/AutoConfirmPolicy';
import { mergeOperationLogs as mergeOperationLogEntries } from '../history/OperationLogPolicy';
import { sha256Hex } from '../util/Utf8';
import {
  PendingManagementSync,
  emptyManagementSync,
  markAgentsDirty,
  markHostDeleted,
  markHostDirty,
  markWorkspaceDirty,
  markWorkspaceOrderDirty,
  normalizeManagementSync,
  remapPendingHostId,
  clearHostUpsert,
  clearHostDelete,
  clearWorkspaceMutation,
  clearAgentsMutation
} from '../sync/ManagementMutationQueue';

interface LegacySettingsWithSecrets {
  sync_token?: string;
  syncToken?: string;
  jarvis_model_api_key?: string;
  jarvisModelApiKey?: string;
  jarvis_cloud_asr_key?: string;
  jarvisCloudAsrKey?: string;
}

/** Account-scoped preferences plus encrypted relational history. */
export class LocalStore implements AccountSecretStore {
  private preferencesStore: preferences.Preferences | undefined = undefined;
  private activeAccount: string = 'local';
  private readonly sessionStore: SessionStore = new SessionStore();
  private readonly vault: SecretVault = new SecretVault();
  private readonly accountIdCache: Map<string, string> = new Map<string, string>();

  async initialize(context: common.Context): Promise<void> {
    if (this.preferencesStore !== undefined) return;
    this.preferencesStore = await preferences.getPreferences(context, 'remote_dev_terminal_harmony');
    await this.sessionStore.initialize(context);
    const savedAccount = await this.readGlobalString('active_account');
    const legacyAccount = await this.readGlobalString('sync_username');
    this.activeAccount = normalizeAccountName(savedAccount.length > 0 ? savedAccount : legacyAccount);
    await this.migrateLegacyPreferences();
    this.sessionStore.switchAccount(await this.accountId(this.activeAccount));
  }

  activeAccountName(): string {
    return this.activeAccount;
  }

  async switchAccount(account: string): Promise<void> {
    this.requirePreferences();
    this.activeAccount = normalizeAccountName(account);
    const preferencesStore = this.requirePreferences();
    await preferencesStore.put('active_account', this.activeAccount);
    await preferencesStore.put('sync_username', this.activeAccount === 'local' ? '' : this.activeAccount);
    await preferencesStore.flush();
    this.sessionStore.switchAccount(await this.accountId(this.activeAccount));
  }

  async loadHosts(): Promise<HostProfile[]> {
    const serialized = await this.readAccountString(this.activeAccount, 'hosts');
    const hosts = deserializeHostProfiles(serialized);
    for (const host of hosts) {
      const password = await this.loadSecret(this.activeAccount, this.hostPasswordKey(host.id));
      if (password !== undefined) host.password = password;
    }
    return hosts;
  }

  async saveHosts(hosts: HostProfile[]): Promise<void> {
    const previous = deserializeHostProfiles(await this.readAccountString(this.activeAccount, 'hosts'));
    const nextIds = new Set<string>();
    for (const host of hosts) {
      nextIds.add(host.id);
      if (host.password !== undefined) {
        if (host.password.length > 0) {
          await this.saveSecret(this.activeAccount, this.hostPasswordKey(host.id), host.password);
        } else {
          await this.removeSecret(this.activeAccount, this.hostPasswordKey(host.id));
        }
      }
    }
    for (const oldHost of previous) {
      if (!nextIds.has(oldHost.id)) await this.removeSecret(this.activeAccount, this.hostPasswordKey(oldHost.id));
    }
    await this.writeAccountString(this.activeAccount, 'hosts', serializeHostProfiles(hosts));
  }

  async loadAgents(): Promise<AgentPreset[]> {
    const serialized = await this.readAccountString(this.activeAccount, 'agents');
    if (serialized.length === 0) return defaultAgentPresets();
    return deserializeAgentPresets(serialized);
  }

  async saveAgents(agents: AgentPreset[]): Promise<void> {
    await this.writeAccountString(this.activeAccount, 'agents', serializeAgentPresets(agents));
  }

  async loadPendingManagementSync(): Promise<PendingManagementSync> {
    const serialized: string = await this.readAccountString(this.activeAccount, 'management_sync_queue');
    if (serialized.length === 0) return emptyManagementSync();
    try {
      return normalizeManagementSync(JSON.parse(serialized) as PendingManagementSync);
    } catch (_) {
      return emptyManagementSync();
    }
  }

  async markHostDirty(hostId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => markHostDirty(queue, hostId));
  }

  async markHostDeleted(hostId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => markHostDeleted(queue, hostId));
  }

  async markWorkspaceDirty(hostId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => markWorkspaceDirty(queue, hostId));
  }

  async markWorkspaceOrderDirty(hostId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => markWorkspaceOrderDirty(queue, hostId));
  }

  async markAgentsDirty(): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => markAgentsDirty(queue));
  }

  async remapPendingManagementHostId(oldId: string, newId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync =>
      remapPendingHostId(queue, oldId, newId));
  }

  async clearPendingHostUpsert(hostId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => clearHostUpsert(queue, hostId));
  }

  async clearPendingHostDelete(hostId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => clearHostDelete(queue, hostId));
  }

  async clearPendingWorkspace(hostId: string): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync =>
      clearWorkspaceMutation(queue, hostId));
  }

  async clearPendingAgents(): Promise<void> {
    await this.updateManagementSync((queue: PendingManagementSync): PendingManagementSync => clearAgentsMutation(queue));
  }

  async loadAccountSettings(account: string): Promise<AccountSettings> {
    const serialized = await this.readAccountString(account, 'account_settings');
    return serialized.length === 0 ? defaultAccountSettings() : deserializeAccountSettings(serialized);
  }

  async saveAccountSettings(account: string, settings: AccountSettings): Promise<void> {
    await this.writeAccountString(account, 'account_settings', serializeAccountSettings(settings));
  }

  async saveSecret(account: string, key: string, value: string): Promise<void> {
    const secretKey = await this.secretPreferenceKey(account, key);
    if (value.length === 0) {
      await this.requirePreferences().delete(secretKey);
      await this.requirePreferences().flush();
      return;
    }
    const envelope = await this.vault.encrypt(account, key, value);
    await this.requirePreferences().put(secretKey, envelope);
    await this.requirePreferences().flush();
  }

  async loadSecret(account: string, key: string): Promise<string | undefined> {
    const encrypted = await this.readGlobalString(await this.secretPreferenceKey(account, key));
    if (encrypted.length === 0) return undefined;
    return this.vault.decrypt(account, key, encrypted);
  }

  async removeSecret(account: string, key: string): Promise<void> {
    await this.requirePreferences().delete(await this.secretPreferenceKey(account, key));
    await this.requirePreferences().flush();
  }

  async remapHostSecrets(oldHostId: string, newHostId: string): Promise<void> {
    const account: string = this.activeAccount;
    const secretSuffixes: string[] = ['password', 'privateKey', 'privateKeyPassphrase'];
    for (const suffix of secretSuffixes) {
      const oldKey: string = `ssh.host.${oldHostId}.${suffix}`;
      const value: string | undefined = await this.loadSecret(account, oldKey);
      if (value === undefined) continue;
      const newKey: string = `ssh.host.${newHostId}.${suffix}`;
      const current: string | undefined = await this.loadSecret(account, newKey);
      if (current === undefined) await this.saveSecret(account, newKey, value);
      await this.removeSecret(account, oldKey);
    }
  }

  async loadTasks(hosts: HostProfile[], agents: AgentPreset[]): Promise<TerminalTask[]> {
    return this.sessionStore.loadTasks(hosts, agents);
  }

  async saveTask(task: TerminalTask): Promise<void> {
    await this.sessionStore.saveTask(task);
  }

  async removeTask(id: string): Promise<void> {
    await this.sessionStore.removeTask(id);
  }

  async remapHostId(oldHostId: string, newHostId: string): Promise<void> {
    await this.sessionStore.remapHostId(oldHostId, newHostId);
  }

  async enqueueSessionMutation(task: TerminalTask, method: SessionMutationMethod, item?: SyncSessionItem): Promise<void> {
    const sessionId = task.id.replace(/-/g, '').toLowerCase();
    const sessionItem: SyncSessionItem | undefined = method === 'PUT' ? (item ?? {
      id: sessionId,
      directory_path: task.directory.path,
      directory_name: task.directory.name,
      agent_name: task.agent.name,
      agent_command: task.agent.command,
      display_name: task.displayName,
      title_source: task.titleSource
    }) : undefined;
    const mutation: PendingSessionMutation = {
      mutationId: util.generateRandomUUID(),
      hostId: task.host.id,
      username: task.host.username,
      sessionId,
      method,
      item: sessionItem,
      createdAt: Date.now()
    };
    await this.sessionStore.enqueueSessionMutation(mutation);
  }

  async loadPendingSessionMutations(hostId: string, username: string): Promise<PendingSessionMutation[]> {
    return this.sessionStore.loadPendingSessionMutations(hostId, username);
  }

  async clearPendingSessionMutations(mutationIds: string[]): Promise<void> {
    await this.sessionStore.clearPendingSessionMutations(mutationIds);
  }

  async saveOperationLog(entry: OperationLogEntry): Promise<void> {
    await this.sessionStore.saveOperationLog(entry);
  }

  async saveOperationLogs(entries: OperationLogEntry[]): Promise<void> {
    await this.sessionStore.saveOperationLogs(entries);
  }

  async mergeOperationLogs(local: OperationLogEntry[], remote: OperationLogEntry[], account: string = this.activeAccount): Promise<OperationLogEntry[]> {
    const merged = mergeOperationLogEntries(local, remote, account);
    await this.sessionStore.saveOperationLogs(merged);
    return merged;
  }

  async loadOperationLogs(account: string = this.activeAccount, limit: number = 200): Promise<OperationLogEntry[]> {
    return this.sessionStore.loadOperationLogs(await this.accountId(account), limit);
  }

  async loadDownloadedFiles(): Promise<DownloadedFileRecord[]> {
    return this.sessionStore.loadDownloadedFiles();
  }

  async saveDownloadedFile(record: DownloadedFileRecord): Promise<void> {
    await this.sessionStore.saveDownloadedFile(record);
  }

  async removeDownloadedFile(id: string): Promise<void> {
    await this.sessionStore.removeDownloadedFile(id);
  }

  async saveWechatMappings(mappings: WechatFriendOpenIdMapping[]): Promise<void> {
    await this.saveSecret(this.activeAccount, 'wechat.friendOpenIdMappings', JSON.stringify(mappings));
  }

  async loadAutoConfirmRecords(): Promise<AutoConfirmRecord[]> {
    const serialized = await this.loadSecret(this.activeAccount, 'autoConfirm.records');
    if (serialized === undefined || serialized.length === 0) return [];
    try {
      const records = JSON.parse(serialized) as AutoConfirmRecord[];
      return Array.isArray(records) ? mergeAutoConfirmRecords([], records) : [];
    } catch (_) {
      return [];
    }
  }

  async saveAutoConfirmRecords(records: AutoConfirmRecord[]): Promise<void> {
    const merged = mergeAutoConfirmRecords([], records);
    await this.saveSecret(this.activeAccount, 'autoConfirm.records', JSON.stringify(merged));
  }

  async loadWechatMappings(): Promise<WechatFriendOpenIdMapping[]> {
    const serialized = await this.loadSecret(this.activeAccount, 'wechat.friendOpenIdMappings');
    if (serialized === undefined || serialized.length === 0) return [];
    try {
      const mappings = JSON.parse(serialized) as WechatFriendOpenIdMapping[];
      if (!Array.isArray(mappings)) return [];
      return mappings.filter((mapping) => mapping.id.length > 0 && mapping.nickname.trim().length > 0 && mapping.openId.trim().length > 0);
    } catch (_) {
      return [];
    }
  }

  async accountStorageId(account: string): Promise<string> {
    return this.accountId(account);
  }

  private async migrateLegacyPreferences(): Promise<void> {
    const preferencesStore = this.requirePreferences();
    const migrationKey = `migration_v2_${await this.accountId(this.activeAccount)}`;
    const migrated = await preferencesStore.get(migrationKey, false);
    if (migrated === true) return;

    const legacyHostsJson = await this.readGlobalString('hosts');
    if (legacyHostsJson.length > 0) {
      const legacyHosts = deserializeHostProfilesForMigration(legacyHostsJson);
      for (const host of legacyHosts) {
        if (host.password !== undefined && host.password.length > 0) {
          await this.saveSecret(this.activeAccount, this.hostPasswordKey(host.id), host.password);
        }
      }
      await this.writeAccountString(this.activeAccount, 'hosts', serializeHostProfiles(legacyHosts));
      await preferencesStore.delete('hosts');
    }

    const legacyAgents = await this.readGlobalString('agents');
    if (legacyAgents.length > 0) {
      await this.writeAccountString(this.activeAccount, 'agents', serializeAgentPresets(deserializeAgentPresets(legacyAgents)));
      await preferencesStore.delete('agents');
    }

    const legacySettings = await this.readGlobalString('account_settings');
    if (legacySettings.length > 0) {
      try {
        const legacySecrets = JSON.parse(legacySettings) as LegacySettingsWithSecrets;
        const syncToken = legacySecrets.sync_token ?? legacySecrets.syncToken;
        const modelKey = legacySecrets.jarvis_model_api_key ?? legacySecrets.jarvisModelApiKey;
        const asrKey = legacySecrets.jarvis_cloud_asr_key ?? legacySecrets.jarvisCloudAsrKey;
        if (syncToken !== undefined && syncToken.length > 0) await this.saveSecret(this.activeAccount, 'sync.token', syncToken);
        if (modelKey !== undefined && modelKey.length > 0) await this.saveSecret(this.activeAccount, 'jarvis.model.apiKey', modelKey);
        if (asrKey !== undefined && asrKey.length > 0) await this.saveSecret(this.activeAccount, 'jarvis.cloudAsr.apiKey', asrKey);
      } catch (_) {
        // Settings are still migrated through the strict, non-secret whitelist below.
      }
      await this.writeAccountString(this.activeAccount, 'account_settings', serializeAccountSettings(deserializeAccountSettings(legacySettings)));
      await preferencesStore.delete('account_settings');
    }

    const legacyToken = await this.readGlobalString('sync_token');
    if (legacyToken.length > 0) {
      await this.saveSecret(this.activeAccount, 'sync.token', legacyToken);
      await preferencesStore.delete('sync_token');
    }
    await preferencesStore.put(migrationKey, true);
    await preferencesStore.flush();
  }

  private async accountId(account: string): Promise<string> {
    const normalized = normalizeAccountName(account);
    const cached = this.accountIdCache.get(normalized);
    if (cached !== undefined) return cached;
    const hex = sha256Hex(normalized);
    this.accountIdCache.set(normalized, hex);
    return hex;
  }

  private async updateManagementSync(
    update: (queue: PendingManagementSync) => PendingManagementSync
  ): Promise<void> {
    const next: PendingManagementSync = update(await this.loadPendingManagementSync());
    await this.writeAccountString(this.activeAccount, 'management_sync_queue', JSON.stringify(next));
  }

  private async readAccountString(account: string, key: string): Promise<string> {
    const value = await this.requirePreferences().get(await this.scopedKey(account, key), '');
    return typeof value === 'string' ? value : '';
  }

  private async writeAccountString(account: string, key: string, value: string): Promise<void> {
    const store = this.requirePreferences();
    await store.put(await this.scopedKey(account, key), value);
    await store.flush();
  }

  private async scopedKey(account: string, key: string): Promise<string> {
    return `account_${await this.accountId(account)}_${key}`;
  }

  private async secretPreferenceKey(account: string, key: string): Promise<string> {
    return `secret_${await this.accountId(account)}_${encodeURIComponent(key)}`;
  }

  private hostPasswordKey(hostId: string): string {
    return `ssh.host.${hostId}.password`;
  }

  private async readGlobalString(key: string): Promise<string> {
    const value = await this.requirePreferences().get(key, '');
    return typeof value === 'string' ? value : '';
  }

  private requirePreferences(): preferences.Preferences {
    if (this.preferencesStore === undefined) throw new Error('LocalStore has not been initialized');
    return this.preferencesStore;
  }
}

export const localStore: LocalStore = new LocalStore();
