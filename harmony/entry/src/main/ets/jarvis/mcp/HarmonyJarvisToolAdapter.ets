import common from '@ohos.app.ability.common';
import batteryInfo from '@ohos.batteryInfo';
import http from '@ohos.net.http';
import util from '@ohos.util';
import { AgentPreset, AccountSettings, HostProfile, OperationLogEntry, ProjectDirectory, TerminalTask } from '../../model/Models';
import { TerminalSessionState } from '../../session/TerminalSessionState';
import { SessionCoordinator } from '../../session/SessionCoordinator';
import { LocalStore, localStore } from '../../storage/LocalStore';
import { SyncCoordinator, syncCoordinator } from '../../sync/SyncCoordinator';
import { autoConfirmEngine } from '../../settings/AutoConfirmEngine';
import { AppUpdateController } from '../../update/AppUpdateController';
import { RemoteFileBrowser } from '../../files/RemoteFileBrowser';
import { RemoteFileTransfer } from '../../files/RemoteFileTransfer';
import { SystemShare } from '../../files/SystemShare';
import { SshNative } from '../../ssh/SshNative';
import { HostRouteResolver } from '../../ssh/HostRouteResolver';
import { MemoryManager } from '../MemoryManager';
import { JarvisConfig } from '../JarvisConfig';
import { JarvisCoordinatorPort } from '../JarvisCoordinator';
import { normalizeModelEndpoint } from '../JarvisPolicy';
import { WatchController } from '../watcher/WatchController';
import { JarvisToolConfirmation, JarvisToolExecutor, ToolArguments, ToolOpResult } from './McpTool';

interface RemoteEntrySummary { name: string; path: string; directory: boolean; size: number; modified_at?: number; }
interface OperationLogSummary {
  id: string; session_id: string; session_name: string; host_id: string; host_name: string;
  workspace_path: string; agent_command: string; action: string; created_at: number;
}
interface HostSummary {
  id: string; name: string; address: string; port: number; username: string; icon: string;
  workspaces: number; agent_count: number;
}
interface SettingsPatch {
  sync_url?: string; offline_mode?: boolean; auto_enter_enabled?: boolean; auto_enter_delay_seconds?: number;
  quota_interval_seconds?: number; device_layout_mode?: string; tiled_mode?: boolean;
  jarvis_enabled?: boolean; jarvis_wake_word?: string; jarvis_auto_confirm?: boolean;
  jarvis_notify_finished?: boolean; jarvis_sco_enabled?: boolean; jarvis_asr_mode?: string;
  jarvis_target_host_id?: string; jarvis_target_agent_command?: string; jarvis_model?: string;
  jarvis_effort?: string; jarvis_model_api_enabled?: boolean; jarvis_model_api_url?: string;
  jarvis_model_api_name?: string; jarvis_watch_speak_enabled?: boolean;
  monitor_alerts_enabled?: boolean; meeting_continue_in_background?: boolean;
  terminal_font_size?: number; ime_enter_sends?: boolean; sync_interval_seconds?: number;
}

export interface JarvisAppToolUi extends JarvisToolConfirmation {
  context(): common.UIAbilityContext;
  currentRoute(): string;
  navigate(route: string): void;
  hostsChanged(hosts: HostProfile[]): void;
  agentsChanged(agents: AgentPreset[]): void;
  approveHostKey(address: string, port: number, fingerprint: string): Promise<boolean>;
  vibrate(durationMs: number): Promise<void>;
  closeAwake(): void;
  updateLayout(tiled: boolean): void;
}

/** Maps the Android MCP tool set onto the native Harmony repositories and session services. */
export class HarmonyJarvisToolAdapter implements JarvisToolExecutor, JarvisCoordinatorPort {
  private readonly store: LocalStore;
  private readonly sync: SyncCoordinator;
  private readonly sessions: SessionCoordinator;
  private readonly memory: MemoryManager;
  private readonly config: JarvisConfig;
  private readonly ui: JarvisAppToolUi;
  private readonly ssh: SshNative;
  private readonly fileBrowser: RemoteFileBrowser;
  private readonly fileTransfer: RemoteFileTransfer;
  private readonly updateController: AppUpdateController;
  private watcher: WatchController | undefined = undefined;
  private readonly routeResolver: HostRouteResolver = new HostRouteResolver();

  constructor(sessions: SessionCoordinator, memory: MemoryManager, config: JarvisConfig, ui: JarvisAppToolUi,
    store: LocalStore = localStore, sync: SyncCoordinator = syncCoordinator) {
    this.sessions = sessions;
    this.memory = memory;
    this.config = config;
    this.ui = ui;
    this.store = store;
    this.sync = sync;
    this.ssh = new SshNative(store);
    this.fileBrowser = new RemoteFileBrowser(store, this.ssh,
      async (challenge): Promise<boolean> => await ui.approveHostKey(challenge.address, challenge.port, challenge.fingerprint));
    this.fileTransfer = new RemoteFileTransfer(store, this.ssh, this.fileBrowser, ui.context());
    this.updateController = new AppUpdateController();
    this.updateController.configure(ui.context());
  }

  setWatchController(watcher: WatchController): void { this.watcher = watcher; }

  async appState(): Promise<string> {
    const hosts: HostProfile[] = await this.store.loadHosts();
    const globalAgents: AgentPreset[] = await this.store.loadAgents();
    const hostNames: string[] = hosts.map((host: HostProfile): string => host.name);
    const settings: string = `route=${this.ui.currentRoute()}, account=${this.store.activeAccountName()}, ` +
      `sync=${this.sync.currentState().status}, hosts=${new Set<string>(hostNames).size}, sessions=${this.sessions.sessions.length}`;
    const hostLines: string[] = hosts.map((host: HostProfile): string => {
      const hostAgents: AgentPreset[] = host.agents ?? globalAgents;
      const directoryText: string = host.directories.map((directory: ProjectDirectory): string =>
        `${directory.name}=${directory.path}`).join(', ');
      const agentText: string = hostAgents.map((agent: AgentPreset): string => `${agent.name}=${agent.command}`).join(', ');
      return `host_id=${host.id}; host_name=${host.name}; address=${host.address}; user=${host.username}; ` +
        `workspaces=[${directoryText}]; agents=[${agentText}]`;
    });
    const target = await this.config.load();
    return `${settings}\nJarvis target: host_id=${target.targetHostId}; agent_command=${target.targetAgentCommand}; ` +
      `workspace_path=${target.targetWorkspacePath}\nConfigured hosts:\n${hostLines.join('\n')}\nOpen sessions:\n` +
      this.describeSessions(this.sessions.sessions);
  }

