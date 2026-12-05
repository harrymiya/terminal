import common from '@ohos.app.ability.common';
import vibrator from '@ohos.vibrator';
import { AccountSettings, AgentPreset, HostProfile, ProjectDirectory, defaultAccountSettings } from '../model/Models';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { remoteAutoConfirmManager, sessionCoordinator, syncAndRestoreSharedSessions } from '../session/SessionCoordinatorRuntime';
import { LayoutOverride, resolveWorkspaceLayout, returnRouteAfterSettings } from '../session/SessionPolicy';
import { PadPaneLayout, nextPadPaneLayout } from '../session/PadPaneLayout';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { HostKeyChallenge } from '../ssh/SshNative';
import { HomePage, HomePageCallbacks } from './HomePage';
import { AppSidebar, AppSidebarCallbacks } from '../components/AppSidebar';
import { WorkspacePage } from './WorkspacePage';
import { WorkspacePageCallbacks } from '../components/WorkspaceCallbacks';
import { ManagePage, ManagePageCallbacks } from './ManagePage';
import { AgentsPage, AgentsPageCallbacks } from './AgentsPage';
import { OperationLogsPage, OperationLogsPageCallbacks } from './OperationLogsPage';
import { SettingsPage, SettingsPageCallbacks } from './SettingsPage';
import { AutoConfirmAdapter, autoConfirmEngine } from '../settings/AutoConfirmEngine';
import { quotaReader } from '../settings/QuotaReader';
import { JarvisCoordinator } from '../jarvis/JarvisCoordinator';
import { JarvisConfig } from '../jarvis/JarvisConfig';
import { ModelClient } from '../jarvis/ModelClient';
import { RemoteCliModel } from '../jarvis/RemoteCliModel';
import { MemoryManager } from '../jarvis/MemoryManager';
import { JarvisToolRegistry } from '../jarvis/mcp/JarvisToolRegistry';
import { HarmonyJarvisToolAdapter, JarvisAppToolUi } from '../jarvis/mcp/HarmonyJarvisToolAdapter';
import { ToolArguments } from '../jarvis/mcp/McpTool';
import { JarvisPanel } from '../jarvis/ui/JarvisPanel';
import { AudioTaskService } from '../jarvis/AudioTaskService';
import { SherpaModelManager } from '../jarvis/SherpaModelManager';
import { VoicePerceptor, VoicePerceptorConfig, VoicePerceptorListenerAdapter } from '../jarvis/VoicePerceptor';
import { JarvisRuntimeConfig } from '../jarvis/JarvisConfig';
import { requestMicrophonePermission } from '../jarvis/AudioTaskService';
import { SpeakerGuard } from '../jarvis/SpeakerGuard';
import { VoiceSynthesizer } from '../jarvis/VoiceSynthesizer';
import { MeetingStore } from '../jarvis/meeting/MeetingStore';
import { MeetingRecorder } from '../jarvis/meeting/MeetingRecorder';
import { WatchController } from '../jarvis/watcher/WatchController';
import { MeetingPage } from './MeetingPage';
import { AudioLifecycleRegistry } from '../jarvis/AudioLifecycleRegistry';

interface AppRouteItem {
  id: string;
  title: string;
}

const APP_ROUTES: AppRouteItem[] = [
  { id: 'home', title: '首页' },
  { id: 'terminal', title: '工作区' },
  { id: 'manage', title: '主机' },
  { id: 'agents', title: 'Agents' },
  { id: 'logs', title: '日志' },
  { id: 'settings', title: '设置' },
  { id: 'jarvis', title: 'Jarvis' },
  { id: 'meetings', title: '会议' },
  { id: 'login', title: '同步登录' }
];

