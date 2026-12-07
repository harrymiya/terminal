import {
  AccountSettings,
  AgentPreset,
  HostProfile,
  OperationLogEntry,
  ProjectDirectory,
  defaultAccountSettings,
  normalizeAccountName
} from '../model/Models';
import { localStore } from '../storage/LocalStore';
import { SyncClient, HostState } from './SyncClient';
import { PendingSessionMutation, SyncSessionItem, SyncConflictError } from './SyncConflict';

export type SyncStatus = 'idle' | 'syncing' | 'synced' | 'offline' | 'error';

export interface SyncState {
  status: SyncStatus;
  account: string;
  lastSyncAt: number;
  errorMessage: string;
  failedSessionMutations: number;
  conflictRevision?: number;
  conflictResponseBody?: string;
}

export interface HostSessionSnapshot {
  hostId: string;
  username: string;
  items: SyncSessionItem[];
}

export interface SyncSnapshot {
  account: string;
  hosts: HostProfile[];
  agents: AgentPreset[];
  hostStates: Map<string, HostState>;
  sessions: HostSessionSnapshot[];
  operationLogs: OperationLogEntry[];
}

interface HostSaveResponse {
  host?: HostSaveCanonical;
  id?: string;
}

interface HostSaveCanonical {
  id?: string;
}

interface HostReconciliation {
  hosts: HostProfile[];
  idRemaps: Map<string, string>;
}

function copyState(state: SyncState): SyncState {
  return {
    status: state.status,
    account: state.account,
    lastSyncAt: state.lastSyncAt,
    errorMessage: state.errorMessage,
    failedSessionMutations: state.failedSessionMutations,
    conflictRevision: state.conflictRevision,
    conflictResponseBody: state.conflictResponseBody
  };
}

function copySettings(settings: AccountSettings, offlineMode?: boolean): AccountSettings {
  return {
    syncUrl: settings.syncUrl,
    autoSyncEnabled: settings.autoSyncEnabled,
    offlineMode: offlineMode ?? settings.offlineMode,
    syncIntervalSeconds: settings.syncIntervalSeconds,
    autoEnterEnabled: settings.autoEnterEnabled,
    autoEnterDelaySeconds: settings.autoEnterDelaySeconds,
    quotaIntervalSeconds: settings.quotaIntervalSeconds,
    deviceLayoutMode: settings.deviceLayoutMode,
    tiledMode: settings.tiledMode,
    jarvisEnabled: settings.jarvisEnabled,
    jarvisWakeWord: settings.jarvisWakeWord,
    jarvisAutoConfirm: settings.jarvisAutoConfirm,
    jarvisNotifyFinished: settings.jarvisNotifyFinished,
    jarvisScoEnabled: settings.jarvisScoEnabled,
    jarvisAsrMode: settings.jarvisAsrMode,
    jarvisTargetHostId: settings.jarvisTargetHostId,
    jarvisTargetAgentCommand: settings.jarvisTargetAgentCommand,
    jarvisModel: settings.jarvisModel,
    jarvisEffort: settings.jarvisEffort,
    jarvisModelApiEnabled: settings.jarvisModelApiEnabled,
    jarvisModelApiUrl: settings.jarvisModelApiUrl,
    jarvisModelApiName: settings.jarvisModelApiName,
    jarvisCloudAsrEnabled: settings.jarvisCloudAsrEnabled,
    jarvisCloudAsrUrl: settings.jarvisCloudAsrUrl,
    jarvisCloudAsrModel: settings.jarvisCloudAsrModel,
    jarvisWatchSpeakEnabled: settings.jarvisWatchSpeakEnabled,
    jarvisStallRingtoneUri: settings.jarvisStallRingtoneUri,
    terminalFontSize: settings.terminalFontSize,
    imeEnterSends: settings.imeEnterSends,
    monitorAlertsEnabled: settings.monitorAlertsEnabled,
    meetingContinueInBackground: settings.meetingContinueInBackground,
    updateManifestUrl: settings.updateManifestUrl,
    appGalleryUrl: settings.appGalleryUrl
  };
}

export function clampSyncInterval(seconds: number): number {
  if (!Number.isFinite(seconds)) return 5;
  return Math.min(300, Math.max(5, Math.round(seconds)));
}