  async execute(name: string, args: ToolArguments): Promise<ToolOpResult> {
    try {
      switch (name) {
        case 'get_capabilities': return success('HarmonyOS 原生支持主机/Agent/工作区管理、SSH/tmux 多会话、文件、同步、历史、Jarvis 语音、会议录音/纪要和任务监工提醒。');
        case 'manage_app_update': return await this.manageAppUpdate(argString(args, 'action', 'status'));
        case 'run_terminal_command': return await this.runTerminalCommand(args);
        case 'get_app_state': return success(await this.appState());
        case 'list_open_workspaces': return success(this.describeSessions(this.sessions.sessions));
        case 'select_host': return await this.selectHost(args);
        case 'select_agent': return await this.selectAgent(args);
        case 'open_terminal': return await this.openTerminal(args, false);
        case 'run_in_workspace': return await this.runInWorkspace(args);
        case 'dispatch_task': return await this.openTerminal(args, true);
        case 'focus_terminal': return this.focusTerminal(args);
        case 'close_terminal': return await this.closeTerminal(args);
        case 'reconnect_terminal': return await this.reconnectTerminal(args);
        case 'rename_terminal': return await this.renameTerminal(args);
        case 'scroll_terminal': return this.scrollTerminal(args);
        case 'confirm_terminal': return await this.confirmTerminal(args);
        case 'send_terminal_text': return await this.sendTerminalText(args);
        case 'send_terminal_keys': return await this.sendTerminalKeys(args);
        case 'read_terminal_screen': return this.readTerminalScreen(args);
        case 'set_view_mode': return await this.setViewMode(args);
        case 'set_auto_confirm': return await this.setAutoConfirm(args);
        case 'trigger_sync': return await this.triggerSync();
        case 'get_ssh_public_key': return await this.getPublicKey();
        case 'add_workspace': return await this.addWorkspace(args);
        case 'delete_workspace': return await this.deleteWorkspace(args);
        case 'chat_with_agent': return await this.chatWithAgent(args);
        case 'speak_to_user': return success(argString(args, 'text', ''));
        case 'vibrate_phone': return await this.vibrate(args);
        case 'get_device_state': return success(`HarmonyOS 原生客户端；电量 ${batteryInfo.batterySOC}%；充电状态 ${batteryInfo.chargingStatus}；` +
          `账号 ${this.store.activeAccountName()}；${this.sessions.sessions.length} 个 SSH 会话。`);
        case 'navigate_screen': return this.navigateScreen(args);
        case 'close_awake': this.ui.closeAwake(); return success(argString(args, 'farewell', 'Jarvis 已结束本轮聆听。'));
        case 'get_task_status': return this.getTaskStatus(args);
        case 'manage_host': return await this.manageHost(args);
        case 'manage_agent': return await this.manageAgent(args);
        case 'manage_workspace': return await this.manageWorkspace(args);
        case 'manage_remote_files': return await this.manageRemoteFiles(args);
        case 'send_wechat_message': return await this.sendWechatMessage(args);
        case 'manage_logs': return await this.manageLogs(args);
        case 'update_settings': return await this.updateSettings(args);
        case 'manage_session_window': return this.manageSessionWindow(args);
        case 'start_watching_task': return await this.startWatching(argString(args, 'session_id'));
        case 'stop_watching_task': return this.stopWatching(argString(args, 'session_id'));
        case 'get_watch_status': return success(this.watcher?.status() ?? '后台监工控制器尚未初始化。');
        case 'manage_memory': return await this.manageMemory(args);
        case 'web_search': return await this.webSearch(args);
        case 'web_fetch': return await this.webFetch(args);
        default: return failure(`工具 ${name} 未实现。`);
      }
    } catch (error) {
      return failure(error instanceof Error ? error.message : String(error));
    }
  }

  private describeSessions(sessions: TerminalSessionState[]): string {
    if (sessions.length === 0) return '当前没有打开的 SSH 会话。';
    const rows: string[] = sessions.map((state: TerminalSessionState, index: number): string => {
      return `${index}. session_id=${state.task.id}; host_id=${state.task.host.id}; host=${state.task.host.name}; ` +
        `workspace=${state.task.directory.path}; agent_command=${state.task.agent.command}; ` +
        `status=${state.connectionState}/${state.status}; unread=${state.unread}; needs_action=${state.needsAction}`;
    });
    return rows.join('\n').slice(0, 4500);
  }

  private async manageAppUpdate(action: string): Promise<ToolOpResult> {
    if (action === 'check') {
      await this.updateController.check();
      await this.updateController.checkAppGallery();
    } else if (action === 'download') {
      await this.updateController.download();
    } else if (action === 'stop') {
      await this.updateController.stop();
    } else if (action === 'open_market') {
      await this.updateController.showAppGalleryUpdate();
    }
    const state = this.updateController.status();
    return state.error.length > 0 ? failure(state.message + '：' + state.error) : success(`${state.message}；进度 ${state.progress}%`);
  }

  private async runTerminalCommand(args: ToolArguments): Promise<ToolOpResult> {
    const command: string = argString(args, 'command');
    if (command.trim().length === 0) return failure('请提供要执行的远程命令。');
    const session: TerminalSessionState | undefined = this.selectSession(args);
    if (session === undefined) return failure('没有唯一匹配的已连接会话；请指定 session_id、主机 ID 和工作区路径。');
    const result = await this.sessions.execInSession(session.task.id, command.slice(0, 6000), clampNumber(argNumber(args, 'timeout_ms', 30000), 1000, 120000));
    return success(JSON.stringify({ session_id: session.task.id, exit_code: result.exitCode,
      stdout: result.stdout.slice(0, 8000), stderr: result.stderr.slice(0, 3000), timed_out: result.timedOut }));
  }

  private async selectHost(args: ToolArguments): Promise<ToolOpResult> {
    const hosts: HostProfile[] = await this.store.loadHosts();
    const host: HostProfile | undefined = this.resolveHost(hosts, args);
    if (host === undefined) return failure('目标主机不存在或名称不唯一。');
    const current = await this.config.load();
    await this.config.setTarget(host.id, current.targetAgentCommand, current.targetWorkspacePath);
    return success(`Jarvis 目标主机已设为 ${host.name}（${host.id}）。`);
  }

  private async selectAgent(args: ToolArguments): Promise<ToolOpResult> {
    const current = await this.config.load();
    const host: HostProfile | undefined = (await this.store.loadHosts()).find((item: HostProfile): boolean => item.id === current.targetHostId);
    const candidates: AgentPreset[] = host?.agents ?? await this.store.loadAgents();
    const agent: AgentPreset | undefined = this.resolveAgent(candidates, args);
    if (agent === undefined) return failure('目标 Agent 不存在或名称不唯一。');
    await this.config.setTarget(current.targetHostId, agent.command, current.targetWorkspacePath);
    return success(`Jarvis 目标 Agent 已设为 ${agent.name}（${agent.command}）。`);
  }