class HarmonyAutoConfirmAdapter implements AutoConfirmAdapter {
  async loadSettings(): Promise<AccountSettings> { return await localStore.loadAccountSettings(localStore.activeAccountName()); }
  async saveSettings(settings: AccountSettings): Promise<void> {
    await syncCoordinator.updateSettings(settings);
    await remoteAutoConfirmManager.updateSettings(settings);
  }
  async sendInput(sessionId: string, text: string): Promise<void> { await sessionCoordinator.send(sessionId, text); }
  taskName(sessionId: string): string {
    return sessionCoordinator.sessions.find((item): boolean => item.task.id === sessionId)?.task.displayName ?? sessionId;
  }
  onPending(sessionId: string, deadline: number, signature: string, remainingSeconds: number): void {
    const state: TerminalSessionState | undefined = sessionCoordinator.sessions.find((item): boolean => item.task.id === sessionId);
    if (state === undefined) return;
    state.autoConfirmDeadline = deadline;
    state.autoConfirmPrompt = signature;
    state.autoConfirmRemainingSeconds = remainingSeconds;
    state.notifyChanged();
  }
  onCancelled(sessionId: string): void {
    const state: TerminalSessionState | undefined = sessionCoordinator.sessions.find((item): boolean => item.task.id === sessionId);
    if (state === undefined) return;
    state.autoConfirmDeadline = 0;
    state.autoConfirmPrompt = '';
    state.autoConfirmRemainingSeconds = 0;
    state.notifyChanged();
  }
  onTriggered(sessionId: string, _signature: string): void {
    const state: TerminalSessionState | undefined = sessionCoordinator.sessions.find((item): boolean => item.task.id === sessionId);
    if (state !== undefined) {
      state.status = '已自动发送默认确认';
      state.notifyChanged();
    }
  }
}

@Entry
@Component
struct Index {
  @State private currentRoute: string = 'home';
  @State private hosts: HostProfile[] = [];
  @State private agents: AgentPreset[] = [];
  @State private selectedHostId: string = '';
  @State private selectedAgentId: string = '';
  @State private sessions: TerminalSessionState[] = [];
  @State private activeSessionId: string = '';
  @State private layoutMode: LayoutOverride = 'auto';
  @State private tiledMode: boolean = true;
  @State private padPaneLayout: PadPaneLayout = 'grid';
  @State private maximizedSessionId: string = '';
  @State private activeCount: number = 0;
  @State private quotaRefreshVersion: number = 0;
  @State private jarvisCoordinator: JarvisCoordinator | undefined = undefined;
  @State private jarvisListening: boolean = false;
  @State private jarvisListeningBusy: boolean = false;
  @State private jarvisListeningStatus: string = '未持续监听';
  private jarvisUiPort: IndexJarvisUiPort | undefined = undefined;
  @State private widthVp: number = 0;
  @State private heightVp: number = 0;
  @State private preferencesLoaded: boolean = false;
  @State private routeInitialized: boolean = false;
  private quotaIntervalSeconds: number = 60;
  private unsubscribe: (() => void) | undefined = undefined;
  private quotaTimer: number = -1;
  private readonly homeCallbacks: HomePageCallbacks = new HomePageCallbacks();
  private readonly sidebarCallbacks: AppSidebarCallbacks = new AppSidebarCallbacks();
  private readonly workspaceCallbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();
  private readonly manageCallbacks: ManagePageCallbacks = new ManagePageCallbacks();
  private readonly agentsCallbacks: AgentsPageCallbacks = new AgentsPageCallbacks();
  private readonly logsCallbacks: OperationLogsPageCallbacks = new OperationLogsPageCallbacks();
  private readonly settingsCallbacks: SettingsPageCallbacks = new SettingsPageCallbacks();
  private audioTaskService: AudioTaskService | undefined = undefined;
  private sherpaModelManager: SherpaModelManager | undefined = undefined;
  private voicePerceptor: VoicePerceptor | undefined = undefined;
  private voiceSynthesizer: VoiceSynthesizer | undefined = undefined;
  private meetingStore: MeetingStore | undefined = undefined;
  private meetingRecorder: MeetingRecorder | undefined = undefined;
  private watchController: WatchController | undefined = undefined;

