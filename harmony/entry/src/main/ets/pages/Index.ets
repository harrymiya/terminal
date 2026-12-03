import { AgentPreset, HostProfile, ProjectDirectory, defaultAccountSettings } from '../model/Models';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { sessionCoordinator } from '../session/SessionCoordinatorRuntime';
import { LayoutOverride, resolveWorkspaceLayout } from '../session/SessionPolicy';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { HostKeyChallenge } from '../ssh/SshNative';
import { HomePage, HomePageCallbacks } from './HomePage';
import { WorkspacePage } from './WorkspacePage';
import { WorkspacePageCallbacks } from '../components/WorkspaceCallbacks';
import { ManagePage, ManagePageCallbacks } from './ManagePage';
import { AgentsPage, AgentsPageCallbacks } from './AgentsPage';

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
  { id: 'login', title: '同步登录' }
];

@Entry
@Component
struct Index {
  @State private currentRoute: string = 'home';
  @State private hosts: HostProfile[] = [];
  @State private agents: AgentPreset[] = [];
  @State private sessions: TerminalSessionState[] = [];
  @State private layoutMode: LayoutOverride = 'auto';
  @State private tiledMode: boolean = true;
  @State private activeCount: number = 0;
  @State private widthVp: number = 0;
  @State private heightVp: number = 0;
  private unsubscribe: (() => void) | undefined = undefined;
  private readonly homeCallbacks: HomePageCallbacks = new HomePageCallbacks();
  private readonly workspaceCallbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();
  private readonly manageCallbacks: ManagePageCallbacks = new ManagePageCallbacks();
  private readonly agentsCallbacks: AgentsPageCallbacks = new AgentsPageCallbacks();