/** Account-aware sync lifecycle. Polling is active while the app is foregrounded. */
export class SyncCoordinator {
  private readonly client: SyncClient = new SyncClient();
  private settings: AccountSettings = defaultAccountSettings();
  private account: string = 'local';
  private token: string = '';
  private timerId: number | undefined = undefined;
  private generation: number = 0;
  private initialized: boolean = false;
  private activeRun: Promise<SyncSnapshot | undefined> | undefined = undefined;
  private syncRequestedAfterActiveRun: boolean = false;
  private state: SyncState = {
    status: 'idle', account: 'local', lastSyncAt: 0, errorMessage: '', failedSessionMutations: 0
  };
  private stateListener: ((state: SyncState) => void) | undefined = undefined;
  private snapshotListener: ((snapshot: SyncSnapshot) => void) | undefined = undefined;

  setStateListener(listener: ((state: SyncState) => void) | undefined): void {
    this.stateListener = listener;
    if (listener !== undefined) listener(copyState(this.state));
  }

  setSnapshotListener(listener: ((snapshot: SyncSnapshot) => void) | undefined): void {
    this.snapshotListener = listener;
  }

  currentState(): SyncState {
    return copyState(this.state);
  }

  async initialize(): Promise<void> {
    if (this.initialized) {
      this.resume();
      return;
    }
    await this.reloadAccountConfiguration();
    this.initialized = true;
    this.startPolling();
    this.syncOnResume();
  }

  resume(): void {
    if (!this.initialized) return;
    this.startPolling();
    this.syncOnResume();
  }

  async authenticate(action: string, username: string, password: string): Promise<string> {
    const currentSettings = await localStore.loadAccountSettings(localStore.activeAccountName());
    const result = await SyncClient.authenticate(currentSettings.syncUrl, action, username, password);
    await this.switchAccount(result.username);
    await localStore.saveSecret(result.username, 'sync.token', result.accessToken);
    this.token = result.accessToken;
    this.configureClient();
    this.startPolling();
    return result.username;
  }

  async switchAccount(account: string): Promise<void> {
    this.stopPolling();
    this.generation++;
    this.activeRun = undefined;
    this.syncRequestedAfterActiveRun = false;
    this.client.clearCredentials();
    await localStore.switchAccount(account);
    await this.reloadAccountConfiguration();
    this.startPolling();
  }

  async updateSettings(settings: AccountSettings): Promise<void> {
    const normalized: AccountSettings = copySettings(settings);
    normalized.syncIntervalSeconds = clampSyncInterval(settings.syncIntervalSeconds);
    await localStore.saveAccountSettings(this.account, normalized);
    this.settings = normalized;
    this.configureClient();
    this.startPolling();
  }

  async setOfflineMode(offline: boolean): Promise<void> {
    await this.updateSettings(copySettings(this.settings, offline));
    this.publishState({
      status: offline ? 'offline' : 'idle', account: this.state.account,
      lastSyncAt: this.state.lastSyncAt, errorMessage: '', failedSessionMutations: this.state.failedSessionMutations
    });
  }

  async markHostDirty(hostId: string): Promise<void> {
    await localStore.markHostDirty(hostId);
  }

  async markHostDeleted(hostId: string): Promise<void> {
    await localStore.markHostDeleted(hostId);
  }

  async markWorkspaceDirty(hostId: string): Promise<void> {
    await localStore.markWorkspaceDirty(hostId);
  }

  async markWorkspaceOrderDirty(hostId: string): Promise<void> {
    await localStore.markWorkspaceOrderDirty(hostId);
  }

  async markAgentsDirty(): Promise<void> {
    await localStore.markAgentsDirty();
  }