  aboutToAppear(): void {
    this.unsubscribe = sessionCoordinator.subscribe((sessions: TerminalSessionState[], activeId: string): void => {
      this.sessions = sessions.slice();
      this.activeSessionId = activeId;
      this.activeCount = sessions.length;
      if (this.maximizedSessionId.length > 0 &&
        !sessions.some((session: TerminalSessionState): boolean => session.task.id === this.maximizedSessionId)) {
        this.maximizedSessionId = '';
      }
    });
    this.configureAutoConfirm();
    this.quotaTimer = setInterval((): void => { void this.pollQuotas(); }, 10000);
    sessionCoordinator.setHostKeyApprovalHandler((challenge: HostKeyChallenge): Promise<boolean> =>
      this.confirmHostKey(challenge));
    this.homeCallbacks.onOpenWorkspace = (): void => { this.navigate('terminal'); };
    this.homeCallbacks.onManageHosts = (): void => { this.navigate('manage'); };
    this.homeCallbacks.onOpenAgents = (): void => { this.navigate('agents'); };
    this.homeCallbacks.onOpenLogs = (): void => { this.navigate('logs'); };
    this.homeCallbacks.onOpenSettings = (): void => { this.navigate('settings'); };
    this.homeCallbacks.onToggleJarvis = (enabled: boolean): void => { void this.setJarvisListening(enabled); };
    this.homeCallbacks.onSelectHost = (hostId: string): void => { this.selectHost(hostId); };
    this.homeCallbacks.onSelectAgent = (agentId: string): void => { this.selectedAgentId = agentId; };
    this.homeCallbacks.onOpenSession = (sessionId: string): void => {
      this.selectWorkspaceSession(sessionId);
    };
    this.homeCallbacks.onAddDirectory = (_hostId: string): void => { this.navigate('manage'); };
    this.sidebarCallbacks.onRouteSelected = (route: string): void => {
      if (route === 'jarvis') void this.setJarvisListening(!this.jarvisListening);
      else this.navigate(route);
    };
    this.sidebarCallbacks.onToggleJarvis = (enabled: boolean): void => { void this.setJarvisListening(enabled); };
    this.sidebarCallbacks.onHostSelected = (hostId: string): void => { this.selectHost(hostId); };
    this.sidebarCallbacks.onAgentSelected = (agentId: string): void => { this.selectedAgentId = agentId; };
    this.sidebarCallbacks.onSessionSelected = (sessionId: string): void => {
      this.selectWorkspaceSession(sessionId);
    };
    this.sidebarCallbacks.onOpenTask = (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset): void => {
      void this.openTask(host, directory, agent);
    };
    this.homeCallbacks.onOpenTask = (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset): void => {
      this.openTask(host, directory, agent);
    };
    this.workspaceCallbacks.onNavigateHome = (): void => { this.navigate('home'); };
    this.workspaceCallbacks.onRefreshSessions = async (): Promise<void> => {
      await syncAndRestoreSharedSessions();
    };
    this.workspaceCallbacks.onCyclePaneLayout = (): void => {
      this.padPaneLayout = nextPadPaneLayout(this.padPaneLayout);
    };
    this.workspaceCallbacks.onToggleMaximize = (sessionId: string): void => this.toggleMaximizedSession(sessionId);
    this.manageCallbacks.onHostsChanged = (hosts: HostProfile[]): void => {
      this.hosts = hosts.slice();
      this.ensureHomeSelection();
    };
    this.manageCallbacks.onAgentsChanged = (agents: AgentPreset[]): void => {
      this.agents = agents.slice();
      this.ensureHomeSelection();
    };
    this.manageCallbacks.onOpenTask = (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset): void => {
      void this.openTask(host, directory, agent);
    };
    this.manageCallbacks.onHostKeyApproval = (challenge: HostKeyChallenge): Promise<boolean> =>
      this.confirmHostKey(challenge);
    this.agentsCallbacks.onAgentsChanged = (agents: AgentPreset[]): void => {
      this.agents = agents.slice();
      this.ensureHomeSelection();
    };
    this.agentsCallbacks.onHostsChanged = (hosts: HostProfile[]): void => {
      this.hosts = hosts.slice();
      this.ensureHomeSelection();
    };
    this.logsCallbacks.onBack = (): void => { this.navigate(returnRouteAfterSettings(this.effectiveLayout())); };
    this.logsCallbacks.onOpenTerminal = (): void => { this.navigate('terminal'); };
    this.settingsCallbacks.onBack = (): void => { this.navigate(returnRouteAfterSettings(this.effectiveLayout())); };
    this.settingsCallbacks.onLayoutModeChanged = (mode: string): void => {
      this.layoutMode = mode === 'pad' || mode === 'phone' ? mode as LayoutOverride : 'auto';
    };
    this.settingsCallbacks.onQuotaIntervalChanged = (seconds: number): void => { this.quotaIntervalSeconds = seconds; };
    this.initializeJarvis();
    void this.loadSavedData();
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    if (this.quotaTimer >= 0) clearInterval(this.quotaTimer);
    this.quotaTimer = -1;
  }