  aboutToAppear(): void {
    this.unsubscribe = sessionCoordinator.subscribe((sessions: TerminalSessionState[]): void => {
      this.sessions = sessions.slice();
      this.activeCount = sessions.length;
    });
    sessionCoordinator.setHostKeyApprovalHandler((challenge: HostKeyChallenge): Promise<boolean> =>
      this.confirmHostKey(challenge));
    this.homeCallbacks.onOpenWorkspace = (): void => { this.currentRoute = 'terminal'; };
    this.homeCallbacks.onManageHosts = (): void => { this.currentRoute = 'manage'; };
    this.homeCallbacks.onOpenTask = (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset): void => {
      this.openTask(host, directory, agent);
    };
    this.workspaceCallbacks.onNavigateHome = (): void => { this.currentRoute = 'home'; };
    this.workspaceCallbacks.onToggleTiled = (): void => { void this.toggleTiledMode(); };
    this.manageCallbacks.onHostsChanged = (hosts: HostProfile[]): void => { this.hosts = hosts.slice(); };
    this.manageCallbacks.onAgentsChanged = (agents: AgentPreset[]): void => { this.agents = agents.slice(); };
    this.manageCallbacks.onOpenTask = (host: HostProfile, directory: ProjectDirectory, agent: AgentPreset): void => {
      void this.openTask(host, directory, agent);
    };
    this.manageCallbacks.onHostKeyApproval = (challenge: HostKeyChallenge): Promise<boolean> =>
      this.confirmHostKey(challenge);
    this.agentsCallbacks.onAgentsChanged = (agents: AgentPreset[]): void => { this.agents = agents.slice(); };
    this.agentsCallbacks.onHostsChanged = (hosts: HostProfile[]): void => { this.hosts = hosts.slice(); };
    void this.loadSavedData();
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('REMOTE DEV')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor('#28D7D0');
          Text('鸿蒙原生 · 手机与平板')
            .fontSize(10)
            .fontColor('#90A2BE');
        }
        .alignItems(HorizontalAlign.Start);
        Blank();
        Text(this.layoutMode === 'auto' ? `自动 · ${this.effectiveLayout() === 'pad' ? 'Pad' : '手机'}` :
          (this.layoutMode === 'pad' ? '手动 · Pad' : '手动 · 手机'))
          .fontSize(10)
          .fontColor('#28D7D0')
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .borderRadius(10)
          .backgroundColor('#173344');
      }
      .padding({ left: 16, right: 14, top: 13, bottom: 12 })
      .width('100%')
      .backgroundColor('#10182A');

      Scroll() {
        Row({ space: 7 }) {
          ForEach(APP_ROUTES, (route: AppRouteItem) => {
            Button(route.title)
              .fontSize(11)
              .fontColor(this.currentRoute === route.id ? '#28D7D0' : '#CBD5E5')
              .height(34)
              .backgroundColor(this.currentRoute === route.id ? '#17384A' : '#10182A')
              .onClick((): void => { this.currentRoute = route.id; });
          }, (route: AppRouteItem): string => route.id);
        }
        .padding({ left: 12, right: 12, top: 8, bottom: 8 });
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .backgroundColor('#0E1525');

      Row({ space: 5 }) {
        Text('布局')
          .fontSize(10)
          .fontColor('#8FA3C0')
          .padding({ left: 9, right: 4 });
        Button('自动')
          .fontSize(10)
          .height(28)
          .backgroundColor(this.layoutMode === 'auto' ? '#17394A' : '#141E30')
          .onClick((): void => { void this.setLayoutMode('auto'); });
        Button('Pad')
          .fontSize(10)
          .height(28)
          .backgroundColor(this.layoutMode === 'pad' ? '#17394A' : '#141E30')
          .onClick((): void => { void this.setLayoutMode('pad'); });
        Button('手机')
          .fontSize(10)
          .height(28)
          .backgroundColor(this.layoutMode === 'phone' ? '#17394A' : '#141E30')
          .onClick((): void => { void this.setLayoutMode('phone'); });
        Blank();
        Text(`${Math.round(this.widthVp)} vp`)
          .fontSize(9)
          .fontColor('#7285A4')
          .padding({ right: 10 });
      }
      .width('100%')
      .padding({ top: 4, bottom: 6 })
      .backgroundColor('#0E1525');

      if (this.currentRoute === 'home') {
        HomePage({
          hosts: this.hosts,
          agents: this.agents,
          activeSessionCount: this.activeCount,
          callbacks: this.homeCallbacks
        }).layoutWeight(1);
      } else if (this.currentRoute === 'terminal') {
        WorkspacePage({
          coordinator: sessionCoordinator,
          layout: this.effectiveLayout(),
          tiledMode: this.tiledMode,
          callbacks: this.workspaceCallbacks
        }).layoutWeight(1);
      } else if (this.currentRoute === 'manage') {
        ManagePage({ hosts: this.hosts, agents: this.agents, callbacks: this.manageCallbacks }).layoutWeight(1);
      } else if (this.currentRoute === 'agents') {
        AgentsPage({ agents: this.agents, callbacks: this.agentsCallbacks }).layoutWeight(1);
      } else {
        this.placeholderPage();
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020')
    .onAreaChange((_oldArea: Area, newArea: Area): void => this.updateWindowArea(newArea));
  }

  private effectiveLayout(): 'phone' | 'pad' {
    const smallestWidth: number = Math.min(this.widthVp, this.heightVp);
    return resolveWorkspaceLayout(this.layoutMode, this.widthVp, smallestWidth);
  }

  private updateWindowArea(area: Area): void {
    this.widthVp = parseDimension(area.width);
    this.heightVp = parseDimension(area.height);
  }

  private async loadSavedData(): Promise<void> {
    try {
      this.hosts = await localStore.loadHosts();
      this.agents = await localStore.loadAgents();
      const account: string = localStore.activeAccountName();
      const settings = await localStore.loadAccountSettings(account);
      const mode: string = settings.deviceLayoutMode;
      this.layoutMode = mode === 'pad' || mode === 'phone' ? mode : 'auto';
      this.tiledMode = settings.tiledMode;
    } catch (error) {
      console.error(`Could not load Harmony home data: ${errorText(error)}`);
      const fallback = defaultAccountSettings();
      this.layoutMode = fallback.deviceLayoutMode as LayoutOverride;
    }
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

  private async openTask(host: HostProfile, directory: ProjectDirectory, agent: AgentPreset): Promise<void> {
    const state = await sessionCoordinator.openTask(host, directory, agent);
    this.currentRoute = 'terminal';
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

function parseDimension(value: Length): number {
  if (typeof value === 'number') return value;
  if (typeof value !== 'string') return 0;
  const parsed: number = Number.parseFloat(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}
