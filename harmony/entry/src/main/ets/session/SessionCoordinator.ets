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
import { TerminalSnapshot } from '../terminal/TerminalTypes';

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

/** Coordinates per-pane input with the remote monitor without owning the SSH transport. */
export interface SessionRemoteMonitor {
  onSessionConnected(state: TerminalSessionState): void;
  onBackground(): void;
  onSessionClosing(state: TerminalSessionState): Promise<void>;
  prepareManualInput(state: TerminalSessionState): Promise<void>;
  sendManualInput(state: TerminalSessionState, send: () => Promise<void>): Promise<void>;
}

/** Owns task lifetime, SSH PTYs and buffers separately from route and tile components. */
export class SessionCoordinator {
  private readonly persistence: SessionPersistence;
  private readonly ssh: SessionTransport;
  private readonly routeResolver: HostRouteResolver;
  private readonly sessionsById: Map<string, TerminalSessionState> = new Map<string, TerminalSessionState>();
  private readonly reconnecting: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private readonly pendingWrites: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private readonly credentialsByHost: Map<string, Promise<SessionHostCredentials>> =
    new Map<string, Promise<SessionHostCredentials>>();
  private activeId: string = '';
  private initialized: boolean = false;
  private readonly listeners: Set<SessionListListener> = new Set<SessionListListener>();
  private hostKeyApproval: SessionHostKeyApproval = async (): Promise<boolean> => false;
  private networkListener: connection.NetConnection | undefined = undefined;
  private readonly pendingResizes: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private remoteMonitor: SessionRemoteMonitor | undefined = undefined;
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

  setRemoteMonitor(monitor: SessionRemoteMonitor): void {
    this.remoteMonitor = monitor;
  }

  subscribe(listener: SessionListListener): () => void {
    this.listeners.add(listener);
    listener(this.sessions, this.activeId);
    return (): void => {
      this.listeners.delete(listener);
    };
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
      const savedPassword: string | undefined = task.host.password;
      if (savedPassword !== undefined && savedPassword.length > 0 &&
        state.task.host.password !== savedPassword) {
        const hydratedHost: HostProfile = copyHostWithPassword(state.task.host, savedPassword);
        state.updateTask(copyTaskWithHost(state.task, hydratedHost));
        this.credentialsByHost.delete(task.host.id);
        state.interruptPendingConnection('本机已加载 SSH 密码，准备重新连接…');
      }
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
    const remoteIdsByScope: Map<string, Set<string>> = new Map<string, Set<string>>();
    snapshot.sessions.forEach((hostSessions) => {
      const scope: string = sessionScope(hostSessions.hostId, hostSessions.username);
      const remoteIds: Set<string> = remoteIdsByScope.get(scope) ?? new Set<string>();
      hostSessions.items.forEach((item: SyncSessionItem): void => {
        if (item.id.length > 0) remoteIds.add(item.id);
      });
      remoteIdsByScope.set(scope, remoteIds);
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

    for (const state of this.sessions) {
      const scope: string = sessionScope(state.task.host.id, state.task.host.username);
      const remoteIds: Set<string> | undefined = remoteIdsByScope.get(scope);
      const hostStillExists: boolean = snapshot.hosts.some((host: HostProfile): boolean =>
        sessionScope(host.id, host.username) === scope);
      // Host IDs may be remapped during sync. A task present anywhere in the
      // authoritative snapshot must survive until the matching task updates it.
      if (taskById.has(state.task.id) || remoteIds?.has(state.task.id) === true ||
        (remoteIds === undefined && hostStillExists)) continue;
      const connectionId: number = state.markClosed();
      this.sessionsById.delete(state.task.id);
      if (connectionId > 0) await this.closeConnection(connectionId);
      await this.persistence.removeTask(state.task.id);
      if (this.activeId === state.task.id) this.activeId = '';
    }

    for (const task of taskById.values()) {
      const existing: TerminalSessionState | undefined = this.sessionsById.get(task.id);
      if (existing === undefined) {
        const state: TerminalSessionState = this.getOrCreateState(task);
        await this.persistence.saveTask(task);
        await this.connectState(state, true);
      } else {
        if (existing.task.displayName !== task.displayName || existing.task.titleSource !== task.titleSource) {
          existing.updateTask(task);
          await this.persistence.saveTask(task);
        }
        if (existing.connectionState === 'idle' || existing.connectionState === 'disconnected') {
          await this.reconnect(existing.task.id);
        }
      }
    }
    if (this.activeId.length === 0 && this.sessions.length > 0) {
      this.activeId = this.sessions[this.sessions.length - 1].task.id;
    }
    this.publish();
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
    this.credentialsByHost.delete(host.id);
    const retryIds: string[] = [];
    for (const state of this.sessions) {
      if (state.task.host.id !== host.id) continue;
      const task: TerminalTask = copyTaskWithHost(state.task, host);
      state.updateTask(task);
      await this.persistence.saveTask(task);
      if (state.connectionState === 'disconnected' || state.connectionState === 'idle' ||
        state.connectionState === 'connecting') {
        retryIds.push(state.task.id);
      }
    }
    this.publish();
    retryIds.forEach((id: string): void => { void this.reconnect(id); });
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
    state.setStatus(terminateRemote ? '正在结束远端会话…' : '正在关闭本地标签…', state.connectionState);
    let closeError: string = '';
    try { await this.remoteMonitor?.onSessionClosing(state); }
    catch (error) { closeError = errorText(error as Object); }
    if (terminateRemote) {
      try { await this.terminateRemote(state); }
      catch (error) { closeError = errorText(error as Object); }
    }
    const connectionId: number = state.markClosed();
    this.sessionsById.delete(id);
    if (this.activeId === id) {
      const remaining: TerminalSessionState[] = this.sessions;
      this.activeId = remaining.length > 0 ? remaining[remaining.length - 1].task.id : '';
    }
    if (connectionId > 0) await this.closeConnection(connectionId);
    try { await this.persistence.removeTask(id); }
    catch (error) {
      if (closeError.length === 0) closeError = `本地会话记录未能删除：${errorText(error as Object)}`;
    }
    await this.queueSessionMutation(state.task, 'DELETE');
    this.publish();
    if (closeError.length > 0) throw new Error(terminateRemote ?
      `本地窗口已关闭，但远端结束未确认：${closeError}` : `窗口已关闭，但清理未完成：${closeError}`);
  }

  async prepareManualInput(id: string): Promise<void> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state !== undefined) await this.remoteMonitor?.prepareManualInput(state);
  }