  build() {
    Row({ space: 0 }) {
      if (this.effectiveLayout() === 'pad') {
        AppSidebar({
          currentRoute: this.currentRoute,
          accountName: localStore.activeAccountName(),
          hosts: this.hosts,
          agents: this.agents,
          sessions: this.sessions,
          selectedHostId: this.selectedHostId,
          selectedAgentId: this.selectedAgentId,
          activeSessionId: this.activeSessionId,
          jarvisListening: this.jarvisListening,
          jarvisListeningBusy: this.jarvisListeningBusy,
          quotaRefreshVersion: this.quotaRefreshVersion,
          callbacks: this.sidebarCallbacks
        });
      }
      Column({ space: 0 }) {
        if (this.effectiveLayout() === 'phone' && this.currentRoute !== 'home' &&
          this.currentRoute !== 'terminal' && this.currentRoute !== 'settings') {
          this.mobileBackBar();
        }
        this.pageContent();
      }
      .layoutWeight(1)
      .height('100%');
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020')
    .onAreaChange((_oldArea: Area, newArea: Area): void => this.updateWindowArea(newArea));
  }

  @Builder
  private pageContent() {
    if (this.currentRoute === 'home') {
      HomePage({
        hosts: this.hosts,
        agents: this.agents,
        sessions: this.sessions,
        jarvisListening: this.jarvisListening,
        jarvisListeningBusy: this.jarvisListeningBusy,
        jarvisListeningStatus: this.jarvisListeningStatus,
        selectedHostId: this.selectedHostId,
        selectedAgentId: this.selectedAgentId,
        showCompactActions: this.effectiveLayout() === 'phone',
        callbacks: this.homeCallbacks,
        quotaRefreshVersion: this.quotaRefreshVersion
      }).layoutWeight(1);
    } else if (this.currentRoute === 'terminal') {
      WorkspacePage({
        coordinator: sessionCoordinator,
        layout: this.effectiveLayout(),
        padPaneLayout: this.padPaneLayout,
        maximizedSessionId: this.maximizedSessionId,
        sessions: this.sessions,
        activeSessionId: this.activeSessionId,
        callbacks: this.workspaceCallbacks,
        quotaRefreshVersion: this.quotaRefreshVersion
      }).layoutWeight(1);
    } else if (this.currentRoute === 'manage') {
      ManagePage({ hosts: this.hosts, agents: this.agents, callbacks: this.manageCallbacks }).layoutWeight(1);
    } else if (this.currentRoute === 'agents') {
      AgentsPage({ agents: this.agents, callbacks: this.agentsCallbacks }).layoutWeight(1);
    } else if (this.currentRoute === 'logs') {
      OperationLogsPage({ hosts: this.hosts, agents: this.agents, coordinator: sessionCoordinator,
        callbacks: this.logsCallbacks }).layoutWeight(1);
    } else if (this.currentRoute === 'settings') {
      SettingsPage({ hosts: this.hosts, agents: this.agents, callbacks: this.settingsCallbacks,
        returnToTerminal: this.effectiveLayout() === 'pad' }).layoutWeight(1);
    } else if (this.currentRoute === 'jarvis' && this.jarvisCoordinator !== undefined) {
      JarvisPanel({ context: getContext(this) as common.UIAbilityContext, coordinator: this.jarvisCoordinator,
        perceptor: this.voicePerceptor as VoicePerceptor, modelManager: this.sherpaModelManager as SherpaModelManager,
        synthesizer: this.voiceSynthesizer as VoiceSynthesizer, meetingRecorder: this.meetingRecorder as MeetingRecorder,
        watcher: this.watchController as WatchController,
        listening: this.jarvisListening, listeningBusy: this.jarvisListeningBusy,
        onToggleListening: (enabled: boolean): void => { void this.setJarvisListening(enabled); },
        hosts: this.hosts, agents: this.agents, sessions: this.sessions }).layoutWeight(1);
    } else if (this.currentRoute === 'meetings' && this.jarvisCoordinator !== undefined) {
      MeetingPage({ context: getContext(this) as common.UIAbilityContext, coordinator: this.jarvisCoordinator,
        store: this.meetingStore as MeetingStore, recorder: this.meetingRecorder as MeetingRecorder,
        perceptor: this.voicePerceptor as VoicePerceptor, modelManager: this.sherpaModelManager as SherpaModelManager }).layoutWeight(1);
    } else {
      this.placeholderPage();
    }
  }

  @Builder
  private mobileBackBar() {
    Row() {
      Button('‹  首页')
        .fontSize(14)
        .fontColor('#D8E1EF')
        .height(40)
        .backgroundColor('#172236')
        .onClick((): void => this.navigate('home'));
      Blank();
    }
    .padding({ left: 12, right: 12, top: 5, bottom: 5 })
    .width('100%')
    .backgroundColor('#101827');
  }

  private effectiveLayout(): 'phone' | 'pad' {
    const smallestWidth: number = Math.min(this.widthVp, this.heightVp);
    return resolveWorkspaceLayout(this.layoutMode, this.widthVp, smallestWidth);
  }

  private navigate(route: string): void {
    this.currentRoute = route;
    this.jarvisUiPort?.setCurrentRoute(route);
  }

  private updateWindowArea(area: Area): void {
    this.widthVp = parseDimension(area.width);
    this.heightVp = parseDimension(area.height);
    this.initializeDefaultRoute();
  }

  private async loadSavedData(): Promise<void> {
    try {
      this.hosts = await localStore.loadHosts();
      this.agents = await localStore.loadAgents();
      this.ensureHomeSelection();
      const account: string = localStore.activeAccountName();
      const settings = await localStore.loadAccountSettings(account);
      const mode: string = settings.deviceLayoutMode;
      this.quotaIntervalSeconds = settings.quotaIntervalSeconds;
      this.layoutMode = mode === 'pad' || mode === 'phone' ? mode : 'auto';
      this.tiledMode = settings.tiledMode;
      this.preferencesLoaded = true;
      this.initializeDefaultRoute();
    } catch (error) {
      console.error(`Could not load Harmony home data: ${errorText(error)}`);
      const fallback = defaultAccountSettings();
      this.layoutMode = fallback.deviceLayoutMode as LayoutOverride;
      this.preferencesLoaded = true;
      this.initializeDefaultRoute();
    }
  }

  private initializeDefaultRoute(): void {
    if (this.routeInitialized || !this.preferencesLoaded || this.widthVp <= 0 || this.heightVp <= 0) return;
    this.routeInitialized = true;
    this.navigate(this.effectiveLayout() === 'pad' ? 'terminal' : 'home');
  }

  private ensureHomeSelection(): void {
    if (this.hosts.length === 0) {
      this.selectedHostId = '';
      this.selectedAgentId = this.agents[0]?.id ?? '';
      return;
    }
    let host: HostProfile | undefined = this.hosts.find((item: HostProfile): boolean => item.id === this.selectedHostId);
    if (host === undefined) {
      host = this.hosts[0];
      this.selectedHostId = host.id;
    }
    const hostAgents: AgentPreset[] = host.agents !== undefined && host.agents.length > 0 ? host.agents : this.agents;
    const selected: AgentPreset | undefined = hostAgents.find((agent: AgentPreset): boolean => agent.id === this.selectedAgentId) ??
      hostAgents.find((agent: AgentPreset): boolean => agent.id === host!.selectedAgent || agent.command === host!.selectedAgentCommand) ??
      hostAgents[0];
    this.selectedAgentId = selected?.id ?? '';
  }

  private selectHost(hostId: string): void {
    this.selectedHostId = hostId;
    this.selectedAgentId = '';
    this.ensureHomeSelection();
  }

  private selectWorkspaceSession(sessionId: string): void {
    sessionCoordinator.focus(sessionId);
    if (this.maximizedSessionId.length > 0) this.maximizedSessionId = sessionId;
    this.navigate('terminal');
  }

  private toggleMaximizedSession(sessionId: string): void {
    if (sessionId.length === 0) return;
    sessionCoordinator.focus(sessionId);
    this.maximizedSessionId = this.maximizedSessionId === sessionId ? '' : sessionId;
  }

  private async setLayoutMode(mode: LayoutOverride): Promise<void> {
    const account: string = localStore.activeAccountName();
    const settings = await localStore.loadAccountSettings(account);
    settings.deviceLayoutMode = mode;
    await syncCoordinator.updateSettings(settings);
    this.layoutMode = mode;
  }

  private async toggleTiledMode(): Promise<void> {
    const account: string = localStore.activeAccountName();
    const settings = await localStore.loadAccountSettings(account);
    settings.tiledMode = !this.tiledMode;
    await syncCoordinator.updateSettings(settings);
    this.tiledMode = settings.tiledMode;
  }

  private configureAutoConfirm(): void {
    autoConfirmEngine.configure(new HarmonyAutoConfirmAdapter());
  }

  private initializeJarvis(): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.audioTaskService = new AudioTaskService(context, (_pcm: ArrayBuffer): void => {});
    this.sherpaModelManager = new SherpaModelManager(context);
    const speakerGuard: SpeakerGuard = new SpeakerGuard(localStore, this.sherpaModelManager);
    this.voicePerceptor = new VoicePerceptor(context, this.audioTaskService, this.sherpaModelManager, speakerGuard);
    this.voiceSynthesizer = new VoiceSynthesizer();
    this.meetingStore = new MeetingStore(localStore);
    this.meetingRecorder = new MeetingRecorder(this.meetingStore, this.voicePerceptor);
    this.watchController = new WatchController(sessionCoordinator, context);
    const recorder: MeetingRecorder = this.meetingRecorder;
    const perceptor: VoicePerceptor = this.voicePerceptor;
    AudioLifecycleRegistry.registerBackgroundHandler((): void => {
      void recorder.onAppBackground().then((): Promise<void> => perceptor.onAppBackground()).catch((error: Error): void => {
        console.warn(`Could not suspend microphone capture on background: ${error.message}`);
      });
    });
    const ui: IndexJarvisUiPort = new IndexJarvisUiPort(context);
    this.jarvisUiPort = ui;
    ui.onNavigate = (route: string): void => { this.navigate(route); };
    ui.onHostsChanged = (hosts: HostProfile[]): void => { this.hosts = hosts.slice(); };
    ui.onAgentsChanged = (agents: AgentPreset[]): void => { this.agents = agents.slice(); };
    ui.onHostKeyApproval = async (address: string, port: number, fingerprint: string): Promise<boolean> =>
      await this.confirmHostKey({ address, port, fingerprint });
    ui.onConfirm = (name: string, args: ToolArguments): Promise<boolean> => this.confirmJarvisTool(name, args);
    ui.onVibrate = async (durationMs: number): Promise<void> => {
      await vibrator.startVibration({ type: 'time', duration: durationMs }, { usage: 'notification' });
    };
    ui.onCloseAwake = (): void => {
      this.jarvisCoordinator?.stop();
      if (this.voicePerceptor?.isRunning()) void this.voicePerceptor.stop();
    };
    ui.onLayout = (tiled: boolean): void => { this.tiledMode = tiled; };
    const memory: MemoryManager = new MemoryManager(localStore);
    const adapter: HarmonyJarvisToolAdapter = new HarmonyJarvisToolAdapter(sessionCoordinator, memory,
      new JarvisConfig(localStore, syncCoordinator), ui);
    adapter.setWatchController(this.watchController);
    const registry: JarvisToolRegistry = new JarvisToolRegistry(adapter, ui);
    this.jarvisCoordinator = new JarvisCoordinator(new JarvisConfig(localStore, syncCoordinator), new ModelClient(),
      new RemoteCliModel(sessionCoordinator), registry, memory, adapter);
    this.jarvisListening = this.voicePerceptor.isRunning();
  }