  private async openTerminal(args: ToolArguments, dispatch: boolean): Promise<ToolOpResult> {
    const hosts: HostProfile[] = await this.store.loadHosts();
    const host: HostProfile | undefined = this.resolveHost(hosts, args);
    if (host === undefined) return failure('请用 host_id 或唯一主机名指定远程主机。');
    const path: string = argString(args, 'workspace_path', argString(args, 'path'));
    const workspaceName: string = argString(args, 'workspace_name');
    const directories: ProjectDirectory[] = host.directories.filter((directory: ProjectDirectory): boolean =>
      (path.length === 0 || directory.path === path) && (workspaceName.length === 0 || directory.name === workspaceName));
    if (directories.length !== 1) return failure('工作区路径必须精确匹配该主机上的唯一目录；同名目录请传 workspace_path。');
    const availableAgents: AgentPreset[] = host.agents ?? await this.store.loadAgents();
    const agent: AgentPreset | undefined = this.resolveAgent(availableAgents, args);
    if (agent === undefined) return failure('请精确指定一个存在的 agent_command 或唯一 Agent 名称。');
    const existing: TerminalSessionState | undefined = this.sessions.sessions.find((state: TerminalSessionState): boolean =>
      state.task.host.id === host.id && state.task.directory.path === directories[0].path && state.task.agent.command === agent.command);
    let state: TerminalSessionState;
    if (existing !== undefined && argBoolean(args, 'reuse_existing', true)) {
      state = await this.sessions.restoreTask(existing.task);
    } else {
      state = await this.sessions.openTask(host, directories[0], agent, dispatch ? '' : argString(args, 'initial_command'));
    }
    if (argBoolean(args, 'focus', true)) this.ui.navigate('terminal');
    const prompt: string = argString(args, 'task', argString(args, 'prompt'));
    if (dispatch && prompt.length > 0) await this.sessions.send(state.task.id, `${prompt}\r`);
    return success(`已${existing === undefined ? '打开' : '复用'}会话 ${state.task.id}；主机 ${host.name}；路径 ${directories[0].path}；Agent ${agent.name}。`);
  }

  private async runInWorkspace(args: ToolArguments): Promise<ToolOpResult> {
    const command: string = argString(args, 'text', argString(args, 'command'));
    if (command.trim().length === 0) return failure('请提供要运行的命令。');
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('请指定一个唯一的已连接会话。');
    if (argString(args, 'mode') === 'input') {
      await this.sessions.send(state.task.id, command + (argBoolean(args, 'press_enter', false) ? '\r' : ''));
      return success(`已向 ${state.task.displayName} 发送终端输入。`);
    }
    const result = await this.sessions.execInSession(state.task.id, command,
      clampNumber(argNumber(args, 'timeout_ms', 30000), 1000, 120000));
    return success(JSON.stringify({ exit_code: result.exitCode, stdout: result.stdout.slice(0, 8000),
      stderr: result.stderr.slice(0, 3000), timed_out: result.timedOut }));
  }

  private focusTerminal(args: ToolArguments): ToolOpResult {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    this.sessions.focus(state.task.id);
    this.ui.navigate('terminal');
    return success(`已聚焦 ${state.task.displayName}（${state.task.id}）。`);
  }

  private async closeTerminal(args: ToolArguments): Promise<ToolOpResult> {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    const terminate: boolean = argBoolean(args, 'terminate_remote', false);
    await this.sessions.close(state.task.id, terminate);
    return success(terminate ? '已关闭本地会话并终止远端任务。' : '已关闭本地标签；远端 tmux 任务继续运行。');
  }

  private async reconnectTerminal(args: ToolArguments): Promise<ToolOpResult> {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    await this.sessions.reconnect(state.task.id);
    return success(`${state.task.displayName}：${state.status}`);
  }

  private async renameTerminal(args: ToolArguments): Promise<ToolOpResult> {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    const title: string = argString(args, 'new_name', argString(args, 'title')).trim();
    if (state === undefined || title.length === 0) return failure('请指定唯一会话并提供新标题。');
    await this.sessions.rename(state.task.id, title.slice(0, 80));
    return success(`会话已重命名为 ${title.slice(0, 80)}。`);
  }

  private scrollTerminal(args: ToolArguments): ToolOpResult {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    this.sessions.focus(state.task.id);
    this.ui.navigate('terminal');
    return success(`已切换到 ${state.task.displayName}；终端视图在当前屏幕显示最新输出。`);
  }

  private async confirmTerminal(args: ToolArguments): Promise<ToolOpResult> {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    if (!argBoolean(args, 'approve', false)) {
      await this.sessions.send(state.task.id, '\u001b');
      return success('已向终端发送 Escape 取消当前提示。');
    }
    await this.sessions.send(state.task.id, '\r');
    return success('已向终端发送 Enter 确认。');
  }

  private async sendTerminalText(args: ToolArguments): Promise<ToolOpResult> {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    const text: string = argString(args, 'text');
    if (text.length === 0) return failure('请提供要发送的文本。');
    await this.sessions.send(state.task.id, text.slice(0, 8000) + (argBoolean(args, 'press_enter', false) ? '\r' : ''));
    return success(`已向 ${state.task.displayName} 发送 ${text.length} 个字符。`);
  }

  private async sendTerminalKeys(args: ToolArguments): Promise<ToolOpResult> {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    const raw: Object | undefined = args['keys'];
    if (!Array.isArray(raw)) return failure('keys 必须是字符串数组。');
    const keyValues: Object[] = raw as Object[];
    let sequence: string = '';
    for (const item of keyValues) {
      if (typeof item !== 'string') return failure('keys 数组只能包含字符串。');
      const resolved: string | undefined = terminalKey(String(item));
      if (resolved === undefined) return failure(`不支持的终端按键：${String(item)}`);
      sequence += resolved;
    }
    if (sequence.length === 0) return failure('keys 数组为空。');
    await this.sessions.send(state.task.id, sequence);
    return success(`已向 ${state.task.displayName} 发送按键序列。`);
  }

  private readTerminalScreen(args: ToolArguments): ToolOpResult {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    const lines: number = clampNumber(argNumber(args, 'lines', 30), 1, 120);
    const rows: string[] = [];
    for (const row of state.snapshot.scrollback) rows.push(row.map((cell): string => cell.text).join(''));
    for (const row of state.snapshot.screen) rows.push(row.map((cell): string => cell.text).join(''));
    const content: string = rows.slice(-lines).join('\n').trimEnd();
    return success(content.length === 0 ? '终端屏幕当前为空。' : content);
  }

  private async setViewMode(args: ToolArguments): Promise<ToolOpResult> {
    const tiled: boolean = argBoolean(args, 'tiled', true);
    const settings: AccountSettings = await this.loadSettings();
    settings.tiledMode = tiled;
    await this.sync.updateSettings(settings);
    this.ui.updateLayout(tiled);
    return success(tiled ? '已启用多会话平铺布局。' : '已切换为单会话布局。');
  }

  private async setAutoConfirm(args: ToolArguments): Promise<ToolOpResult> {
    const current: AccountSettings = await this.loadSettings();
    const enabled: boolean = argBoolean(args, 'enabled', current.autoEnterEnabled);
    const delay: number = clampNumber(argNumber(args, 'delay_seconds', current.autoEnterDelaySeconds), 1, 120);
    await autoConfirmEngine.setEnabled(enabled, delay);
    return success(`自动确认${enabled ? '已启用' : '已关闭'}；倒计时 ${delay} 秒。`);
  }

  private async triggerSync(): Promise<ToolOpResult> {
    const snapshot = await this.sync.syncNow();
    return success(snapshot === undefined ? '同步请求已排队，当前离线或未登录。' : '账号数据同步完成。');
  }

  private async getPublicKey(): Promise<ToolOpResult> {
    const key: string | undefined = await this.store.loadSecret(this.store.activeAccountName(), 'ssh.identity.publicKey');
    return key === undefined ? failure('本机还没有 SSH 密钥；请到设置页生成。') : success(key);
  }