  async send(id: string, data: string): Promise<void> {
    const state: TerminalSessionState | undefined = this.sessionsById.get(id);
    if (state === undefined || state.currentConnectionId() <= 0 || state.connectionState !== 'connected') {
      throw new Error('SSH 会话当前未连接，输入未发送');
    }
    if (data.length > 0) autoConfirmEngine.cancel(id);
    const send = async (): Promise<void> => {
      const connectionId: number = state.currentConnectionId();
      const previous: Promise<void> = this.pendingWrites.get(id) ?? Promise.resolve();
      const queued: Promise<void> = previous.catch((): void => {}).then(async (): Promise<void> => {
        const current: TerminalSessionState | undefined = this.sessionsById.get(id);
        if (current !== state || current.connectionState !== 'connected' ||
          current.currentConnectionId() !== connectionId) {
          throw new Error('SSH 会话已变化，输入未发送');
        }
        await this.ssh.write(connectionId, data);
      });
      this.pendingWrites.set(id, queued);
      try {
        await queued;
      } finally {
        if (this.pendingWrites.get(id) === queued) this.pendingWrites.delete(id);
      }
    };
    if (this.remoteMonitor !== undefined) await this.remoteMonitor.sendManualInput(state, send);
    else await send();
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
    if (state.snapshot.columns === columns && state.snapshot.rows === rows) return;
    state.buffer.resize(columns, rows);
    state.snapshot = state.buffer.snapshot();
    state.notifyChanged();
    if (state.currentConnectionId() > 0 && state.connectionState === 'connected') {
      const connectionId: number = state.currentConnectionId();
      const pending: Promise<void> | undefined = this.pendingResizes.get(id);
      if (pending !== undefined) {
        await pending;
        return;
      }
      const resizeRun: Promise<void> = this.flushPendingResize(state, connectionId);
      this.pendingResizes.set(id, resizeRun);
      try {
        await resizeRun;
      } finally {
        if (this.pendingResizes.get(id) === resizeRun) this.pendingResizes.delete(id);
      }
    }
  }

