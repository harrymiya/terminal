import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { PhoneWorkspace } from '../components/PhoneWorkspace';
import { PadWorkspace } from '../components/PadWorkspace';
import { WorkspacePageCallbacks } from '../components/WorkspaceCallbacks';
import { WorkspaceLayout } from '../session/SessionPolicy';
import { PadPaneLayout } from '../session/PadPaneLayout';

@Component
export struct WorkspacePage {
  @Prop coordinator: SessionCoordinator;
  @Prop layout: WorkspaceLayout = 'phone';
  @Prop padPaneLayout: PadPaneLayout = 'grid';
  @Prop maximizedSessionId: string = '';
  @Prop callbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();
  @ObjectLink sessions: TerminalSessionState[];
  @Prop activeSessionId: string = '';
  @Prop quotaRefreshVersion: number = 0;
  @State private syncingSessions: boolean = false;
  @State private syncMessage: string = '';

  build() {
    Column({ space: 0 }) {
      Row({ space: 5 }) {
        Text('终端工作区')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E9EFF8');
        Text(this.layout === 'pad' ? '平板多窗口' : '手机会话')
          .fontSize(9)
          .fontColor('#28D7D0')
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(8)
          .backgroundColor('#173344');
        if (this.syncMessage.length > 0) {
          Text(this.syncMessage).fontSize(8).fontColor(this.syncingSessions ? '#91A4C0' : '#80DCC0')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
        }
        Blank();
        if (this.layout === 'phone') {
          this.iconButton('‹', 'return-home', (): void => this.callbacks.onNavigateHome());
        }
        if (this.layout === 'pad') {
          this.iconButton(this.syncingSessions ? '…' : '↻', 'refresh-sessions',
            (): void => { void this.refreshSessions(); }, !this.syncingSessions);
          this.iconButton(this.layoutIcon(), 'cycle-pane-layout', (): void => this.callbacks.onCyclePaneLayout());
          this.iconButton(this.maximizedSessionId === this.activeSessionId ? '⤢' : '⛶', 'toggle-maximize',
            (): void => this.callbacks.onToggleMaximize(this.activeSessionId), this.activeSessionId.length > 0);
        }
      }
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .width('100%')
      .backgroundColor('#10182A');

      if (this.layout === 'pad') {
        PadWorkspace({
          coordinator: this.coordinator,
          sessions: this.sessions,
          layoutMode: this.padPaneLayout,
          maximizedSessionId: this.maximizedSessionId,
          quotaRefreshVersion: this.quotaRefreshVersion,
          callbacks: this.callbacks
        }).layoutWeight(1);
      } else {
        PhoneWorkspace({
          coordinator: this.coordinator,
          sessions: this.sessions,
          activeId: this.activeSessionId,
          quotaRefreshVersion: this.quotaRefreshVersion,
          callbacks: this.callbacks
        }).layoutWeight(1);
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  private layoutIcon(): string {
    if (this.padPaneLayout === 'vertical') return '▥';
    if (this.padPaneLayout === 'horizontal') return '▤';
    return '▦';
  }

  private async refreshSessions(): Promise<void> {
    if (this.syncingSessions) return;
    this.syncingSessions = true;
    this.syncMessage = '正在同步终端…';
    try {
      await this.callbacks.onRefreshSessions();
      this.syncMessage = `同步完成 · ${this.coordinator.sessions.length} 个终端`;
    } catch (error) {
      this.syncMessage = `同步失败 · ${errorText(error)}`;
    } finally {
      this.syncingSessions = false;
    }
  }

  @Builder
  private iconButton(icon: string, _name: string, action: () => void, enabled: boolean = true) {
    Button() {
      Column() {
        Text(icon).fontSize(13).fontColor('#D8E1EF').width(26).height(26)
          .textAlign(TextAlign.Center);
      }
      .width(26)
      .height(26)
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Center);
    }
    .width(28)
    .height(26)
    .padding(0)
    .backgroundColor('#172236')
    .enabled(enabled)
    .onClick(action);
  }

}

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}