  private async addWorkspace(args: ToolArguments): Promise<ToolOpResult> {
    const hosts: HostProfile[] = await this.store.loadHosts();
    const host: HostProfile | undefined = this.resolveHost(hosts, args);
    const path: string = argString(args, 'path').trim();
    if (host === undefined || path.length === 0) return failure('请指定主机和远程工作区绝对路径。');
    if (host.directories.some((directory: ProjectDirectory): boolean => directory.path === path)) return failure('该工作区路径已存在。');
    const directory: ProjectDirectory = { id: newId(), name: argString(args, 'name', lastSegment(path)), path, icon: '📁' };
    host.directories = [...host.directories, directory];
    await this.store.saveHosts(hosts);
    await this.sync.markHostDirty(host.id);
    await this.sync.markWorkspaceDirty(host.id);
    this.ui.hostsChanged(hosts);
    return success(`已为 ${host.name} 添加工作区 ${directory.name}。`);
  }

  private async deleteWorkspace(args: ToolArguments): Promise<ToolOpResult> {
    const hosts: HostProfile[] = await this.store.loadHosts();
    const host: HostProfile | undefined = this.resolveHost(hosts, args);
    const path: string = argString(args, 'path');
    if (host === undefined || path.length === 0) return failure('请指定主机和工作区路径。');
    const next: ProjectDirectory[] = host.directories.filter((directory: ProjectDirectory): boolean => directory.path !== path);
    if (next.length === host.directories.length) return failure('该工作区路径不存在。');
    host.directories = next;
    await this.store.saveHosts(hosts);
    await this.sync.markHostDirty(host.id);
    await this.sync.markWorkspaceDirty(host.id);
    this.ui.hostsChanged(hosts);
    return success(`已从 ${host.name} 移除工作区 ${path}。`);
  }

  private async chatWithAgent(args: ToolArguments): Promise<ToolOpResult> {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    const text: string = argString(args, 'text');
    if (state === undefined || text.length === 0) return failure('请指定唯一会话并提供对话内容。');
    await this.sessions.send(state.task.id, `${text.slice(0, 8000)}\r`);
    return success(`已向 ${state.task.agent.name} 发送消息。`);
  }

  private async vibrate(args: ToolArguments): Promise<ToolOpResult> {
    await this.ui.vibrate(clampNumber(argNumber(args, 'duration_ms', 80), 30, 1000));
    return success('已请求设备振动提醒。');
  }

  private navigateScreen(args: ToolArguments): ToolOpResult {
    const requested: string = argString(args, 'screen').trim().toLowerCase();
    const routes: Map<string, string> = new Map<string, string>([
      ['home', 'home'], ['首页', 'home'], ['terminal', 'terminal'], ['工作区', 'terminal'],
      ['manage', 'manage'], ['主机', 'manage'], ['agents', 'agents'], ['agent', 'agents'],
      ['logs', 'logs'], ['日志', 'logs'], ['settings', 'settings'], ['设置', 'settings'], ['jarvis', 'jarvis']
    ]);
    const route: string | undefined = routes.get(requested);
    if (route === undefined) return failure('页面名称不支持。');
    this.ui.navigate(route);
    return success(`已打开${route}页面。`);
  }

  private getTaskStatus(args: ToolArguments): ToolOpResult {
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的工作区任务。');
    const recentRows: string[] = state.snapshot.screen.slice(-clampNumber(argNumber(args, 'lines', 12), 1, 40))
      .map((row): string => row.map((cell): string => cell.text).join('').trimEnd()).filter((line): boolean => line.length > 0);
    const quotas: string[] = state.quotaWindows.map((item): string => `${item.minutes} 分钟窗口剩余 ${item.remainingPercent}%`);
    return success(`${state.task.displayName}；${state.connectionState}；${state.status}` +
      (quotas.length > 0 ? `；${quotas.join('，')}` : '') + `\n${recentRows.join('\n')}`);
  }

  private async manageHost(args: ToolArguments): Promise<ToolOpResult> {
    const action: string = argString(args, 'action', 'list').toLowerCase();
    const hosts: HostProfile[] = await this.store.loadHosts();
    if (action === 'list') return success(JSON.stringify(hosts.map((host): Object => hostSummary(host))));
    if (action === 'select') return await this.selectHost(args);
    if (action === 'probe') {
      const host: HostProfile | undefined = this.resolveHost(hosts, args);
      if (host === undefined) return failure('目标主机不存在或不唯一。');
      const route = await this.routeResolver.resolve(host, true);
      return success(`${route.reachable ? '已连通' : '不可达'}：${route.address}:${route.port}（${route.isLan ? '内网' : '外网'}）`);
    }
    if (action === 'add') {
      const name: string = argString(args, 'name').trim();
      const address: string = argString(args, 'address').trim();
      if (name.length === 0 || address.length === 0) return failure('新主机需要名称和 SSH 地址。');
      const host: HostProfile = newHost(args);
      if (hosts.some((item): boolean => item.id === host.id)) return failure('主机 ID 已存在。');
      hosts.push(host);
      await this.saveHosts(hosts, host.id);
      return success(`已添加主机 ${host.name}。`);
    }
    const host: HostProfile | undefined = this.resolveHost(hosts, args);
    if (host === undefined) return failure('目标主机不存在或名称不唯一。');
    if (action === 'delete') {
      const remaining: HostProfile[] = hosts.filter((item): boolean => item.id !== host.id);
      await this.store.saveHosts(remaining);
      await this.store.removeSecret(this.store.activeAccountName(), `ssh.host.${host.id}.privateKey`);
      await this.store.removeSecret(this.store.activeAccountName(), `ssh.host.${host.id}.privateKeyPassphrase`);
      await this.sync.markHostDeleted(host.id);
      this.ui.hostsChanged(remaining);
      return success(`已删除主机 ${host.name}。`);
    }
    if (action === 'update') {
      applyHostArgs(host, args);
      await this.saveHosts(hosts, host.id);
      return success(`已更新主机 ${host.name}。`);
    }
    if (action === 'move') {
      moveHost(hosts, host.id, argNumber(args, 'to_index', argNumber(args, 'index', 0)));
      await this.store.saveHosts(hosts);
      this.ui.hostsChanged(hosts);
      return success(`已调整主机 ${host.name} 的顺序。`);
    }
    return failure(`不支持的主机操作：${action}`);
  }

  private async saveHosts(hosts: HostProfile[], dirtyHostId: string): Promise<void> {
    await this.store.saveHosts(hosts);
    await this.sync.markHostDirty(dirtyHostId);
    this.ui.hostsChanged(hosts);
  }