  private async setJarvisListening(enabled: boolean): Promise<void> {
    if (this.jarvisListeningBusy) return;
    this.jarvisListeningBusy = true;
    try {
      const perceptor: VoicePerceptor | undefined = this.voicePerceptor;
      const coordinator: JarvisCoordinator | undefined = this.jarvisCoordinator;
      const synthesizer: VoiceSynthesizer | undefined = this.voiceSynthesizer;
      const modelManager: SherpaModelManager | undefined = this.sherpaModelManager;
      const recorder: MeetingRecorder | undefined = this.meetingRecorder;
      if (perceptor === undefined || coordinator === undefined || synthesizer === undefined ||
        modelManager === undefined || recorder === undefined) throw new Error('Jarvis 语音服务尚未初始化。');

      if (!enabled) {
        await perceptor.stop();
        coordinator.stop();
        await this.saveJarvisListeningPreference(false);
        this.jarvisListening = false;
        this.jarvisListeningStatus = '未持续监听';
        return;
      }

      if (recorder.isActive()) throw new Error('会议录音正在使用麦克风，请先结束会议录音。');
      if (!await requestMicrophonePermission(getContext(this) as common.UIAbilityContext)) {
        throw new Error('未授予麦克风权限。');
      }
      const config: JarvisRuntimeConfig = await coordinator.configuration();
      if (config.asrMode !== 'cloud' && !await modelManager.verifyInstalled()) {
        throw new Error('请先下载离线语音模型，或在“语音与播报”中配置云端 ASR。');
      }
      await synthesizer.interrupt();
      const voiceConfig: VoicePerceptorConfig = {
        asrMode: config.asrMode,
        wakeWord: config.wakeWord,
        cloudAsrEnabled: config.cloudAsrEnabled,
        cloudAsrUrl: config.cloudAsrUrl,
        cloudAsrModel: config.cloudAsrModel,
        cloudAsrApiKey: config.cloudAsrApiKey,
        alwaysTranscribe: false,
        microphonePermissionGranted: true,
        foregroundStart: true,
        continueInBackground: true
      };
      await coordinator.start();
      await perceptor.start(voiceConfig, new VoicePerceptorListenerAdapter(
        (text: string): void => { this.jarvisListeningStatus = `唤醒词识别中：${text}`; },
        (text: string): void => { void this.handleJarvisVoiceRequest(text); },
        (): void => { coordinator.manualWake(); this.jarvisListeningStatus = '已唤醒，正在聆听'; },
        (message: string): void => { this.jarvisListeningStatus = message; }
      ));
      await this.saveJarvisListeningPreference(true);
      this.jarvisListening = true;
      this.jarvisListeningStatus = 'Jarvis 正在持续监听';
    } catch (error) {
      this.voicePerceptor?.stop().catch((): void => {});
      this.jarvisCoordinator?.stop();
      this.jarvisListening = false;
      this.jarvisListeningStatus = errorText(error as Object);
      try { await this.saveJarvisListeningPreference(false); } catch (_) {}
    } finally {
      this.jarvisListeningBusy = false;
    }
  }

