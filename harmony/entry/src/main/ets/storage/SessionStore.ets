import common from '@ohos.app.ability.common';
import relationalStore from '@ohos.data.relationalStore';
import {
  AgentPreset,
  DownloadedFileRecord,
  HostProfile,
  OperationLogEntry,
  ProjectDirectory,
  TerminalTask,
  deserializeOperationLogEntry,
  serializeOperationLogEntry
} from '../model/Models';
import { PendingSessionMutation, coalesceSessionMutations } from '../sync/SyncConflict';

export interface SessionReference {
  id: string;
  hostId: string;
  directoryId: string;
  agentId: string;
  displayName: string;
  titleSource: string;
}

interface PendingMutationRemap {
  id: string;
  entityId: string;
  payload: string;
}

interface OperationLogRemap {
  id: string;
  payload: string;
}

/** Encrypted relational persistence for session references and private account history. */
export class SessionStore {
  private store: relationalStore.RdbStore | undefined = undefined;
  private activeAccountId: string = '';
  private operationTail: Promise<void> = Promise.resolve();
  private readonly schemaVersion: number = 3;

  async initialize(context: common.Context): Promise<void> {
    if (this.store !== undefined) return;
    const config: relationalStore.StoreConfig = {
      name: 'remote_dev_terminal_harmony.db',
      securityLevel: relationalStore.SecurityLevel.S1,
      encrypt: true
    };
    const store = await relationalStore.getRdbStore(context, config);
    const previousVersion = store.version;
    if (previousVersion > 0 && previousVersion < this.schemaVersion) {
      // Older rows without a trustworthy account owner must never be shown to a new account.
      await store.executeSql('DROP TABLE IF EXISTS sessions');
      await store.executeSql('DROP TABLE IF EXISTS operation_logs');
      await store.executeSql('DROP TABLE IF EXISTS downloaded_files');
      await store.executeSql('DROP TABLE IF EXISTS pending_mutations');
    }
    await store.executeSql('CREATE TABLE IF NOT EXISTS sessions (' +
      'account_id TEXT NOT NULL, id TEXT NOT NULL, host_id TEXT NOT NULL, directory_id TEXT NOT NULL, ' +
      'agent_id TEXT NOT NULL, display_name TEXT NOT NULL, title_source TEXT NOT NULL DEFAULT \'default\', ' +
      'PRIMARY KEY(account_id, id))');
    await store.executeSql('CREATE TABLE IF NOT EXISTS operation_logs (' +
      'account_id TEXT NOT NULL, id TEXT NOT NULL, created_at INTEGER NOT NULL, payload TEXT NOT NULL, ' +
      'PRIMARY KEY(account_id, id))');
    await store.executeSql('CREATE INDEX IF NOT EXISTS operation_logs_recent ' +
      'ON operation_logs(account_id, created_at DESC)');
    await store.executeSql('CREATE TABLE IF NOT EXISTS downloaded_files (' +
      'account_id TEXT NOT NULL, id TEXT NOT NULL, downloaded_at INTEGER NOT NULL, payload TEXT NOT NULL, ' +
      'PRIMARY KEY(account_id, id))');
    await store.executeSql('CREATE TABLE IF NOT EXISTS pending_mutations (' +
      'account_id TEXT NOT NULL, id TEXT NOT NULL, entity_type TEXT NOT NULL, entity_id TEXT NOT NULL, ' +
      'method TEXT NOT NULL, payload TEXT NOT NULL, created_at INTEGER NOT NULL, ' +
      'PRIMARY KEY(account_id, id))');
    store.version = this.schemaVersion;
    this.store = store;
  }

  switchAccount(accountId: string): void {
    this.activeAccountId = accountId;
  }