  async syncNow(): Promise<SyncSnapshot | undefined> {
    if (this.activeRun !== undefined) {
      this.syncRequestedAfterActiveRun = true;
      return this.activeRun;
    }
    if (this.settings.offlineMode) {
      this.publishState({ status: 'offline', account: this.account, lastSyncAt: this.state.lastSyncAt,
        errorMessage: '', failedSessionMutations: this.state.failedSessionMutations });
      return undefined;
    }
    if (this.token.length === 0) {
      const error = '当前账号没有同步凭据，请先登录同步服务';
      this.publishState({ status: 'error', account: this.account, lastSyncAt: this.state.lastSyncAt,
        errorMessage: error, failedSessionMutations: this.state.failedSessionMutations });
      throw new Error(error);
    }
    const runGeneration = this.generation;
    const runAccount = this.account;
    this.publishState({ status: 'syncing', account: this.account, lastSyncAt: this.state.lastSyncAt,
      errorMessage: '', failedSessionMutations: 0 });
    const run = this.performSync(runGeneration, runAccount);
    this.activeRun = run;
    try {
      return await run;
    } catch (error) {
      if (runGeneration === this.generation && runAccount === this.account) {
        const failedState: SyncState = {
          status: 'error', account: this.account, lastSyncAt: this.state.lastSyncAt,
          errorMessage: this.errorText(error), failedSessionMutations: this.state.failedSessionMutations
        };
        if (error instanceof SyncConflictError) {
          failedState.conflictRevision = error.revision;
          failedState.conflictResponseBody = error.responseBody;
        }
        this.publishState(failedState);
      }
      throw new Error(this.errorText(error));
    } finally {
      if (this.activeRun === run) this.activeRun = undefined;
      if (this.syncRequestedAfterActiveRun) {
        this.syncRequestedAfterActiveRun = false;
        this.syncNow().catch((error: Error) => {
          console.warn(`Queued sync failed: ${error.message}`);
        });
      }
    }
  }

  stop(): void {
    this.stopPolling();
  }

  private async reloadAccountConfiguration(): Promise<void> {
    this.account = normalizeAccountName(localStore.activeAccountName());
    this.settings = await localStore.loadAccountSettings(this.account);
    this.settings.syncIntervalSeconds = clampSyncInterval(this.settings.syncIntervalSeconds);
    this.token = await localStore.loadSecret(this.account, 'sync.token') ?? '';
    this.configureClient();
    this.publishState({
      status: this.settings.offlineMode ? 'offline' : 'idle',
      account: this.account,
      lastSyncAt: this.state.lastSyncAt,
      errorMessage: '',
      failedSessionMutations: 0
    });
  }

  private configureClient(): void {
    if (this.settings.syncUrl.trim().length > 0 && this.token.length > 0) {
      this.client.configure(this.settings.syncUrl, this.token, this.account);
    } else {
      this.client.clearCredentials();
    }
  }

  private startPolling(): void {
    this.stopPolling();
    if (!this.settings.autoSyncEnabled || this.settings.offlineMode || this.token.length === 0) return;
    const intervalMs = clampSyncInterval(this.settings.syncIntervalSeconds) * 1000;
    this.timerId = setInterval(() => {
      this.syncNow().catch((error: Error) => {
        console.warn(`Automatic sync failed: ${error.message}`);
      });
    }, intervalMs);
  }

  private stopPolling(): void {
    if (this.timerId !== undefined) {
      clearInterval(this.timerId);
      this.timerId = undefined;
    }
  }

  private syncOnResume(): void {
    if (!this.settings.autoSyncEnabled || this.settings.offlineMode || this.token.length === 0) return;
    this.syncNow().catch((error: Error) => {
      console.warn(`Automatic sync failed: ${error.message}`);
    });
  }