  private async saveJarvisListeningPreference(enabled: boolean): Promise<void> {
    const settings = await localStore.loadAccountSettings(localStore.activeAccountName());
    settings.jarvisEnabled = enabled;
    await syncCoordinator.updateSettings(settings);
  }

  private async handleJarvisVoiceRequest(text: string): Promise<void> {
    const coordinator: JarvisCoordinator | undefined = this.jarvisCoordinator;
    const synthesizer: VoiceSynthesizer | undefined = this.voiceSynthesizer;
    if (coordinator === undefined || synthesizer === undefined || text.trim().length === 0) return;
    this.jarvisListeningStatus = 'Jarvis 正在处理语音请求…';
    try {
      const reply = await coordinator.respond(text);
      const config: JarvisRuntimeConfig = await coordinator.configuration();
      await synthesizer.speak(reply.text, {
        speed: config.voiceRate,
        pitch: config.voicePitch,
        volume: config.voiceVolume,
        allowBackgroundPlayback: true
      });
      this.jarvisListeningStatus = 'Jarvis 正在持续监听';
    } catch (error) {
      this.jarvisListeningStatus = `语音请求失败：${errorText(error as Object)}`;
    }
  }

  private confirmJarvisTool(name: string, args: ToolArguments): Promise<boolean> {
    const details: string = JSON.stringify(args).slice(0, 1200);
    return new Promise<boolean>((resolve): void => {
      AlertDialog.show({
        title: `Jarvis 请求执行：${name}`,
        message: `目标和参数：\n${details}\n\n请确认这项操作及其远程副作用。`,
        primaryButton: { value: '取消', action: (): void => resolve(false) },
        secondaryButton: { value: '确认执行', action: (): void => resolve(true) }
      });
    });
  }