  async loadTaskReferences(): Promise<SessionReference[]> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<SessionReference[]> => {
      const store = this.requireStore();
      const result = await store.querySql(
        'SELECT id, host_id, directory_id, agent_id, display_name, title_source ' +
        'FROM sessions WHERE account_id = ? ORDER BY rowid ASC',
        [accountId]
      );
      const rows: SessionReference[] = [];
      try {
        if (result.goToFirstRow()) {
          do {
            rows.push({
              id: result.getString(0),
              hostId: result.getString(1),
              directoryId: result.getString(2),
              agentId: result.getString(3),
              displayName: result.getString(4),
              titleSource: result.getString(5)
            });
          } while (result.goToNextRow());
        }
      } finally {
        result.close();
      }
      return rows;
    });
  }

  async saveTask(task: TerminalTask): Promise<void> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      await this.requireStore().executeSql(
        'INSERT INTO sessions(account_id,id,host_id,directory_id,agent_id,display_name,title_source) ' +
        'VALUES(?,?,?,?,?,?,?) ON CONFLICT(account_id,id) DO UPDATE SET ' +
        'host_id=excluded.host_id,directory_id=excluded.directory_id,agent_id=excluded.agent_id,' +
        'display_name=excluded.display_name,title_source=excluded.title_source',
        [accountId, task.id, task.host.id, task.directory.id, task.agent.id, task.displayName, task.titleSource]
      );
    });
  }

  async removeTask(id: string): Promise<void> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      await this.requireStore().executeSql(
        'DELETE FROM sessions WHERE account_id = ? AND id = ?', [accountId, id]
      );
    });
  }

  async remapHostId(oldHostId: string, newHostId: string): Promise<void> {
    if (oldHostId === newHostId) return;
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      const store = this.requireStore();
      await store.executeSql('UPDATE sessions SET host_id = ? WHERE account_id = ? AND host_id = ?',
        [newHostId, accountId, oldHostId]);

      const pendingRows = await store.querySql(
        'SELECT id, payload FROM pending_mutations WHERE account_id = ? AND entity_type = ?', [accountId, 'session']
      );
      const pendingUpdates: PendingMutationRemap[] = [];
      try {
        if (pendingRows.goToFirstRow()) {
          do {
            const mutationId = pendingRows.getString(0);
            try {
              const mutation = JSON.parse(pendingRows.getString(1)) as PendingSessionMutation;
              if (mutation.hostId === oldHostId) {
                const remapped: PendingSessionMutation = {
                  mutationId: mutation.mutationId,
                  hostId: newHostId,
                  username: mutation.username,
                  sessionId: mutation.sessionId,
                  method: mutation.method,
                  item: mutation.item,
                  createdAt: mutation.createdAt
                };
                const entityId = JSON.stringify([newHostId, mutation.username, mutation.sessionId.replace(/-/g, '').toLowerCase()]);
                pendingUpdates.push({ id: mutationId, entityId, payload: JSON.stringify(remapped) });
              }
            } catch (_) {
              // Leave malformed queued mutations for the normal queue sanitizer to discard.
            }
          } while (pendingRows.goToNextRow());
        }
      } finally {
        pendingRows.close();
      }
      for (const update of pendingUpdates) {
        await store.executeSql('UPDATE pending_mutations SET entity_id = ?, payload = ? WHERE account_id = ? AND id = ?',
          [update.entityId, update.payload, accountId, update.id]);
      }

      const logRows = await store.querySql(
        'SELECT id, created_at, payload FROM operation_logs WHERE account_id = ?', [accountId]
      );
      const logUpdates: OperationLogRemap[] = [];
      try {
        if (logRows.goToFirstRow()) {
          do {
            try {
              const entry = deserializeOperationLogEntry(logRows.getString(2));
              if (entry.hostId === oldHostId) {
                entry.hostId = newHostId;
                logUpdates.push({ id: logRows.getString(0), payload: serializeOperationLogEntry(entry) });
              }
            } catch (_) {
              // Ignore damaged log rows while continuing the remap.
            }
          } while (logRows.goToNextRow());
        }
      } finally {
        logRows.close();
      }
      for (const update of logUpdates) {
        await store.executeSql('UPDATE operation_logs SET payload = ? WHERE account_id = ? AND id = ?',
          [update.payload, accountId, update.id]);
      }
    });
  }

  async enqueueSessionMutation(mutation: PendingSessionMutation): Promise<void> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      const store = this.requireStore();
      const current = await this.loadPendingSessionMutationsInternal(accountId);
      const coalesced = coalesceSessionMutations(current, mutation);
      const retainedIds = new Set<string>(coalesced.map((entry) => entry.mutationId));
      for (const previous of current) {
        if (!retainedIds.has(previous.mutationId)) {
          await store.executeSql('DELETE FROM pending_mutations WHERE account_id = ? AND id = ?',
            [accountId, previous.mutationId]);
        }
      }
      const entityId = JSON.stringify([mutation.hostId, mutation.username, mutation.sessionId.replace(/-/g, '').toLowerCase()]);
      await store.executeSql(
        'INSERT INTO pending_mutations(account_id,id,entity_type,entity_id,method,payload,created_at) ' +
        'VALUES(?,?,?,?,?,?,?) ON CONFLICT(account_id,id) DO UPDATE SET ' +
        'entity_type=excluded.entity_type,entity_id=excluded.entity_id,method=excluded.method,' +
        'payload=excluded.payload,created_at=excluded.created_at',
        [accountId, mutation.mutationId, 'session', entityId, mutation.method, JSON.stringify(mutation), mutation.createdAt]
      );
    });
  }

  async loadPendingSessionMutations(hostId: string, username: string): Promise<PendingSessionMutation[]> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<PendingSessionMutation[]> => {
      const all = await this.loadPendingSessionMutationsInternal(accountId);
      const normalizedHost = hostId;
      return all.filter((mutation) => mutation.hostId === normalizedHost && mutation.username === username);
    });
  }

  async clearPendingSessionMutations(mutationIds: string[]): Promise<void> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      const store = this.requireStore();
      for (const id of mutationIds) {
        await store.executeSql('DELETE FROM pending_mutations WHERE account_id = ? AND id = ? AND entity_type = ?',
          [accountId, id, 'session']);
      }
    });
  }

  async loadTasks(hosts: HostProfile[], agents: AgentPreset[]): Promise<TerminalTask[]> {
    const references = await this.loadTaskReferences();
    const tasks: TerminalTask[] = [];
    references.forEach((reference) => {
      const host = hosts.find((candidate) => candidate.id === reference.hostId);
      if (host === undefined) return;
      const directory: ProjectDirectory | undefined = host.directories.find((candidate) => candidate.id === reference.directoryId);
      const hostAgent: AgentPreset | undefined = host.agents?.find((candidate) => candidate.id === reference.agentId);
      const agent = hostAgent ?? agents.find((candidate) => candidate.id === reference.agentId);
      if (directory === undefined || agent === undefined) return;
      tasks.push({
        id: reference.id,
        host,
        directory,
        agent,
        displayName: reference.displayName,
        titleSource: reference.titleSource
      });
    });
    return tasks;
  }

  async saveOperationLog(entry: OperationLogEntry): Promise<void> {
    return this.saveOperationLogs([entry]);
  }

  async saveOperationLogs(entries: OperationLogEntry[]): Promise<void> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      const store = this.requireStore();
      for (const entry of entries) {
        await store.executeSql(
          'INSERT INTO operation_logs(account_id,id,created_at,payload) VALUES(?,?,?,?) ' +
          'ON CONFLICT(account_id,id) DO UPDATE SET created_at=excluded.created_at,payload=excluded.payload',
          [accountId, entry.id, entry.createdAt, serializeOperationLogEntry(entry)]
        );
      }
    });
  }

  async loadOperationLogs(accountId: string = this.activeAccountId, limit: number = 200): Promise<OperationLogEntry[]> {
    return this.enqueue(async (): Promise<OperationLogEntry[]> => {
      const result = await this.requireStore().querySql(
        'SELECT payload FROM operation_logs WHERE account_id = ? ORDER BY created_at DESC LIMIT ?',
        [accountId, Math.min(500, Math.max(1, Math.floor(limit)))]
      );
      const rows: OperationLogEntry[] = [];
      try {
        if (result.goToFirstRow()) {
          do {
            try {
              rows.push(deserializeOperationLogEntry(result.getString(0)));
            } catch (_) {
              // Ignore malformed historical payloads but continue loading valid rows.
            }
          } while (result.goToNextRow());
        }
      } finally {
        result.close();
      }
      return rows;
    });
  }

  async saveDownloadedFile(record: DownloadedFileRecord): Promise<void> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      await this.requireStore().executeSql(
        'INSERT INTO downloaded_files(account_id,id,downloaded_at,payload) VALUES(?,?,?,?) ' +
        'ON CONFLICT(account_id,id) DO UPDATE SET downloaded_at=excluded.downloaded_at,payload=excluded.payload',
        [accountId, record.id, record.downloadedAt, JSON.stringify(record)]
      );
      await this.requireStore().executeSql(
        'DELETE FROM downloaded_files WHERE account_id = ? AND id NOT IN ' +
        '(SELECT id FROM downloaded_files WHERE account_id = ? ORDER BY downloaded_at DESC LIMIT 100)',
        [accountId, accountId]
      );
    });
  }

  async loadDownloadedFiles(): Promise<DownloadedFileRecord[]> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<DownloadedFileRecord[]> => {
      const result = await this.requireStore().querySql(
        'SELECT payload FROM downloaded_files WHERE account_id = ? ORDER BY downloaded_at DESC LIMIT 100',
        [accountId]
      );
      const rows: DownloadedFileRecord[] = [];
      try {
        if (result.goToFirstRow()) {
          do {
            try {
              rows.push(JSON.parse(result.getString(0)) as DownloadedFileRecord);
            } catch (_) {
              // Ignore malformed historical payloads.
            }
          } while (result.goToNextRow());
        }
      } finally {
        result.close();
      }
      return rows;
    });
  }

  async removeDownloadedFile(id: string): Promise<void> {
    const accountId = this.activeAccountId;
    return this.enqueue(async (): Promise<void> => {
      await this.requireStore().executeSql(
        'DELETE FROM downloaded_files WHERE account_id = ? AND id = ?', [accountId, id]
      );
    });
  }

  private requireStore(): relationalStore.RdbStore {
    if (this.store === undefined) throw new Error('SessionStore has not been initialized');
    return this.store;
  }

  private async loadPendingSessionMutationsInternal(accountId: string): Promise<PendingSessionMutation[]> {
    const result = await this.requireStore().querySql(
      'SELECT payload FROM pending_mutations WHERE account_id = ? AND entity_type = ? ORDER BY created_at ASC, rowid ASC',
      [accountId, 'session']
    );
    const rows: PendingSessionMutation[] = [];
    try {
      if (result.goToFirstRow()) {
        do {
          try {
            const mutation = JSON.parse(result.getString(0)) as PendingSessionMutation;
            if (mutation.mutationId.length > 0 && mutation.hostId.length > 0 && mutation.sessionId.length > 0) {
              rows.push(mutation);
            }
          } catch (_) {
            // Ignore malformed queued rows so one old payload cannot block other pending changes.
          }
        } while (result.goToNextRow());
      }
    } finally {
      result.close();
    }
    return rows;
  }

  private enqueue<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.operationTail.then(operation);
    this.operationTail = result.then((): void => {}, (): void => {});
    return result;
  }
}
