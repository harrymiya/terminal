import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { SessionTabs } from '../components/SessionTabs';
import { PhoneWorkspace } from '../components/PhoneWorkspace';
import { PadWorkspace } from '../components/PadWorkspace';
import { WorkspacePageCallbacks } from '../components/WorkspaceCallbacks';
import { WorkspaceLayout } from '../session/SessionPolicy';

@Component
export struct WorkspacePage {
  @Prop coordinator: SessionCoordinator;
  @Prop layout: WorkspaceLayout = 'phone';
  @Prop tiledMode: boolean = true;
  @Prop callbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();
  @State private sessions: TerminalSessionState[] = [];
  @State private activeId: string = '';
  private unsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    if (this.coordinator.activeSessionId.length > 0) this.coordinator.focus(this.coordinator.activeSessionId);
    this.unsubscribe = this.coordinator.subscribe((sessions: TerminalSessionState[], activeId: string): void => {
      this.sessions = sessions.slice();
      this.activeId = activeId;
    });
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Text('终端工作区')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E9EFF8');
        Text(this.layout === 'pad' ? '平板多窗口' : '手机会话')
          .fontSize(10)
          .fontColor('#28D7D0')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor('#173344');
        Blank();
        Button('新建会话')
          .fontSize(11)
          .height(32)
          .onClick((): void => this.callbacks.onNavigateHome());
        if (this.layout === 'pad') {
          Button(this.tiledMode ? '退出平铺' : '平铺多会话')
            .fontSize(10)
            .height(32)
            .onClick((): void => this.callbacks.onToggleTiled());
        }
      }
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor('#10182A');

      if (this.layout === 'pad') {
        SessionTabs({
          sessions: this.sessions,
          activeId: this.activeId,
          coordinator: this.coordinator
        });
        PadWorkspace({
          coordinator: this.coordinator,
          sessions: this.sessions,
          activeId: this.activeId,
          tiled: this.tiledMode
        }).layoutWeight(1);
      } else {
        PhoneWorkspace({
          coordinator: this.coordinator,
          sessions: this.sessions,
          activeId: this.activeId,
          callbacks: this.callbacks
        }).layoutWeight(1);
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

}
