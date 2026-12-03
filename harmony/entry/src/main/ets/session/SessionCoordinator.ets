import { BusinessError } from '@ohos.base';
import connection from '@ohos.net.connection';
import util from '@ohos.util';
import { AgentPreset, HostProfile, HostRoute, OperationLogEntry, ProjectDirectory, TerminalTask } from '../model/Models';
import { HostRouteResolver } from '../ssh/HostRouteResolver';
import { SyncSessionItem, SessionMutationMethod } from '../sync/SyncConflict';
import { SyncSnapshot } from '../sync/SyncCoordinator';
import { buildRemoteTerminationCommand, buildSessionAttachCommand, shouldMarkSessionUnread } from './SessionPolicy';
import { TerminalSessionState } from './TerminalSessionState';
import { autoConfirmEngine } from '../settings/AutoConfirmEngine';

export interface SessionTransport {
  connect(options: SessionConnectOptions, onHostKey: SessionHostKeyApproval): Promise<number>;
  openPty(connectionId: number, columns: number, rows: number, command?: string): Promise<void>;
  read(connectionId: number, maximumBytes?: number, timeoutMs?: number): Promise<Uint8Array>;
  write(connectionId: number, data: string): Promise<void>;
  resize(connectionId: number, columns: number, rows: number): Promise<void>;
  exec(connectionId: number, command: string, cwd?: string, timeoutMs?: number): Promise<SessionExecResult>;
  close(connectionId: number): Promise<void>;
}

export interface SessionExecResult {
  exitCode: number;
  stdout: string;
  stderr: string;
  timedOut: boolean;
}

export interface SessionConnectOptions {
  address: string;
  port: number;
  username: string;
  password?: string;
  publicKey?: string;
  privateKey?: string;
  privateKeyPassphrase?: string;
  timeoutMs?: number;
}

export interface SessionHostKeyChallenge {
  address: string;
  port: number;
  fingerprint: string;
}

export type SessionHostKeyApproval = (challenge: SessionHostKeyChallenge) => Promise<boolean>;

export interface SessionPersistence {
  loadHosts(): Promise<HostProfile[]>;
  loadAgents(): Promise<AgentPreset[]>;
  loadTasks(hosts: HostProfile[], agents: AgentPreset[]): Promise<TerminalTask[]>;
  loadHostCredentials(host: HostProfile): Promise<SessionHostCredentials>;
  activeAccountName(): string;
  saveOperationLog(entry: OperationLogEntry): Promise<void>;
  saveTask(task: TerminalTask): Promise<void>;
  removeTask(id: string): Promise<void>;
  enqueueSessionMutation(task: TerminalTask, method: SessionMutationMethod, item?: SyncSessionItem): Promise<void>;
}

export interface SessionHostCredentials {
  password?: string;
  privateKey?: string;
  privateKeyPassphrase?: string;
}

export type SessionListListener = (sessions: TerminalSessionState[], activeId: string) => void;

/** Owns task lifetime, SSH PTYs and buffers separately from route and tile components. */
export class SessionCoordinator {
  private readonly persistence: SessionPersistence;
  private readonly ssh: SessionTransport;
  private readonly routeResolver: HostRouteResolver;
  private readonly sessionsById: Map<string, TerminalSessionState> = new Map<string, TerminalSessionState>();
  private readonly listeners: Set<SessionListListener> = new Set<SessionListListener>();
  private readonly reconnecting: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private activeId: string = '';
  private initialized: boolean = false;
  private hostKeyApproval: SessionHostKeyApproval = async (): Promise<boolean> => false;
  private networkListener: connection.NetConnection | undefined = undefined;
  private readonly netAvailable = (_handle: connection.NetHandle): void => {
    void this.reconnectDisconnected();
  };

  constructor(
    persistence: SessionPersistence,
    ssh: SessionTransport,
    routeResolver: HostRouteResolver = new HostRouteResolver()
  ) {
    this.persistence = persistence;
    this.ssh = ssh;
    this.routeResolver = routeResolver;
  }

