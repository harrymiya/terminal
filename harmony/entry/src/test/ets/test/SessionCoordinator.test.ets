import { describe, expect, it } from '@ohos/hypium';
import { AgentPreset, HostProfile, OperationLogEntry, ProjectDirectory, TerminalTask } from '../../../main/ets/model/Models';
import { HostRouteResolver } from '../../../main/ets/ssh/HostRouteResolver';
import {
  SessionConnectOptions,
  SessionCoordinator,
  SessionExecResult,
  SessionHostKeyApproval,
  SessionPersistence,
  SessionTransport,
  SessionHostCredentials
} from '../../../main/ets/session/SessionCoordinator';
import { SessionMutationMethod, SyncSessionItem } from '../../../main/ets/sync/SyncConflict';

const testHost: HostProfile = {
  id: 'session-host', name: 'Session Host', address: 'dev.example.test', port: 22, username: 'dev',
  password: 'local-only', icon: 'H',
  directories: [], syncFingerprint: '', syncId: '', lanAddress: '192.168.1.5',
  externalAddress: 'dev.example.test', legacyAddress: '', lanPort: 2222, externalPort: 22
};
const testDirectory: ProjectDirectory = { id: 'work', name: 'Work', path: '/srv/work', icon: 'W' };
const testAgent: AgentPreset = { id: 'codex', name: 'Codex', command: 'codex', icon: 'C' };

class FakeSessionCredentials implements SessionHostCredentials {
  password?: string;
  privateKey?: string;
  privateKeyPassphrase?: string;

  constructor(password?: string) {
    this.password = password;
  }
}

class FakeSessionPersistence implements SessionPersistence {
  tasks: TerminalTask[] = [];
  saved: TerminalTask[] = [];
  removed: string[] = [];
  mutations: SessionMutationMethod[] = [];
  operationLogs: OperationLogEntry[] = [];
  activeAccountName(): string { return 'alice'; }
  saveOperationLog(entry: OperationLogEntry): Promise<void> { this.operationLogs.push(entry); return Promise.resolve(); }

  loadHosts(): Promise<HostProfile[]> { return Promise.resolve([testHost]); }
  loadAgents(): Promise<AgentPreset[]> { return Promise.resolve([testAgent]); }
  loadTasks(_hosts: HostProfile[], _agents: AgentPreset[]): Promise<TerminalTask[]> { return Promise.resolve(this.tasks); }
  loadHostCredentials(host: HostProfile): Promise<SessionHostCredentials> {
    return Promise.resolve(new FakeSessionCredentials(host.password));
  }
  saveTask(task: TerminalTask): Promise<void> { this.saved.push(task); return Promise.resolve(); }
  removeTask(id: string): Promise<void> { this.removed.push(id); return Promise.resolve(); }
  enqueueSessionMutation(_task: TerminalTask, method: SessionMutationMethod, _item?: SyncSessionItem): Promise<void> {
    this.mutations.push(method);
    return Promise.resolve();
  }
}

class FakeSessionTransport implements SessionTransport {
  nextConnectionId: number = 40;
  connectCount: number = 0;
  commands: string[] = [];
  closeIds: number[] = [];
  execCommands: string[] = [];
  lastOptions: SessionConnectOptions | undefined = undefined;

  connect(options: SessionConnectOptions, _onHostKey: SessionHostKeyApproval): Promise<number> {
    this.connectCount++;
    this.lastOptions = options;
    this.nextConnectionId++;
    return Promise.resolve(this.nextConnectionId);
  }
  openPty(_connectionId: number, _columns: number, _rows: number, command?: string): Promise<void> {
    this.commands.push(command ?? '');
    return Promise.resolve();
  }
  read(_connectionId: number, _maximumBytes?: number, _timeoutMs?: number): Promise<Uint8Array> {
    return Promise.reject(new Error('mock connection ended'));
  }
  write(_connectionId: number, _data: string): Promise<void> { return Promise.resolve(); }
  resize(_connectionId: number, _columns: number, _rows: number): Promise<void> { return Promise.resolve(); }
  exec(_connectionId: number, command: string, _cwd?: string, _timeoutMs?: number): Promise<SessionExecResult> {
    this.execCommands.push(command);
    const result: SessionExecResult = { exitCode: 0, stdout: '', stderr: '', timedOut: false };
    return Promise.resolve(result);
  }
  close(connectionId: number): Promise<void> { this.closeIds.push(connectionId); return Promise.resolve(); }
}