  private async manageAgent(args: ToolArguments): Promise<ToolOpResult> {
    const action: string = argString(args, 'action', 'list').toLowerCase();
    const hostId: string = argString(args, 'host_id');
    if (hostId.length > 0) {
      const hosts: HostProfile[] = await this.store.loadHosts();
      const host: HostProfile | undefined = hosts.find((item): boolean => item.id === hostId);
      if (host === undefined) return failure('目标主机不存在。');
      const agents: AgentPreset[] = host.agents ?? await this.store.loadAgents();
      const result: ToolOpResult = this.mutateAgents(action, args, agents, '至少保留一个主机 Agent。');
      if (!result.ok) return result;
      const changed = decodeAgents(result.detail);
      if (changed !== undefined) {
        host.agents = changed;
        await this.store.saveHosts(hosts);
        await this.sync.markHostDirty(host.id);
        this.ui.hostsChanged(hosts);
        return success(`已${action === 'delete' ? '删除' : '保存'}主机 Agent 配置。`);
      }
      return result;
    }
    const agents: AgentPreset[] = await this.store.loadAgents();
    if (action === 'list') return success(JSON.stringify(agents));
    const result: ToolOpResult = this.mutateAgents(action, args, agents, '至少保留一个全局 Agent。');
    if (!result.ok) return result;
    const changed = decodeAgents(result.detail);
    if (changed !== undefined) {
      await this.store.saveAgents(changed);
      await this.sync.markAgentsDirty();
      this.ui.agentsChanged(changed);
      return success(`已保存全局 Agent 配置。`);
    }
    return result;
  }

  private mutateAgents(action: string, args: ToolArguments, agents: AgentPreset[], minimumError: string): ToolOpResult {
    const changed: AgentPreset[] = agents.map((agent): AgentPreset => ({
      id: agent.id, name: agent.name, command: agent.command, icon: agent.icon
    }));
    const id: string = argString(args, 'agent_id');
    const target: AgentPreset | undefined = changed.find((agent): boolean => agent.id === id ||
      agent.command === argString(args, 'command') || (argString(args, 'name').length > 0 && agent.name === argString(args, 'name')));
    if (action === 'add') {
      const name: string = argString(args, 'name').trim();
      const command: string = argString(args, 'command').trim();
      if (name.length === 0 || command.length === 0) return failure('Agent 需要名称和命令。');
      changed.push({ id: newId(), name, command, icon: argString(args, 'icon', '✳') });
    } else if (action === 'update') {
      if (target === undefined) return failure('目标 Agent 不存在。');
      const index: number = changed.findIndex((item): boolean => item.id === target.id);
      const name: string = argString(args, 'name', target.name).trim();
      const command: string = argString(args, 'command', target.command).trim();
      changed[index] = { id: target.id, name, command, icon: argString(args, 'icon', target.icon) };
    } else if (action === 'delete') {
      if (target === undefined) return failure('目标 Agent 不存在。');
      changed.splice(changed.findIndex((item): boolean => item.id === target.id), 1);
      if (changed.length === 0) return failure(minimumError);
    } else if (action === 'move') {
      if (target === undefined) return failure('目标 Agent 不存在。');
      moveAgent(changed, target.id, argNumber(args, 'to_index', argNumber(args, 'index', 0)));
    } else {
      return failure(`不支持的 Agent 操作：${action}`);
    }
    return success(JSON.stringify(changed));
  }

  private async manageWorkspace(args: ToolArguments): Promise<ToolOpResult> {
    const action: string = argString(args, 'action', 'list').toLowerCase();
    const hosts: HostProfile[] = await this.store.loadHosts();
    const host: HostProfile | undefined = this.resolveHost(hosts, args);
    if (host === undefined) return failure('请指定唯一的主机。');
    if (action === 'list') return success(JSON.stringify(host.directories));
    if (action === 'list_remote') {
      const listing = await this.fileBrowser.list(host, argString(args, 'path', '~'));
      const entries: RemoteEntrySummary[] = listing.entries.map((entry): RemoteEntrySummary => ({
        name: entry.name, path: entry.path, directory: entry.directory, size: entry.size
      }));
      return success(JSON.stringify(entries));
    }
    const path: string = argString(args, 'path', argString(args, 'old_path')).trim();
    if (action === 'add') {
      if (path.length === 0 || !path.startsWith('/')) return failure('工作区路径必须是远端绝对路径。');
      if (host.directories.some((item): boolean => item.path === path)) return failure('工作区路径已存在。');
      host.directories = [...host.directories, { id: newId(), name: argString(args, 'name', lastSegment(path)), path, icon: '📁' }];
    } else if (action === 'update') {
      const index: number = host.directories.findIndex((item): boolean => item.path === path || item.id === argString(args, 'workspace_id'));
      if (index < 0) return failure('目标工作区不存在。');
      const current: ProjectDirectory = host.directories[index];
      host.directories[index] = { id: current.id, name: argString(args, 'name', current.name),
        path: argString(args, 'new_path', current.path), icon: current.icon };
    } else if (action === 'delete') {
      const before: number = host.directories.length;
      host.directories = host.directories.filter((item): boolean => item.path !== path && item.id !== argString(args, 'workspace_id'));
      if (before === host.directories.length) return failure('目标工作区不存在。');
    } else if (action === 'move') {
      const directory: ProjectDirectory | undefined = host.directories.find((item): boolean => item.path === path || item.id === argString(args, 'workspace_id'));
      if (directory === undefined) return failure('目标工作区不存在。');
      moveWorkspace(host.directories, directory.id, argNumber(args, 'to_index', argNumber(args, 'index', 0)));
    } else {
      return failure(`不支持的工作区操作：${action}`);
    }
    await this.store.saveHosts(hosts);
    await this.sync.markHostDirty(host.id);
    if (action === 'move') await this.sync.markWorkspaceOrderDirty(host.id);
    else await this.sync.markWorkspaceDirty(host.id);
    this.ui.hostsChanged(hosts);
    return success(`已完成工作区操作 ${action}。`);
  }

  private async manageRemoteFiles(args: ToolArguments): Promise<ToolOpResult> {
    const action: string = argString(args, 'action', 'list').toLowerCase();
    const host: HostProfile | undefined = this.resolveHost(await this.store.loadHosts(), args);
    if (host === undefined) return failure('请指定一个已配置主机。');
    const remotePath: string = argString(args, 'remote_path', argString(args, 'path', '~'));
    if (action === 'list') {
      const listing = await this.fileBrowser.list(host, remotePath);
      const entries: RemoteEntrySummary[] = listing.entries.map((entry): RemoteEntrySummary => ({ name: entry.name, path: entry.path,
        directory: entry.directory, size: entry.size, modified_at: entry.modifiedAt }));
      return success(JSON.stringify(entries));
    }
    if (action === 'download' || action === 'share') {
      const record = await this.fileTransfer.download(host, remotePath);
      if (action === 'share') await SystemShare.shareRecord(this.ui.context(), record);
      return success(`已下载 ${record.displayName}（${record.sizeBytes} 字节）${action === 'share' ? '并打开系统分享面板' : ''}。`);
    }
    return failure(`不支持的远程文件操作：${action}`);
  }

  private async sendWechatMessage(args: ToolArguments): Promise<ToolOpResult> {
    const text: string = argString(args, 'text').trim();
    if (text.length === 0) return failure('消息文本为空。');
    const friend: string = argString(args, 'friend_name').trim();
    const prefix: string = friend.length > 0 ? `发送给“${friend}”的待发内容：\n` : '';
    await SystemShare.shareText(this.ui.context(), `${prefix}${text}`, '分享给微信或其他应用');
    return success('系统分享面板已打开；请在目标应用中选择联系人并确认发送。');
  }

