import { describe, expect, it } from '@ohos/hypium';
import { AgentPreset, HostProfile, OperationLogEntry, ProjectDirectory, TerminalTask } from '../../../main/ets/model/Models';
import { HostRouteResolver } from '../../../main/ets/ssh/HostRouteResolver';
import {
  SessionConnectOptions,
  SessionCoordinator,
  SessionExecResult,
  SessionHostKeyApproval,
  SessionHostCredentials,
  SessionRemoteMonitor,
  SessionPersistence,
  SessionTransport
} from '../../../main/ets/session/SessionCoordinator';
import { SessionMutationMethod, SyncSessionItem } from '../../../main/ets/sync/SyncConflict';
import { SyncSnapshot } from '../../../main/ets/sync/SyncCoordinator';
import { HostState } from '../../../main/ets/sync/SyncClient';
import { TerminalSessionState } from '../../../main/ets/session/TerminalSessionState';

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
  writes: string[] = [];
  closeIds: number[] = [];
  execCommands: string[] = [];
  resizeCalls: string[] = [];
  activeResizes: number = 0;
  maximumConcurrentResizes: number = 0;
  resizeGate: Promise<void> | undefined = undefined;
  resizeStarted: (() => void) | undefined = undefined;
  private resizeGateUsed: boolean = false;
  lastOptions: SessionConnectOptions | undefined = undefined;
  pendingReads: Map<number, (bytes: Uint8Array) => void> = new Map<number, (bytes: Uint8Array) => void>();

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
  read(connectionId: number, _maximumBytes?: number, _timeoutMs?: number): Promise<Uint8Array> {
    return new Promise<Uint8Array>((resolve): void => { this.pendingReads.set(connectionId, resolve); });
  }
  async write(_connectionId: number, data: string): Promise<void> {
    if (data === 'A') await new Promise<void>((resolve): void => { setTimeout(resolve, 25); });
    this.writes.push(data);
  }
  async resize(_connectionId: number, columns: number, rows: number): Promise<void> {
    this.resizeCalls.push(`${columns}x${rows}`);
    this.activeResizes++;
    this.maximumConcurrentResizes = Math.max(this.maximumConcurrentResizes, this.activeResizes);
    if (this.resizeGate !== undefined && !this.resizeGateUsed) {
      this.resizeGateUsed = true;
      this.resizeStarted?.();
      await this.resizeGate;
    }
    this.activeResizes--;
  }
  exec(_connectionId: number, command: string, _cwd?: string, _timeoutMs?: number): Promise<SessionExecResult> {
    this.execCommands.push(command);
    const result: SessionExecResult = { exitCode: 0, stdout: '', stderr: '', timedOut: false };
    return Promise.resolve(result);
  }
  close(connectionId: number): Promise<void> {
    this.closeIds.push(connectionId);
    const pendingRead = this.pendingReads.get(connectionId);
    if (pendingRead !== undefined) {
      this.pendingReads.delete(connectionId);
      pendingRead(new Uint8Array());
    }
    return Promise.resolve();
  }
}

class FakeSessionRemoteMonitor implements SessionRemoteMonitor {
  calls: string[] = [];
  denyInput: boolean = false;
  onSessionConnected(_state: TerminalSessionState): void { this.calls.push('connected'); }
  onBackground(): void { this.calls.push('background'); }
  async onSessionClosing(_state: TerminalSessionState): Promise<void> { this.calls.push('closing'); }
  async sendManualInput(_state: TerminalSessionState, send: () => Promise<void>): Promise<void> {
    this.calls.push('lease-request');
    if (this.denyInput) throw new Error('lease denied');
    this.calls.push('lease-granted');
    await send();
    this.calls.push('lease-released');
  }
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