function createCoordinator(storage: FakeSessionPersistence, ssh: FakeSessionTransport): SessionCoordinator {
  return new SessionCoordinator(storage, ssh, new HostRouteResolver(async (): Promise<boolean> => true));
}

export default function sessionCoordinatorTest(): void {
  describe('Session coordinator lifecycle', () => {
    it('persists a task and opens its new tmux session independently from a view', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const state = await coordinator.openTask(testHost, testDirectory, testAgent);
      expect(coordinator.sessions.length).assertEqual(1);
      expect(storage.saved.length).assertEqual(1);
      expect(storage.mutations[0]).assertEqual('PUT');
      expect(storage.operationLogs.length).assertEqual(1);
      expect(storage.operationLogs[0].action).assertEqual('open');
      expect(storage.operationLogs[0].client).assertEqual('harmony');
      expect(ssh.commands[0].indexOf('tmux new-session -d') >= 0).assertTrue();
      expect(ssh.lastOptions?.password).assertEqual('local-only');
      expect(state.task.id).assertEqual(coordinator.activeSessionId);
    });

    it('closes a local tab without killing its remote tmux session', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const state = await coordinator.openTask(testHost, testDirectory, testAgent);
      await coordinator.close(state.task.id, false);
      expect(coordinator.sessions.length).assertEqual(0);
      expect(ssh.execCommands.length).assertEqual(0);
      expect(storage.removed[0]).assertEqual(state.task.id);
      expect(storage.mutations[1]).assertEqual('DELETE');
    });

    it('requires the explicit terminate path to issue a remote tmux kill command', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const state = await coordinator.openTask(testHost, testDirectory, testAgent);
      await coordinator.close(state.task.id, true);
      expect(ssh.execCommands.length).assertEqual(1);
      expect(ssh.execCommands[0].indexOf('tmux kill-session') >= 0).assertTrue();
      expect(coordinator.sessions.length).assertEqual(0);
    });

    it('restores a task by attach-only semantics and reuses the same buffer state', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const task: TerminalTask = {
        id: 'existing-session', host: testHost, directory: testDirectory, agent: testAgent,
        displayName: 'Saved title', titleSource: 'manual'
      };
      const state = await coordinator.restoreTask(task);
      expect(ssh.commands[0].indexOf('tmux attach-session') >= 0).assertTrue();
      expect(ssh.commands[0].indexOf('tmux new-session') < 0).assertTrue();
      state.buffer.feed('persisted screen');
      const restored = await coordinator.restoreTask(task);
      expect(restored === state).assertTrue();
      expect(restored.buffer.visibleTextTail()).assertEqual(state.buffer.visibleTextTail());
    });

    it('refreshes active saved tasks and invalidates cached routes after host edits', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const first = await coordinator.openTask(testHost, testDirectory, testAgent);
      const updated: HostProfile = {
        id: testHost.id, name: testHost.name, address: testHost.address, port: testHost.port,
        username: testHost.username, password: 'new-secret', icon: testHost.icon, directories: testHost.directories,
        syncFingerprint: testHost.syncFingerprint, syncId: testHost.syncId,
        lanAddress: '192.168.1.99', externalAddress: testHost.externalAddress,
        legacyAddress: testHost.legacyAddress, lanPort: testHost.lanPort, externalPort: testHost.externalPort
      };
      await coordinator.updateHostProfile(updated);
      expect(first.task.host.lanAddress).assertEqual('192.168.1.99');
      expect(storage.saved[storage.saved.length - 1].host.password).assertEqual('new-secret');

      await coordinator.openTask(updated, testDirectory, testAgent);
      expect(ssh.lastOptions?.address).assertEqual('192.168.1.99');
    });
  });
}