  private async performSync(runGeneration: number, runAccount: string): Promise<SyncSnapshot> {
    let localHosts = await localStore.loadHosts();
    const localAgents = await localStore.loadAgents();
    this.ensureCurrent(runGeneration, runAccount);

    let remoteHosts = await this.client.listHosts();
    this.ensureCurrent(runGeneration, runAccount);

    let managementQueue = await localStore.loadPendingManagementSync();
    for (const hostId of managementQueue.hostDeletes) {
      this.ensureCurrent(runGeneration, runAccount);
      await this.client.deleteHost(hostId);
      await localStore.clearPendingHostDelete(hostId);
    }
    for (const hostId of managementQueue.hostUpserts) {
      this.ensureCurrent(runGeneration, runAccount);
      const local: HostProfile | undefined = localHosts.find((candidate: HostProfile): boolean => candidate.id === hostId);
      if (local === undefined) {
        await localStore.clearPendingHostUpsert(hostId);
        continue;
      }
      const saved = await this.client.saveHost(local, local.selectedAgentCommand ?? localAgents[0]?.command ?? '');
      this.ensureCurrent(runGeneration, runAccount);
      const canonicalId: string = this.idFromResponse(saved.responseBody, local.id);
      if (canonicalId !== local.id) {
        const oldId: string = local.id;
        await localStore.remapHostSecrets(oldId, canonicalId);
        local.id = canonicalId;
        await localStore.remapHostId(oldId, canonicalId);
        await localStore.remapPendingManagementHostId(oldId, canonicalId);
        localHosts = localHosts.map((candidate: HostProfile): HostProfile =>
          candidate.id === oldId ? local : candidate);
        await localStore.saveHosts(localHosts);
        managementQueue = await localStore.loadPendingManagementSync();
      }
      await localStore.clearPendingHostUpsert(canonicalId);
    }
    if (managementQueue.hostDeletes.length > 0 || managementQueue.hostUpserts.length > 0) {
      remoteHosts = await this.client.listHosts();
      this.ensureCurrent(runGeneration, runAccount);
    }

    const reconciliation = await this.reconcileHosts(localHosts, remoteHosts, localAgents, runGeneration, runAccount);
    const hosts = reconciliation.hosts;
    this.ensureCurrent(runGeneration, runAccount);
    for (const oldId of reconciliation.idRemaps.keys()) {
      this.ensureCurrent(runGeneration, runAccount);
      const newId = reconciliation.idRemaps.get(oldId);
      if (newId !== undefined) await localStore.remapHostSecrets(oldId, newId);
    }
    await localStore.saveHosts(hosts);
    for (const oldId of reconciliation.idRemaps.keys()) {
      this.ensureCurrent(runGeneration, runAccount);
      const newId = reconciliation.idRemaps.get(oldId);
      if (newId !== undefined) await localStore.remapHostId(oldId, newId);
    }

    const remoteAgents = await this.client.getAgents();
    this.ensureCurrent(runGeneration, runAccount);
    let agents = localAgents;
    managementQueue = await localStore.loadPendingManagementSync();
    if (managementQueue.agentsDirty) {
      try {
        await this.client.saveAgents(localAgents, remoteAgents.revision);
      } catch (error) {
        if (!(error instanceof SyncConflictError)) throw new Error(this.errorText(error));
        const latest = await this.client.getAgents();
        this.ensureCurrent(runGeneration, runAccount);
        await this.client.saveAgents(localAgents, latest.revision);
      }
      await localStore.clearPendingAgents();
      agents = localAgents;
    } else if (remoteAgents.configured) {
      agents = remoteAgents.items;
    } else if (localAgents.length > 0) {
      try {
        await this.client.saveAgents(localAgents, remoteAgents.revision);
      } catch (error) {
        if (!(error instanceof SyncConflictError)) throw new Error(this.errorText(error));
        const latest = await this.client.getAgents();
        this.ensureCurrent(runGeneration, runAccount);
        if (latest.configured) agents = latest.items;
        else throw error;
      }
    }
    if (JSON.stringify(agents) !== JSON.stringify(localAgents)) await localStore.saveAgents(agents);

    const hostStates: Map<string, HostState> = new Map<string, HostState>();
    const sessions: HostSessionSnapshot[] = [];
    let failedSessionMutations = 0;
    for (const host of hosts) {
      this.ensureCurrent(runGeneration, runAccount);
      const workspaceSnapshot = await this.client.getWorkspaces(host.id);
      this.ensureCurrent(runGeneration, runAccount);
      let directories: ProjectDirectory[] = host.directories;
      managementQueue = await localStore.loadPendingManagementSync();
      if (managementQueue.workspaceHostIds.includes(host.id)) {
        const orderChanged: boolean = managementQueue.workspaceOrderHostIds.includes(host.id);
        try {
          const saved = await this.client.saveWorkspaces(host.id, host.directories, workspaceSnapshot.revision, orderChanged);
          this.ensureCurrent(runGeneration, runAccount);
          directories = saved.items;
        } catch (error) {
          if (!(error instanceof SyncConflictError)) throw new Error(this.errorText(error));
          const latest = await this.client.getWorkspaces(host.id);
          this.ensureCurrent(runGeneration, runAccount);
          const saved = await this.client.saveWorkspaces(host.id, host.directories, latest.revision, orderChanged);
          this.ensureCurrent(runGeneration, runAccount);
          directories = saved.items;
        }
        await localStore.clearPendingWorkspace(host.id);
      } else if (workspaceSnapshot.configured) {
        directories = workspaceSnapshot.items;
      } else if (host.directories.length > 0) {
        try {
          await this.client.saveWorkspaces(host.id, host.directories, workspaceSnapshot.revision, false);
        } catch (error) {
          if (!(error instanceof SyncConflictError)) throw new Error(this.errorText(error));
          const latest = await this.client.getWorkspaces(host.id);
          this.ensureCurrent(runGeneration, runAccount);
          if (latest.configured) directories = latest.items;
          else throw error;
        }
      }
      if (JSON.stringify(directories) !== JSON.stringify(host.directories)) {
        host.directories = directories;
      }
      const state = await this.client.getHostState(host.id);
      hostStates.set(host.id, state);
      const pending = await localStore.loadPendingSessionMutations(host.id, host.username);
      const batch = await this.client.syncSessions(host.id, host.username, pending);
      this.ensureCurrent(runGeneration, runAccount);
      if (batch.completedMutationIds.length > 0) await localStore.clearPendingSessionMutations(batch.completedMutationIds);
      failedSessionMutations += batch.failedMutations;
      sessions.push({
        hostId: host.id,
        username: host.username,
        items: SyncClient.mergeSessionItems(batch.remoteItems, pending)
      });
    }
    this.ensureCurrent(runGeneration, runAccount);
    await localStore.saveHosts(hosts);

    const localLogs = await localStore.loadOperationLogs(runAccount, 200);
    let remoteLogs: OperationLogEntry[];
    if (localLogs.length > 0) {
      remoteLogs = await this.client.pushOperationLogs(localLogs.slice(0, 50));
    } else {
      remoteLogs = await this.client.fetchOperationLogs(200);
    }
    this.ensureCurrent(runGeneration, runAccount);
    const operationLogs = await localStore.mergeOperationLogs(localLogs, remoteLogs, runAccount);

    const snapshot: SyncSnapshot = { account: runAccount, hosts, agents, hostStates, sessions, operationLogs };
    this.publishState({
      status: failedSessionMutations > 0 ? 'error' : 'synced',
      account: runAccount,
      lastSyncAt: Date.now(),
      errorMessage: failedSessionMutations > 0 ? `${failedSessionMutations} 个会话变更仍待重试` : '',
      failedSessionMutations
    });
    if (this.snapshotListener !== undefined) this.snapshotListener(snapshot);
    return snapshot;
  }