  private async manageLogs(args: ToolArguments): Promise<ToolOpResult> {
    const action: string = argString(args, 'action', 'list').toLowerCase();
    if (action === 'restore') {
      const sessionId: string = argString(args, 'session_id');
      const logs: OperationLogEntry[] = await this.store.loadOperationLogs(this.store.activeAccountName(), 200);
      const entry: OperationLogEntry | undefined = logs.find((item): boolean => item.sessionId === sessionId || item.id === sessionId);
      if (entry === undefined) return failure('找不到这条历史会话记录。');
      const hosts: HostProfile[] = await this.store.loadHosts();
      const host: HostProfile | undefined = hosts.find((item): boolean => item.id === entry.hostId);
      if (host === undefined) return failure('历史记录对应的主机已不存在。');
      const directory: ProjectDirectory = host.directories.find((item): boolean => item.path === entry.directoryPath) ?? {
        id: entry.directoryId, name: entry.directoryName, path: entry.directoryPath, icon: '📁'
      };
      const knownAgents: AgentPreset[] = host.agents ?? await this.store.loadAgents();
      const agent: AgentPreset = knownAgents.find((item): boolean => item.command === entry.agentCommand) ?? {
        id: entry.agentId, name: entry.agentName, command: entry.agentCommand, icon: entry.agentIcon
      };
      const task: TerminalTask = { id: entry.sessionId, host, directory, agent, displayName: entry.sessionName,
        titleSource: entry.titleSource };
      await this.sessions.restoreTask(task);
      this.ui.navigate('terminal');
      return success(`已从历史记录恢复 ${entry.sessionName}。`);
    }
    if (action !== 'list') return failure(`不支持的日志操作：${action}`);
    const limit: number = clampNumber(argNumber(args, 'limit', 30), 1, 100);
    const logs: OperationLogEntry[] = await this.store.loadOperationLogs(this.store.activeAccountName(), limit);
    const rows: OperationLogSummary[] = logs.map((entry): OperationLogSummary => ({
      id: entry.id, session_id: entry.sessionId, session_name: entry.sessionName,
      host_id: entry.hostId, host_name: entry.hostName, workspace_path: entry.directoryPath,
      agent_command: entry.agentCommand, action: entry.action, created_at: entry.createdAt
    }));
    return success(JSON.stringify(rows));
  }

  private async updateSettings(args: ToolArguments): Promise<ToolOpResult> {
    const settings: AccountSettings = await this.loadSettings();
    const raw: Object | undefined = args['settings'];
    const patch: SettingsPatch = raw !== undefined && typeof raw === 'object' ? raw as SettingsPatch : {} as SettingsPatch;
    settings.syncUrl = patch.sync_url ?? settings.syncUrl;
    settings.offlineMode = patch.offline_mode ?? settings.offlineMode;
    settings.autoEnterEnabled = patch.auto_enter_enabled ?? argBoolean(args, 'auto_confirm', settings.autoEnterEnabled);
    settings.autoEnterDelaySeconds = clampNumber(patch.auto_enter_delay_seconds ??
      argNumber(args, 'auto_confirm_delay_seconds', settings.autoEnterDelaySeconds), 1, 120);
    settings.quotaIntervalSeconds = clampNumber(patch.quota_interval_seconds ?? settings.quotaIntervalSeconds, 10, 3600);
    const layout: string = patch.device_layout_mode ?? argString(args, 'layout_mode');
    if (layout === 'auto' || layout === 'pad' || layout === 'phone') settings.deviceLayoutMode = layout;
    settings.tiledMode = patch.tiled_mode ?? settings.tiledMode;
    settings.jarvisEnabled = patch.jarvis_enabled ?? argBoolean(args, 'jarvis_enabled', settings.jarvisEnabled);
    settings.jarvisWakeWord = patch.jarvis_wake_word ?? settings.jarvisWakeWord;
    settings.jarvisAutoConfirm = patch.jarvis_auto_confirm ?? settings.jarvisAutoConfirm;
    settings.jarvisNotifyFinished = patch.jarvis_notify_finished ?? settings.jarvisNotifyFinished;
    settings.jarvisScoEnabled = patch.jarvis_sco_enabled ?? settings.jarvisScoEnabled;
    settings.jarvisAsrMode = patch.jarvis_asr_mode ?? settings.jarvisAsrMode;
    settings.jarvisTargetHostId = patch.jarvis_target_host_id ?? settings.jarvisTargetHostId;
    settings.jarvisTargetAgentCommand = patch.jarvis_target_agent_command ?? settings.jarvisTargetAgentCommand;
    settings.jarvisModel = patch.jarvis_model ?? settings.jarvisModel;
    settings.jarvisEffort = patch.jarvis_effort ?? settings.jarvisEffort;
    settings.jarvisModelApiEnabled = patch.jarvis_model_api_enabled ?? settings.jarvisModelApiEnabled;
    settings.jarvisModelApiName = patch.jarvis_model_api_name ?? settings.jarvisModelApiName;
    if (patch.jarvis_model_api_url !== undefined) {
      if (normalizeModelEndpoint(patch.jarvis_model_api_url) === undefined) return failure('模型 API URL 必须是有效的 HTTPS 地址。');
      settings.jarvisModelApiUrl = patch.jarvis_model_api_url;
    }
    settings.jarvisWatchSpeakEnabled = patch.jarvis_watch_speak_enabled ?? settings.jarvisWatchSpeakEnabled;
    settings.monitorAlertsEnabled = patch.monitor_alerts_enabled ?? settings.monitorAlertsEnabled;
    settings.meetingContinueInBackground = patch.meeting_continue_in_background ?? settings.meetingContinueInBackground;
    settings.terminalFontSize = clampNumber(patch.terminal_font_size ?? settings.terminalFontSize, 8, 32);
    settings.imeEnterSends = patch.ime_enter_sends ?? settings.imeEnterSends;
    settings.syncIntervalSeconds = clampNumber(patch.sync_interval_seconds ?? settings.syncIntervalSeconds, 5, 3600);
    await this.sync.updateSettings(settings);
    this.ui.updateLayout(settings.tiledMode);
    return success('已保存允许的设置项。模型 API Key 等凭据仍只可在设置页面安全录入。');
  }

  private manageSessionWindow(args: ToolArguments): ToolOpResult {
    const action: string = argString(args, 'action').toLowerCase();
    if (action === 'approve_host_key') return failure('主机指纹必须由系统 SSH 指纹对话框中的用户亲自确认。');
    const state: TerminalSessionState | undefined = this.selectSession(args);
    if (state === undefined) return failure('没有唯一匹配的终端会话。');
    this.sessions.focus(state.task.id);
    this.ui.navigate('terminal');
    return success(`已恢复会话 ${state.task.displayName}。`);
  }

  private async startWatching(sessionId: string): Promise<ToolOpResult> {
    if (this.watcher === undefined) return failure('后台监工控制器尚未初始化。');
    return success(await this.watcher.start(sessionId));
  }

  private stopWatching(sessionId: string): ToolOpResult {
    if (this.watcher === undefined) return failure('后台监工控制器尚未初始化。');
    return success(this.watcher.stop(sessionId));
  }