  get sessions(): TerminalSessionState[] {
    return Array.from(this.sessionsById.values());
  }

  get activeSessionId(): string {
    return this.activeId;
  }

  setHostKeyApprovalHandler(handler: SessionHostKeyApproval): void {
    this.hostKeyApproval = handler;
  }

  subscribe(listener: SessionListListener): () => void {
    this.listeners.add(listener);
    listener(this.sessions, this.activeId);
    return (): void => { this.listeners.delete(listener); };
  }

  async initialize(): Promise<void> {
    if (this.initialized) return;
    this.initialized = true;
    this.startNetworkListener();
    const hosts: HostProfile[] = await this.persistence.loadHosts();
    const agents: AgentPreset[] = await this.persistence.loadAgents();
    const tasks: TerminalTask[] = await this.persistence.loadTasks(hosts, agents);
    tasks.forEach((task: TerminalTask): void => {
      const state: TerminalSessionState = this.getOrCreateState(task);
      if (state.connectionState === 'idle' || state.connectionState === 'disconnected') {
        void this.connectState(state, true);
      }
    });
    this.publish();
  }

  async openTask(
    host: HostProfile,
    directory: ProjectDirectory,
    agent: AgentPreset,
    initialCommand: string = ''
  ): Promise<TerminalSessionState> {
    const id: string = makeTaskId();
    const task: TerminalTask = {
      id,
      host,
      directory,
      agent,
      displayName: `${directory.name} · ${agent.name}`,
      titleSource: 'default'
    };
    const state: TerminalSessionState = this.getOrCreateState(task);
    this.focus(id);
    await this.persistence.saveTask(task);
    await this.queueSessionMutation(task, 'PUT');
    await this.recordOperationLog(task, 'open');
    await this.connectState(state, false, initialCommand);
    return state;
  }

  async restoreTask(task: TerminalTask): Promise<TerminalSessionState> {
    const state: TerminalSessionState = this.getOrCreateState(task);
    this.focus(task.id);
    if (state.connectionState !== 'connected') await this.connectState(state, true);
    return state;
  }

  async restoreSharedSessions(snapshot: SyncSnapshot): Promise<void> {
    const taskById: Map<string, TerminalTask> = new Map<string, TerminalTask>();
    snapshot.sessions.forEach((hostSessions) => {
      const host: HostProfile | undefined = snapshot.hosts.find((item: HostProfile): boolean => item.id === hostSessions.hostId);
      if (host === undefined) return;
      hostSessions.items.forEach((item: SyncSessionItem): void => {
        const path: string = item.directory_path ?? '';
        const agentCommand: string = item.agent_command ?? '';
        if (path.length === 0 || agentCommand.length === 0 || item.id.length === 0) return;
        const directory: ProjectDirectory = host.directories.find((candidate: ProjectDirectory): boolean =>
          candidate.path === path) ?? {
          id: stableLocalId(`directory:${path}`),
          name: item.directory_name ?? path,
          path,
          icon: '📁'
        };
        const agent: AgentPreset = host.agents?.find((candidate: AgentPreset): boolean => candidate.command === agentCommand) ??
          snapshot.agents.find((candidate: AgentPreset): boolean => candidate.command === agentCommand) ?? {
            id: stableLocalId(`agent:${agentCommand}`),
            name: item.agent_name ?? agentCommand,
            command: agentCommand,
            icon: '✳'
          };
        const task: TerminalTask = {
          id: item.id,
          host,
          directory,
          agent,
          displayName: item.display_name ?? `${directory.name} · ${agent.name}`,
          titleSource: item.title_source ?? 'default'
        };
        taskById.set(task.id, task);
      });
    });
    for (const task of taskById.values()) {
      const existing: TerminalSessionState | undefined = this.sessionsById.get(task.id);
      if (existing === undefined) {
        const state: TerminalSessionState = this.getOrCreateState(task);
        await this.persistence.saveTask(task);
        await this.connectState(state, true);
      }
    }
  }