  private async reconcileHosts(localHosts: HostProfile[], remoteHosts: HostProfile[], agents: AgentPreset[],
    runGeneration: number, runAccount: string): Promise<HostReconciliation> {
    const result: HostProfile[] = [];
    const idRemaps: Map<string, string> = new Map<string, string>();
    const matchedRemoteIds: Set<string> = new Set<string>();
    const activeRemoteHosts = remoteHosts.filter((candidate) => candidate.syncDeleted !== true);
    for (const local of localHosts) {
      this.ensureCurrent(runGeneration, runAccount);
      const tombstone = remoteHosts.find((candidate) => candidate.id === local.id && candidate.syncDeleted === true);
      if (tombstone !== undefined) {
        const canonicalId = tombstone.syncCanonicalId ?? '';
        const canonical = activeRemoteHosts.find((candidate) => candidate.id === canonicalId);
        if (canonical === undefined) continue;
        matchedRemoteIds.add(canonical.id);
        if (canonical.id !== local.id) idRemaps.set(local.id, canonical.id);
        result.push(this.mergeHostProfile(local, canonical));
        continue;
      }
      let remote = activeRemoteHosts.find((candidate) => candidate.id === local.id);
      if (remote === undefined) {
        const aliases = remoteHosts.filter((candidate) => candidate.legacyKeys !== undefined &&
          SyncClient.matchesLegacyHost(local, candidate.legacyKeys));
        if (aliases.length === 1 && aliases[0].syncDeleted === true) continue;
        if (aliases.length === 1) remote = aliases[0];
      }
      if (remote === undefined) {
        if (local.username.trim().length > 0 && local.port >= 1 && local.port <= 65535) {
          const selectedCommand = local.selectedAgentCommand ?? agents[0]?.command ?? '';
          try {
            const saved = await this.client.saveHost(local, selectedCommand);
            const canonical = this.idFromResponse(saved.responseBody, local.id);
            if (canonical !== local.id) idRemaps.set(local.id, canonical);
            result.push(canonical === local.id ? local : this.hostWithCanonicalId(local, canonical));
          } catch (error) {
            if (error instanceof Error) throw error;
            throw new Error(this.errorText(error));
          }
        } else {
          result.push(local);
        }
        continue;
      }
      matchedRemoteIds.add(remote.id);
      if (remote.id !== local.id) idRemaps.set(local.id, remote.id);
      result.push(this.mergeHostProfile(local, remote));
    }
    for (const remote of activeRemoteHosts) {
      if (matchedRemoteIds.has(remote.id)) continue;
      result.push(this.localHostFromRemote(remote));
    }
    const uniqueHosts: HostProfile[] = [];
    result.forEach((host: HostProfile): void => {
      const existing: HostProfile | undefined = uniqueHosts.find((candidate: HostProfile): boolean => candidate.id === host.id);
      if (existing === undefined) {
        uniqueHosts.push(host);
        return;
      }
      // Prefer a locally saved canonical credential, then retain a usable alias password.
      const canonicalLocal: HostProfile | undefined = localHosts.find((candidate: HostProfile): boolean =>
        candidate.id === host.id);
      const preferredPassword: string | undefined = canonicalLocal?.password ?? existing.password ?? host.password;
      if (preferredPassword !== undefined) existing.password = preferredPassword;
    });
    return { hosts: uniqueHosts, idRemaps };
  }

