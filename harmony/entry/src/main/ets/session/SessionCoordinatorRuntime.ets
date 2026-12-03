import {
  AgentPreset,
  HostProfile,
  OperationLogEntry,
  ProjectDirectory,
  TerminalTask
} from '../model/Models';
import { HostKeyApproval, HostKeyChallenge, SshConnectOptions, SshNative } from '../ssh/SshNative';
import { HostSshCredentials, loadHostSshCredentials } from '../ssh/HostCredentials';
import { LocalStore, localStore } from '../storage/LocalStore';
import { SessionMutationMethod, SyncSessionItem } from '../sync/SyncConflict';
import { syncCoordinator } from '../sync/SyncCoordinator';
import {
  SessionConnectOptions,
  SessionCoordinator,
  SessionExecResult,
  SessionHostKeyApproval,
  SessionHostKeyChallenge,
  SessionPersistence,
  SessionHostCredentials,
  SessionTransport
} from './SessionCoordinator';

class LocalStoreSessionPersistence implements SessionPersistence {
  private readonly store: LocalStore;

  constructor(store: LocalStore) {
    this.store = store;
  }

  loadHosts(): Promise<HostProfile[]> { return this.store.loadHosts(); }
  loadAgents(): Promise<AgentPreset[]> { return this.store.loadAgents(); }
  loadTasks(hosts: HostProfile[], agents: AgentPreset[]): Promise<TerminalTask[]> {
    return this.store.loadTasks(hosts, agents);
  }
  async loadHostCredentials(host: HostProfile): Promise<SessionHostCredentials> {
    const credentials: HostSshCredentials = await loadHostSshCredentials(this.store, host);
    return credentials;
  }
  activeAccountName(): string { return this.store.activeAccountName(); }
  saveOperationLog(entry: OperationLogEntry): Promise<void> { return this.store.saveOperationLog(entry); }
  saveTask(task: TerminalTask): Promise<void> { return this.store.saveTask(task); }
  removeTask(id: string): Promise<void> { return this.store.removeTask(id); }
  enqueueSessionMutation(task: TerminalTask, method: SessionMutationMethod, item?: SyncSessionItem): Promise<void> {
    return this.store.enqueueSessionMutation(task, method, item);
  }
}

class SshNativeSessionTransport implements SessionTransport {
  private readonly native: SshNative;

  constructor(native: SshNative) {
    this.native = native;
  }

  connect(options: SessionConnectOptions, onHostKey: SessionHostKeyApproval): Promise<number> {
    const nativeOptions: SshConnectOptions = {
      address: options.address,
      port: options.port,
      username: options.username,
      password: options.password,
      publicKey: options.publicKey,
      privateKey: options.privateKey,
      privateKeyPassphrase: options.privateKeyPassphrase,
      timeoutMs: options.timeoutMs
    };
    const nativeApproval: HostKeyApproval = (challenge: HostKeyChallenge): Promise<boolean> => {
      const adapted: SessionHostKeyChallenge = {
        address: challenge.address,
        port: challenge.port,
        fingerprint: challenge.fingerprint
      };
      return onHostKey(adapted);
    };
    return this.native.connect(nativeOptions, nativeApproval);
  }

  openPty(connectionId: number, columns: number, rows: number, command?: string): Promise<void> {
    return this.native.openPty(connectionId, columns, rows, command);
  }
  read(connectionId: number, maximumBytes?: number, timeoutMs?: number): Promise<Uint8Array> {
    return this.native.read(connectionId, maximumBytes, timeoutMs);
  }
  write(connectionId: number, data: string): Promise<void> { return this.native.write(connectionId, data); }
  resize(connectionId: number, columns: number, rows: number): Promise<void> {
    return this.native.resize(connectionId, columns, rows);
  }
  exec(connectionId: number, command: string, cwd?: string, timeoutMs?: number): Promise<SessionExecResult> {
    return this.native.exec(connectionId, command, cwd, timeoutMs);
  }
  close(connectionId: number): Promise<void> { return this.native.close(connectionId); }
}

export const sessionCoordinator: SessionCoordinator = new SessionCoordinator(
  new LocalStoreSessionPersistence(localStore),
  new SshNativeSessionTransport(new SshNative(localStore))
);

syncCoordinator.setSnapshotListener((snapshot): void => {
  void sessionCoordinator.restoreSharedSessions(snapshot);
});