  private async manageMemory(args: ToolArguments): Promise<ToolOpResult> {
    const action: string = argString(args, 'action', 'search').toLowerCase();
    if (action === 'save') {
      const content: string = argString(args, 'content').trim();
      if (content.length === 0) return failure('请提供需要记住的内容。');
      await this.memory.record(content);
      return success('已将这项偏好或经验保存到当前账号的加密记忆。');
    }
    if (action === 'search') {
      const query: string = argString(args, 'query').trim();
      if (query.length === 0) return failure('请提供检索关键词。');
      const result: string = await this.memory.recall(query);
      return success(result.length === 0 ? '没有找到相关长期记忆。' : result);
    }
    if (action === 'forget') {
      const removed: number = await this.memory.forget(argString(args, 'query', argString(args, 'content')));
      return success(`已移除 ${removed} 条匹配记忆。`);
    }
    if (action === 'stats') {
      const serialized: string | undefined = await this.store.loadSecret(this.store.activeAccountName(), 'jarvis.memory.v1');
      let count: number = 0;
      try { count = serialized === undefined ? 0 : (JSON.parse(serialized) as StoredMemoryCount).entries?.length ?? 0; } catch (_) {}
      return success(`当前账号保存了 ${count} 条长期记忆。`);
    }
    return failure(`不支持的记忆操作：${action}`);
  }

  private async webSearch(args: ToolArguments): Promise<ToolOpResult> {
    const query: string = argString(args, 'query').trim().slice(0, 240);
    if (query.length === 0) return failure('检索关键词不能为空。');
    const url: string = `https://html.duckduckgo.com/html/?q=${encodeURIComponent(query)}`;
    const html: string = await fetchHttpsText(url, 12000);
    const results: string = cleanHtml(html).slice(0, 1400);
    return results.length === 0 ? failure('网页搜索没有返回可读结果。') : success(results);
  }

  private async webFetch(args: ToolArguments): Promise<ToolOpResult> {
    const url: string = argString(args, 'url').trim();
    if (!isPublicHttpsUrl(url)) return failure('网页地址必须是公网 HTTPS 地址。');
    const html: string = await fetchHttpsText(url, 15000);
    const text: string = cleanHtml(html);
    const query: string = argString(args, 'query').toLowerCase();
    const paragraphs: string[] = text.split(/\n+/).map((item): string => item.trim()).filter((item): boolean => item.length > 60);
    let relevant: string[] = paragraphs;
    if (query.length > 0) {
      const terms: string[] = query.match(/[a-z0-9]{2,}|[\u4e00-\u9fff]{2,}/g) ?? [];
      const scored: ScoredParagraph[] = paragraphs.map((item): ScoredParagraph => ({
        text: item,
        score: terms.reduce((score: number, term: string): number => score + (item.toLowerCase().includes(term) ? 1 : 0), 0)
      })).filter((item): boolean => item.score > 0);
      scored.sort((left, right): number => right.score - left.score);
      relevant = scored.slice(0, 4).map((item): string => item.text);
    }
    return success((relevant.join('\n\n') || text).slice(0, 1500));
  }

  private selectSession(args: ToolArguments): TerminalSessionState | undefined {
    const sessions: TerminalSessionState[] = this.sessions.sessions;
    const prefix: string = argString(args, 'session_id', argString(args, 'id')).toLowerCase();
    const index: number = argNumber(args, 'session_index', -1);
    let matches: TerminalSessionState[] = sessions;
    if (prefix.length > 0) matches = matches.filter((state): boolean => state.task.id.toLowerCase().startsWith(prefix));
    if (index >= 0) return sessions[index];
    const host: string = argString(args, 'host_name', argString(args, 'host')).toLowerCase();
    const path: string = argString(args, 'workspace_path', argString(args, 'path'));
    const workspace: string = argString(args, 'workspace_name', argString(args, 'workspace')).toLowerCase();
    const agent: string = argString(args, 'agent_name', argString(args, 'agent')).toLowerCase();
    const query: string = argString(args, 'query', argString(args, 'target')).toLowerCase();
    if (host.length > 0) matches = matches.filter((state): boolean => state.task.host.id.toLowerCase() === host || state.task.host.name.toLowerCase() === host);
    if (path.length > 0) matches = matches.filter((state): boolean => state.task.directory.path === path);
    if (workspace.length > 0) matches = matches.filter((state): boolean => state.task.directory.name.toLowerCase() === workspace);
    if (agent.length > 0) matches = matches.filter((state): boolean => state.task.agent.name.toLowerCase() === agent || state.task.agent.command.toLowerCase() === agent);
    if (query.length > 0) matches = matches.filter((state): boolean => state.task.displayName.toLowerCase().includes(query) ||
      state.task.host.name.toLowerCase().includes(query) || state.task.directory.path.toLowerCase().includes(query));
    if (matches.length === 1) return matches[0];
    if (prefix.length === 0 && host.length === 0 && path.length === 0 && workspace.length === 0 && agent.length === 0 && query.length === 0) {
      return sessions.find((state): boolean => state.task.id === this.sessions.activeSessionId);
    }
    return undefined;
  }

  private resolveHost(hosts: HostProfile[], args: ToolArguments): HostProfile | undefined {
    const id: string = argString(args, 'host_id');
    const name: string = argString(args, 'host_name', argString(args, 'host')).toLowerCase();
    if (id.length > 0) return hosts.find((host): boolean => host.id === id);
    if (name.length === 0) return undefined;
    const matches: HostProfile[] = hosts.filter((host): boolean => host.name.toLowerCase() === name || host.id.toLowerCase() === name);
    return matches.length === 1 ? matches[0] : undefined;
  }

  private resolveAgent(agents: AgentPreset[], args: ToolArguments): AgentPreset | undefined {
    const id: string = argString(args, 'agent_id');
    const command: string = argString(args, 'agent_command', argString(args, 'command'));
    const name: string = argString(args, 'agent_name', argString(args, 'name')).toLowerCase();
    if (id.length > 0) return agents.find((agent): boolean => agent.id === id);
    if (command.length > 0) return agents.find((agent): boolean => agent.command === command);
    if (name.length === 0) return undefined;
    const matches: AgentPreset[] = agents.filter((agent): boolean => agent.name.toLowerCase() === name);
    return matches.length === 1 ? matches[0] : undefined;
  }

  private async loadSettings(): Promise<AccountSettings> {
    const account: string = this.store.activeAccountName();
    return await this.store.loadAccountSettings(account);
  }
}

interface StoredMemoryCount { entries?: Object[]; }
interface ScoredParagraph { text: string; score: number; }

function success(detail: string): ToolOpResult {
  return { ok: true, detail, voiceSummary: detail.slice(0, 360), expectsFollowUp: true };
}

function failure(detail: string): ToolOpResult {
  return { ok: false, detail, voiceSummary: detail.slice(0, 360), expectsFollowUp: false };
}

function unsupported(detail: string): ToolOpResult {
  return { ok: false, detail, voiceSummary: detail, expectsFollowUp: false };
}

function argString(args: ToolArguments, key: string, fallback: string = ''): string {
  const value: Object | undefined = args[key];
  return typeof value === 'string' ? value : fallback;
}

function argNumber(args: ToolArguments, key: string, fallback: number): number {
  const value: Object | undefined = args[key];
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string') {
    const parsed: number = Number(value);
    if (Number.isFinite(parsed)) return parsed;
  }
  return fallback;
}