  private idFromResponse(body: string, fallback: string): string {
    try {
      const response = JSON.parse(body) as HostSaveResponse;
      return response.host?.id ?? response.id ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  private hostWithCanonicalId(host: HostProfile, id: string): HostProfile {
    return {
      id,
      name: host.name,
      address: host.address,
      port: host.port,
      username: host.username,
      password: host.password,
      icon: host.icon,
      directories: host.directories,
      syncFingerprint: host.syncFingerprint,
      syncId: host.syncId,
      lanAddress: host.lanAddress,
      externalAddress: host.externalAddress,
      legacyAddress: host.legacyAddress,
      lanPort: host.lanPort,
      externalPort: host.externalPort,
      agents: host.agents,
      selectedAgent: host.selectedAgent,
      selectedAgentCommand: host.selectedAgentCommand
    };
  }

  private mergeHostProfile(local: HostProfile, remote: HostProfile): HostProfile {
    return {
      id: remote.id,
      name: remote.name || local.name,
      address: remote.externalAddress || remote.lanAddress || remote.address || local.address,
      port: remote.port || local.port,
      username: remote.username || local.username,
      password: local.password,
      icon: remote.icon || local.icon,
      directories: local.directories,
      syncFingerprint: remote.syncFingerprint || local.syncFingerprint,
      syncId: remote.syncId || local.syncId,
      lanAddress: remote.lanAddress || local.lanAddress,
      externalAddress: remote.externalAddress || local.externalAddress,
      legacyAddress: remote.legacyAddress || local.legacyAddress,
      lanPort: remote.lanPort || local.lanPort,
      externalPort: remote.externalPort || local.externalPort,
      agents: local.agents,
      selectedAgent: local.selectedAgent,
      selectedAgentCommand: remote.selectedAgentCommand || local.selectedAgentCommand
    };
  }

  private localHostFromRemote(remote: HostProfile): HostProfile {
    return {
      id: remote.id,
      name: remote.name,
      address: remote.address,
      port: remote.port,
      username: remote.username,
      icon: remote.icon,
      directories: [],
      syncFingerprint: remote.syncFingerprint,
      syncId: remote.syncId,
      lanAddress: remote.lanAddress,
      externalAddress: remote.externalAddress,
      legacyAddress: remote.legacyAddress,
      lanPort: remote.lanPort,
      externalPort: remote.externalPort,
      selectedAgentCommand: remote.selectedAgentCommand
    };
  }

  private ensureCurrent(runGeneration: number, runAccount: string): void {
    if (runGeneration !== this.generation || runAccount !== this.account ||
      runAccount !== normalizeAccountName(localStore.activeAccountName())) {
      throw new Error('Sync cancelled because the active account changed');
    }
  }

  private errorText(error: Object): string {
    if (error instanceof Error) return error.message;
    return String(error);
  }

  private publishState(state: SyncState): void {
    this.state = copyState(state);
    if (this.stateListener !== undefined) this.stateListener(copyState(this.state));
  }
}

export const syncCoordinator: SyncCoordinator = new SyncCoordinator();