  private async pollQuotas(): Promise<void> {
    try {
      const updated: boolean = await quotaReader.poll(this.sessions, this.quotaIntervalSeconds);
      if (updated) {
        this.quotaRefreshVersion++;
      }
    } catch (error) {
      console.warn(`Agent quota polling failed: ${errorText(error)}`);
    }
  }

  private async openTask(host: HostProfile, directory: ProjectDirectory, agent: AgentPreset): Promise<void> {
    const state = await sessionCoordinator.openTask(host, directory, agent);
    this.selectWorkspaceSession(state.task.id);
    if (state.connectionState === 'disconnected') {
      console.warn(`Session started without SSH: ${state.status}`);
    }
  }

  private confirmHostKey(challenge: HostKeyChallenge): Promise<boolean> {
    return new Promise<boolean>((resolve): void => {
      AlertDialog.show({
        title: '确认 SSH 主机指纹',
        message: `地址：${challenge.address}:${challenge.port}\nSHA-256：${challenge.fingerprint}\n\n仅在你确认这是目标服务器时选择信任。`,
        primaryButton: { value: '拒绝', action: (): void => resolve(false) },
        secondaryButton: { value: '信任并连接', action: (): void => resolve(true) }
      });
    });
  }

  @Builder
  private placeholderPage() {
    Column({ space: 10 }) {
      Text(this.routeTitle(this.currentRoute))
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F3F6FC');
      Text('此功能页会在后续实现步骤中接入完整数据和操作。')
        .fontSize(13)
        .fontColor('#A9B8CF');
      if (this.currentRoute === 'manage') {
        Text(`已保存主机：${this.hosts.length}`).fontSize(12).fontColor('#28D7D0');
      } else if (this.currentRoute === 'agents') {
        Text(`可用 Agent：${this.agents.length}`).fontSize(12).fontColor('#28D7D0');
      } else if (this.currentRoute === 'logs') {
        Text(`运行中的会话：${this.sessions.length}`).fontSize(12).fontColor('#28D7D0');
      }
      Button('返回首页').onClick((): void => { this.currentRoute = 'home'; });
      Blank();
    }
    .alignItems(HorizontalAlign.Start)
    .padding(24)
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#0B1020');
  }