  private async flushPendingResize(state: TerminalSessionState, connectionId: number): Promise<void> {
    let appliedColumns: number = -1;
    let appliedRows: number = -1;
    while (this.sessionsById.get(state.task.id) === state && state.connectionState === 'connected' &&
      state.currentConnectionId() === connectionId) {
      const latest: TerminalSnapshot = state.buffer.snapshot();
      if (latest.columns === appliedColumns && latest.rows === appliedRows) return;
      await this.ssh.resize(connectionId, latest.columns, latest.rows);
      appliedColumns = latest.columns;
      appliedRows = latest.rows;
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
    // A HUKS credential-read promise can be suspended when Harmony freezes the
    // app in the background. Do not reuse it or its reconnect wrapper on resume.
    this.credentialsByHost.clear();
    this.reconnecting.clear();
    const staleConnectionIds: number[] = [];
    this.sessions.forEach((state: TerminalSessionState): void => {
      if (state.connectionState === 'connected') {
        const connectionId: number = state.invalidateConnection('前台恢复时重新连接 SSH…');
        if (connectionId > 0) staleConnectionIds.push(connectionId);
      } else {
        state.interruptPendingConnection('前台恢复时发现连接未完成，将重新连接…');
      }
    });
    await Promise.all(staleConnectionIds.map((connectionId: number): Promise<void> =>
      this.closeConnection(connectionId)));
    await this.reconnectDisconnected();
  }

  onBackground(): void {
    // Drop in-flight credential reads before the process is frozen. A resumed
    // connect must start a fresh read from the local vault.
    this.credentialsByHost.clear();
    this.reconnecting.clear();
    this.remoteMonitor?.onBackground();
    this.sessions.forEach((state: TerminalSessionState): void => {
      state.interruptPendingConnection('应用进入后台时连接中断，返回后将自动重试…');
    });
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
      state.setStatus('正在读取本机 SSH 凭据…', 'connecting');
      const credentials: SessionHostCredentials = await this.loadHostCredentials(state.task.host);
      if (!state.isCurrentConnection(token)) return;
      const hasPassword: boolean = (credentials.password ?? '').length > 0;
      const hasPrivateKey: boolean = (credentials.privateKey ?? '').trim().length > 0;
      if (!hasPassword && !hasPrivateKey) {
        throw new Error('本机未保存 SSH 凭据，请到“主机”编辑并填写密码或私钥。');
      }
      const routes: HostRoute[] = this.routeResolver.candidates(state.task.host, true);
      if (routes.length === 0) {
        throw new Error('主机没有有效的 SSH 地址或端口');
      }
      let activeRoute: HostRoute = routes[0];
      for (let index = 0; index < routes.length; index++) {
        if (!state.isCurrentConnection(token)) return;
        const route: HostRoute = routes[index];
        state.setStatus(`正在连接 SSH · ${route.isLan ? '局域网' : '外网'}…`, 'connecting');
        try {
          connectionId = await this.ssh.connect({
            address: route.address,
            port: route.port,
            username: state.task.host.username,
            password: credentials.password,
            privateKey: credentials.privateKey,
            privateKeyPassphrase: credentials.privateKeyPassphrase,
            timeoutMs: 12000
          }, async (challenge: SessionHostKeyChallenge): Promise<boolean> => {
            if (!state.isCurrentConnection(token)) return false;
            state.setStatus('等待确认 SSH 主机指纹…', 'connecting');
            const approved: boolean = await this.hostKeyApproval(challenge);
            return approved && state.isCurrentConnection(token);
          });
          activeRoute = route;
          this.routeResolver.updateRoute(state.task.host.id, {
            address: route.address,
            port: route.port,
            isLan: route.isLan,
            reachable: true
          });
          break;
        } catch (error) {
          if (index >= routes.length - 1 || !isEndpointNetworkError(error as Object)) {
            throw error instanceof Error ? error : new Error(String(error));
          }
        }
      }
      if (connectionId <= 0) throw new Error('SSH 连接失败');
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
      state.setConnection(connectionId, token, activeRoute.isLan ? '局域网' : '外网');
      this.remoteMonitor?.onSessionConnected(state);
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
      try {
        await this.ssh.exec(existingConnection, command, state.task.directory.path, 6000);
        return;
      } catch (_existingConnectionError) {
        // The attached PTY can be torn down as part of killing its tmux session;
        // retry from a short-lived SSH connection so the user action is idempotent.
      }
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

  private async loadHostCredentials(host: HostProfile): Promise<SessionHostCredentials> {
    let pending: Promise<SessionHostCredentials> | undefined = this.credentialsByHost.get(host.id);
    if (pending === undefined) {
      pending = this.persistence.loadHostCredentials(host);
      this.credentialsByHost.set(host.id, pending);
    }
    try {
      return await pending;
    } catch (error) {
      if (this.credentialsByHost.get(host.id) === pending) this.credentialsByHost.delete(host.id);
      throw error instanceof Error ? error : new Error(String(error));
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

function sessionScope(hostId: string, username: string): string {
  return `${hostId}\u0000${username}`;
}

function errorText(error: Object): string {
  if (error instanceof Error) return error.message;
  return String(error);
}

function isEndpointNetworkError(error: Object): boolean {
  const message: string = errorText(error);
  return message.startsWith('SSH_DNS_ERROR:') || message.startsWith('SSH_CONNECT_FAILED:') ||
    message.startsWith('SSH_HANDSHAKE_FAILED:');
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

function copyHostWithPassword(host: HostProfile, password: string): HostProfile {
  return {
    id: host.id,
    name: host.name,
    address: host.address,
    port: host.port,
    username: host.username,
    password,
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
    selectedAgentCommand: host.selectedAgentCommand,
    legacyKeys: host.legacyKeys,
    syncDeleted: host.syncDeleted,
    syncCanonicalId: host.syncCanonicalId
  };
}