    it('serializes fast terminal key writes and preserves character order', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const state = await coordinator.openTask(testHost, testDirectory, testAgent);
      await Promise.all([
        coordinator.send(state.task.id, 'A'),
        coordinator.send(state.task.id, 'B'),
        coordinator.send(state.task.id, 'C')
      ]);
      expect(ssh.writes.join('')).assertEqual('ABC');
    });

    it('waits for the remote input gate before sending and never writes after a denied lease', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const gate = new FakeSessionRemoteMonitor();
      coordinator.setRemoteMonitor(gate);
      const state = await coordinator.openTask(testHost, testDirectory, testAgent);
      await coordinator.send(state.task.id, 'A');
      expect(gate.calls.indexOf('lease-request') >= 0).assertTrue();
      expect(gate.calls.indexOf('lease-granted') < gate.calls.indexOf('lease-released')).assertTrue();
      expect(ssh.writes[0]).assertEqual('A');

      gate.denyInput = true;
      let failed: boolean = false;
      try { await coordinator.send(state.task.id, 'B'); } catch (_error) { failed = true; }
      expect(failed).assertTrue();
      expect(ssh.writes.join('')).assertEqual('A');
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

    it('refreshes the active host session list to match the shared snapshot', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const oldTask = await coordinator.openTask(testHost, testDirectory, testAgent);
      const snapshot: SyncSnapshot = {
        account: 'alice',
        hosts: [testHost],
        agents: [testAgent],
        hostStates: new Map<string, HostState>(),
        sessions: [{
          hostId: testHost.id,
          username: testHost.username,
          items: [{
            id: 'shared-session',
            directory_path: testDirectory.path,
            directory_name: testDirectory.name,
            agent_name: testAgent.name,
            agent_command: testAgent.command,
            display_name: 'Shared session',
            title_source: 'manual'
          }]
        }],
        operationLogs: []
      };

      await coordinator.restoreSharedSessions(snapshot);

      expect(coordinator.sessions.length).assertEqual(1);
      expect(coordinator.sessions[0].task.id).assertEqual('shared-session');
      expect(storage.removed.indexOf(oldTask.task.id) >= 0).assertTrue();
      expect(ssh.closeIds.length >= 1).assertTrue();
    });

    it('removes local panes when a complete shared snapshot no longer contains their host', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const oldTask = await coordinator.openTask(testHost, testDirectory, testAgent);
      const snapshot: SyncSnapshot = {
        account: 'alice',
        hosts: [],
        agents: [testAgent],
        hostStates: new Map<string, HostState>(),
        sessions: [],
        operationLogs: []
      };

      await coordinator.restoreSharedSessions(snapshot);

      expect(coordinator.sessions.length).assertEqual(0);
      expect(storage.removed.indexOf(oldTask.task.id) >= 0).assertTrue();
      expect(ssh.closeIds.length >= 1).assertTrue();
    });

    it('serializes PTY resizes and applies the latest pane dimensions', 0, async () => {
      const storage = new FakeSessionPersistence();
      const ssh = new FakeSessionTransport();
      const coordinator = createCoordinator(storage, ssh);
      const state = await coordinator.openTask(testHost, testDirectory, testAgent);
      let releaseResize: () => void = (): void => {};
      let signalResizeStarted: () => void = (): void => {};
      const resizeStarted = new Promise<void>((resolve): void => { signalResizeStarted = resolve; });
      ssh.resizeStarted = signalResizeStarted;
      ssh.resizeGate = new Promise<void>((resolve): void => { releaseResize = resolve; });

      const firstResize = coordinator.resize(state.task.id, 70, 20);
      await resizeStarted;
      const latestResize = coordinator.resize(state.task.id, 145, 45);
      releaseResize();
      await Promise.all([firstResize, latestResize]);

      expect(ssh.resizeCalls.join(',')).assertEqual('70x20,145x45');
      expect(ssh.maximumConcurrentResizes).assertEqual(1);
      expect(state.snapshot.columns).assertEqual(145);
      expect(state.snapshot.rows).assertEqual(45);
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