  focus(id: string): void {
    if (!this.sessionsById.has(id)) return;
    this.activeId = id;
    const state: TerminalSessionState = this.sessionsById.get(id)!;
    state.setUnread(false);
    this.publish();
  }

  invalidateHostRoute(hostId: string): void {
    this.routeResolver.invalidate(hostId);
  }

  async updateHostProfile(host: HostProfile): Promise<void> {
    this.invalidateHostRoute(host.id);
    for (const state of this.sessions) {
      if (state.task.host.id !== host.id) continue;
      const task: TerminalTask = copyTaskWithHost(state.task, host);
      state.updateTask(task);
      await this.persistence.saveTask(task);
    }
    this.publish();
  }

  async rename(id: string, title: string): Promise<void> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state === undefined) return;

    autoConfirmEngine.cancel(id);
    const normalized: string = title.trim().replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 512);
    if (normalized.length === 0) throw new Error('会话名称不能为空');
    const task: TerminalTask = copyTaskWithTitle(state.task, normalized, 'manual');
    state.updateTask(task);
    await this.persistence.saveTask(task);
    await this.queueSessionMutation(task, 'PUT');
    this.publish();
  }

  async close(id: string, terminateRemote: boolean): Promise<void> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state === undefined) return;

    autoConfirmEngine.cancel(id);
    if (terminateRemote) await this.terminateRemote(state);
    const connectionId: number = state.markClosed();
    this.sessionsById.delete(id);
    if (this.activeId === id) {
      const remaining: TerminalSessionState[] = this.sessions;
      this.activeId = remaining.length > 0 ? remaining[remaining.length - 1].task.id : '';
    }
    if (connectionId > 0) await this.closeConnection(connectionId);
    await this.persistence.removeTask(id);
    await this.queueSessionMutation(state.task, 'DELETE');
    this.publish();
  }

  async send(id: string, data: string): Promise<void> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state === undefined || state.currentConnectionId() <= 0 || state.connectionState !== 'connected') {
      throw new Error('SSH 会话当前未连接，输入未发送');
    }
    if (data.length > 0) autoConfirmEngine.cancel(id);
    await this.ssh.write(state.currentConnectionId(), data);
  }

  async execInSession(id: string, command: string, timeoutMs: number = 30000): Promise<SessionExecResult> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state === undefined || state.currentConnectionId() <= 0 || state.connectionState !== 'connected') {
      throw new Error('SSH 会话当前未连接，命令未执行');
    }
    return await this.ssh.exec(state.currentConnectionId(), command, state.task.directory.path, timeoutMs);
  }

  async resize(id: string, columns: number, rows: number): Promise<void> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state === undefined) return;
    state.buffer.resize(columns, rows);
    state.snapshot = state.buffer.snapshot();
    state.notifyChanged();
    if (state.currentConnectionId() > 0 && state.connectionState === 'connected') {
      await this.ssh.resize(state.currentConnectionId(), state.snapshot.columns, state.snapshot.rows);
    }
  }

  async reconnect(id: string): Promise<void> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state === undefined || state.connectionState === 'closed') return;
    const active: Promise<void> | undefined = this.reconnecting.get(id);
    if (active !== undefined) return active;
    const attempt: Promise<void> = this.reconnectState(state);
    this.reconnecting.set(id, attempt);
    try {
      await attempt;
    } finally {
      if (this.reconnecting.get(id) === attempt) this.reconnecting.delete(id);
    }
  }

  async reconnectDisconnected(): Promise<void> {
    const disconnected: TerminalSessionState[] = this.sessions.filter((state: TerminalSessionState): boolean =>
      state.connectionState === 'disconnected' || state.connectionState === 'idle');
    await Promise.all(disconnected.map((state: TerminalSessionState): Promise<void> => this.reconnect(state.task.id)));
  }

  async onForeground(): Promise<void> {
    await this.reconnectDisconnected();
  }

  private async reconnectState(state: TerminalSessionState): Promise<void> {
    const oldConnection: number = state.clearConnection();
    if (oldConnection > 0) await this.closeConnection(oldConnection);
    this.routeResolver.invalidate(state.task.host.id);
    await this.connectState(state, true);
  }

  private async connectState(state: TerminalSessionState, restoreOnly: boolean, initialCommand: string = ''): Promise<void> {
    if (state.connectionState === 'closed') return;
    const token: number = state.beginConnection();
    let connectionId: number = 0;
    try {
      const route: HostRoute = await this.routeResolver.resolve(state.task.host, true);
      if (route.address.trim().length === 0 || route.port < 1 || route.port > 65535) {
        throw new Error('主机没有有效的 SSH 地址或端口');
      }
      const credentials: SessionHostCredentials = await this.persistence.loadHostCredentials(state.task.host);
      const options: SessionConnectOptions = {
        address: route.address,
        port: route.port,
        username: state.task.host.username,
        password: credentials.password,
        privateKey: credentials.privateKey,
        privateKeyPassphrase: credentials.privateKeyPassphrase,
        timeoutMs: 12000
      };
      connectionId = await this.ssh.connect(options, this.hostKeyApproval);
      if (!state.isCurrentConnection(token)) {
        await this.closeConnection(connectionId);
        return;
      }
      const snapshot = state.buffer.snapshot();
      const command: string = buildSessionAttachCommand(state.task, restoreOnly);
      await this.ssh.openPty(connectionId, snapshot.columns, snapshot.rows, command);
      if (!state.isCurrentConnection(token)) {
        await this.closeConnection(connectionId);
        return;
      }
      state.setConnection(connectionId, token, route.isLan ? '局域网' : '外网');
      this.publish();
      if (!restoreOnly && initialCommand.length > 0) await this.ssh.write(connectionId, `${initialCommand}\r`);
      void this.readLoop(state, connectionId, token);
    } catch (error) {
      if (connectionId > 0) await this.closeConnection(connectionId);
      if (state.isCurrentConnection(token)) {
        state.clearConnection(token);
        state.setStatus(`连接失败 · ${errorText(error)}`, 'disconnected');
        this.publish();
      }
    }
  }

  private async readLoop(state: TerminalSessionState, connectionId: number, token: number): Promise<void> {
    while (state.isCurrentConnection(token) && state.currentConnectionId() === connectionId) {
      try {
        const bytes: Uint8Array = await this.ssh.read(connectionId, 16384, 300);
        if (bytes.length === 0) continue;
        state.receive(bytes);
        if (shouldMarkSessionUnread('terminal', this.activeId, state.task.id)) state.setUnread(true);
        this.publish();
      } catch (error) {
        if (state.isCurrentConnection(token)) {
          state.clearConnection(token);
          state.setStatus(`SSH 已断开 · ${errorText(error)}`, 'disconnected');
          this.publish();
          await this.closeConnection(connectionId);
        }
        return;
      }
    }
  }

  private async terminateRemote(state: TerminalSessionState): Promise<void> {
    const command: string = buildRemoteTerminationCommand(state.task.id);
    const existingConnection: number = state.currentConnectionId();
    if (existingConnection > 0 && state.connectionState === 'connected') {
      await this.ssh.exec(existingConnection, command, state.task.directory.path, 6000);
      return;
    }
    const route: HostRoute = await this.routeResolver.resolve(state.task.host, true);
    const connectionId: number = await this.ssh.connect({
      address: route.address,
      port: route.port,
      username: state.task.host.username,
      password: state.task.host.password,
      timeoutMs: 12000
    }, this.hostKeyApproval);
    try {
      await this.ssh.exec(connectionId, command, state.task.directory.path, 6000);
    } finally {
      await this.closeConnection(connectionId);
    }
  }

  private getOrCreateState(task: TerminalTask): TerminalSessionState {
    const existing: TerminalSessionState | undefined = this.sessionsById.get(task.id);
    if (existing !== undefined) return existing;
    const state: TerminalSessionState = new TerminalSessionState(task);
    state.buffer.onAgentTitle = (title: string): void => { void this.applyAgentTitle(state, title); };
    this.sessionsById.set(task.id, state);
    if (this.activeId.length === 0) this.activeId = task.id;
    state.subscribe((): void => this.publish());
    this.publish();
    return state;
  }

  private async applyAgentTitle(state: TerminalSessionState, title: string): Promise<void> {
    if (state.task.titleSource === 'manual' || title.trim().length === 0) return;
    const normalized: string = title.trim().replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 512);
    if (normalized.length === 0 || normalized === state.task.displayName) return;
    const task: TerminalTask = copyTaskWithTitle(state.task, normalized, 'agent');
    state.updateTask(task);
    await this.persistence.saveTask(task);
    await this.queueSessionMutation(task, 'PUT');
  }

  private async queueSessionMutation(task: TerminalTask, method: SessionMutationMethod): Promise<void> {
    try {
      await this.persistence.enqueueSessionMutation(task, method);
    } catch (error) {
      console.error(`Session sync mutation could not be queued: ${errorText(error)}`);
    }
  }

  private async recordOperationLog(task: TerminalTask, action: string): Promise<void> {
    const now: number = Date.now();
    const entry: OperationLogEntry = {
      id: makeTaskId().replace(/-/g, ''),
      createdAt: now,
      updatedAt: now,
      hostId: task.host.id,
      hostName: task.host.name,
      sshUsername: task.host.username,
      directoryId: task.directory.id,
      directoryName: task.directory.name,
      directoryPath: task.directory.path,
      agentId: task.agent.id,
      agentName: task.agent.name,
      agentCommand: task.agent.command,
      sessionId: task.id,
      sessionName: task.displayName,
      client: 'harmony',
      action,
      account: this.persistence.activeAccountName().trim().toLowerCase() || 'local',
      agentIcon: task.agent.icon,
      titleSource: task.titleSource
    };
    try {
      await this.persistence.saveOperationLog(entry);
    } catch (error) {
      console.warn(`Operation log could not be saved: ${errorText(error)}`);
    }
  }

  private startNetworkListener(): void {
    if (this.networkListener !== undefined) return;
    const listener: connection.NetConnection = connection.createNetConnection();
    listener.on('netAvailable', this.netAvailable);
    listener.register((error: BusinessError): void => {
      if (error !== undefined && error !== null) {
        console.warn(`Network recovery listener unavailable: ${error.message}`);
        return;
      }
      this.networkListener = listener;
    });
  }

  private async closeConnection(connectionId: number): Promise<void> {
    try {
      await this.ssh.close(connectionId);
    } catch (_error) {
      // Closing a socket after a remote disconnect is already complete is harmless.
    }
  }

  private publish(): void {
    const states: TerminalSessionState[] = this.sessions;
    this.listeners.forEach((listener: SessionListListener): void => listener(states, this.activeId));
  }
}

function makeTaskId(): string {
  return util.generateRandomUUID();
}

function stableLocalId(value: string): string {
  let hash: number = 2166136261;
  for (let index = 0; index < value.length; index++) hash = Math.imul(hash ^ value.charCodeAt(index), 16777619) >>> 0;
  return `shared-${hash.toString(16)}`;
}

function errorText(error: Object): string {
  if (error instanceof Error) return error.message;
  return String(error);
}

function copyTaskWithTitle(task: TerminalTask, title: string, titleSource: string): TerminalTask {
  return {
    id: task.id,
    host: task.host,
    directory: task.directory,
    agent: task.agent,
    displayName: title,
    titleSource
  };
}

function copyTaskWithHost(task: TerminalTask, host: HostProfile): TerminalTask {
  return {
    id: task.id,
    host,
    directory: task.directory,
    agent: task.agent,
    displayName: task.displayName,
    titleSource: task.titleSource
  };
}