function argBoolean(args: ToolArguments, key: string, fallback: boolean): boolean {
  const value: Object | undefined = args[key];
  return typeof value === 'boolean' ? value : fallback;
}

function newId(): string {
  return util.generateRandomUUID();
}

function lastSegment(path: string): string {
  const parts: string[] = path.split('/').filter((item: string): boolean => item.length > 0);
  return parts.length > 0 ? parts[parts.length - 1] : path;
}

function newHost(args: ToolArguments): HostProfile {
  const address: string = argString(args, 'address').trim();
  const port: number = clampNumber(argNumber(args, 'port', 22), 1, 65535);
  const host: HostProfile = {
    id: argString(args, 'host_id', newId()),
    name: argString(args, 'name').trim(),
    address,
    port,
    username: argString(args, 'username').trim(),
    icon: argString(args, 'icon', '🖥'),
    directories: [],
    syncFingerprint: '', syncId: '', lanAddress: argString(args, 'lan_address'),
    externalAddress: argString(args, 'external_address', address), legacyAddress: '', lanPort: argNumber(args, 'lan_port', 22),
    externalPort: argNumber(args, 'external_port', port)
  };
  const password: string = argString(args, 'password');
  if (password.length > 0) host.password = password;
  return host;
}

function applyHostArgs(host: HostProfile, args: ToolArguments): void {
  host.name = argString(args, 'name', host.name).trim();
  host.address = argString(args, 'address', host.address).trim();
  host.port = clampNumber(argNumber(args, 'port', host.port), 1, 65535);
  host.username = argString(args, 'username', host.username).trim();
  host.icon = argString(args, 'icon', host.icon);
  host.lanAddress = argString(args, 'lan_address', host.lanAddress);
  host.externalAddress = argString(args, 'external_address', host.externalAddress);
  host.lanPort = clampNumber(argNumber(args, 'lan_port', host.lanPort), 0, 65535);
  host.externalPort = clampNumber(argNumber(args, 'external_port', host.externalPort), 0, 65535);
  const password: string = argString(args, 'password');
  if (password.length > 0) host.password = password;
}

function hostSummary(host: HostProfile): HostSummary {
  return { id: host.id, name: host.name, address: host.address, port: host.port, username: host.username,
    icon: host.icon, workspaces: host.directories.length, agent_count: host.agents?.length ?? 0 };
}

function moveHost(hosts: HostProfile[], id: string, to: number): void {
  const index: number = hosts.findIndex((host): boolean => host.id === id);
  if (index < 0) return;
  const target: number = clampNumber(to, 0, Math.max(0, hosts.length - 1));
  const removed: HostProfile[] = hosts.splice(index, 1);
  hosts.splice(target, 0, removed[0]);
}

function moveAgent(agents: AgentPreset[], id: string, to: number): void {
  const index: number = agents.findIndex((agent): boolean => agent.id === id);
  if (index < 0) return;
  const removed: AgentPreset[] = agents.splice(index, 1);
  agents.splice(clampNumber(to, 0, Math.max(0, agents.length)), 0, removed[0]);
}

function moveWorkspace(items: ProjectDirectory[], id: string, to: number): void {
  const index: number = items.findIndex((item): boolean => item.id === id);
  if (index < 0) return;
  const removed: ProjectDirectory[] = items.splice(index, 1);
  items.splice(clampNumber(to, 0, Math.max(0, items.length)), 0, removed[0]);
}

function decodeAgents(detail: string): AgentPreset[] | undefined {
  try {
    const value = JSON.parse(detail) as AgentPreset[];
    return Array.isArray(value) ? value : undefined;
  } catch (_) { return undefined; }
}

function clampNumber(value: number, minimum: number, maximum: number): number {
  return Math.min(Math.max(Math.floor(value), minimum), maximum);
}

function terminalKey(raw: string): string | undefined {
  const value: string = raw.trim().toLowerCase();
  const keys: Map<string, string> = new Map<string, string>([
    ['enter', '\r'], ['return', '\r'], ['tab', '\t'], ['escape', '\u001b'], ['esc', '\u001b'],
    ['backspace', '\u007f'], ['delete', '\u001b[3~'], ['up', '\u001b[A'], ['down', '\u001b[B'],
    ['left', '\u001b[D'], ['right', '\u001b[C'], ['home', '\u001b[H'], ['end', '\u001b[F'],
    ['pageup', '\u001b[5~'], ['pagedown', '\u001b[6~'], ['ctrl+c', '\u0003'], ['ctrl+d', '\u0004'],
    ['ctrl+z', '\u001a'], ['ctrl+l', '\u000c']
  ]);
  const known: string | undefined = keys.get(value);
  if (known !== undefined) return known;
  if (value.length === 1) return raw;
  return undefined;
}

async function fetchHttpsText(url: string, timeoutMs: number): Promise<string> {
  const request: http.HttpRequest = http.createHttp();
  try {
    const response: http.HttpResponse = await request.request(url, {
      method: http.RequestMethod.GET,
      header: { Accept: 'text/html,application/xhtml+xml', 'User-Agent': 'RemoteDevTerminal-Harmony/1.0' },
      connectTimeout: timeoutMs, readTimeout: timeoutMs, usingCache: false, maxRedirects: 0, reuseConnections: false
    });
    if (Number(response.responseCode) < 200 || Number(response.responseCode) >= 300) {
      throw new Error(`HTTP ${response.responseCode}`);
    }
    const result: string | Object | ArrayBuffer = response.result;
    if (typeof result === 'string') return result.slice(0, 230000);
    if (result instanceof ArrayBuffer) return util.TextDecoder.create('utf-8').decodeWithStream(new Uint8Array(result)).slice(0, 230000);
    return JSON.stringify(result).slice(0, 230000);
  } finally { request.destroy(); }
}

function cleanHtml(html: string): string {
  return decodeEntities(html.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, ' ')
    .replace(/<noscript\b[^>]*>[\s\S]*?<\/noscript>/gi, ' ')
    .replace(/<[^>]+>/g, ' ').replace(/[\t\r ]+/g, ' ').replace(/\n\s+/g, '\n').trim());
}

function decodeEntities(text: string): string {
  return text.replace(/&nbsp;/gi, ' ').replace(/&amp;/gi, '&').replace(/&quot;/gi, '"')
    .replace(/&#39;|&apos;/gi, "'").replace(/&lt;/gi, '<').replace(/&gt;/gi, '>');
}

function isPublicHttpsUrl(url: string): boolean {
  const match: RegExpMatchArray | null = url.match(/^https:\/\/([^/?#:@\s]+)(?::([0-9]{1,5}))?(?:\/[^#]*)?$/i);
  if (match === null) return false;
  const host: string = match[1].toLowerCase();
  if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) return false;
  if (/^(10\.|127\.|169\.254\.|192\.168\.)/.test(host)) return false;
  const private172: RegExpMatchArray | null = host.match(/^172\.([0-9]{1,3})\./);
  if (private172 !== null && Number(private172[1]) >= 16 && Number(private172[1]) <= 31) return false;
  const port: number = match[2] === undefined ? 443 : Number(match[2]);
  return port === 443;
}