  private routeTitle(route: string): string {
    const item = APP_ROUTES.find((candidate: AppRouteItem): boolean => candidate.id === route);
    return item === undefined ? '工作区' : item.title;
  }
}

class IndexJarvisUiPort implements JarvisAppToolUi {
  private readonly abilityContext: common.UIAbilityContext;
  onNavigate: (route: string) => void = (_route: string): void => {};
  onHostsChanged: (hosts: HostProfile[]) => void = (_hosts: HostProfile[]): void => {};
  onAgentsChanged: (agents: AgentPreset[]) => void = (_agents: AgentPreset[]): void => {};
  onHostKeyApproval: (address: string, port: number, fingerprint: string) => Promise<boolean> =
    async (_address: string, _port: number, _fingerprint: string): Promise<boolean> => false;
  onConfirm: (name: string, args: ToolArguments) => Promise<boolean> =
    async (_name: string, _args: ToolArguments): Promise<boolean> => false;
  onVibrate: (durationMs: number) => Promise<void> = async (_durationMs: number): Promise<void> => {};
  onLayout: (tiled: boolean) => void = (_tiled: boolean): void => {};
  onCloseAwake: () => void = (): void => {};
  private routeValue: string = 'home';

  constructor(context: common.UIAbilityContext) { this.abilityContext = context; }
  context(): common.UIAbilityContext { return this.abilityContext; }
  currentRoute(): string { return this.routeValue; }
  setCurrentRoute(route: string): void { this.routeValue = route; }
  navigate(route: string): void { this.routeValue = route; this.onNavigate(route); }
  hostsChanged(hosts: HostProfile[]): void { this.onHostsChanged(hosts); }
  agentsChanged(agents: AgentPreset[]): void { this.onAgentsChanged(agents); }
  async approveHostKey(address: string, port: number, fingerprint: string): Promise<boolean> {
    return await this.onHostKeyApproval(address, port, fingerprint);
  }
  async confirm(name: string, args: ToolArguments): Promise<boolean> { return await this.onConfirm(name, args); }
  async vibrate(durationMs: number): Promise<void> { await this.onVibrate(durationMs); }
  closeAwake(): void { this.onCloseAwake(); }
  updateLayout(tiled: boolean): void { this.onLayout(tiled); }
}

function parseDimension(value: Length): number {
  if (typeof value === 'number') return value;
  if (typeof value !== 'string') return 0;
  const parsed: number = Number.parseFloat(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}
