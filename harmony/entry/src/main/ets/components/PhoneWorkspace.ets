import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { SessionTabs } from './SessionTabs';
import { TerminalTile } from './TerminalTile';
import { WorkspacePageCallbacks } from './WorkspaceCallbacks';

@Component
export struct PhoneWorkspace {
  @Prop coordinator: SessionCoordinator;
  @ObjectLink sessions: TerminalSessionState[];
  @Prop activeId: string = '';
  @Prop quotaRefreshVersion: number = 0;
  @Prop callbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();
  private touchStartX: number = 0;
  private touchStartY: number = 0;

  build() {
    Column({ space: 3 }) {
      SessionTabs({
        sessions: this.sessions,
        activeId: this.activeId,
        coordinator: this.coordinator
      });
      if (this.activeSessionIndex() >= 0) {
        TerminalTile({
          session: this.sessions[this.activeSessionIndex()], coordinator: this.coordinator,
          quotaRefreshVersion: this.quotaRefreshVersion
        }).layoutWeight(1);
      } else {
        Column({ space: 10 }) {
          Text('还没有打开的终端会话').fontSize(18).fontColor('#E6EDF7');
          Text('从首页选择主机、工作目录和开发工具来新建会话。').fontSize(13).fontColor('#9AAAC4');
          Button('回到首页').onClick((): void => this.callbacks.onNavigateHome());
        }
        .justifyContent(FlexAlign.Center)
        .layoutWeight(1)
        .width('100%');
      }
    }
    .width('100%')
    .height('100%')
    .padding(8)
    .backgroundColor('#0B1020')
    .onTouch((event: TouchEvent): void => this.handleSwipe(event));
  }

  private activeSessionIndex(): number {
    return this.sessions.findIndex((session: TerminalSessionState): boolean => session.task.id === this.activeId);
  }

  private handleSwipe(event: TouchEvent): void {
    const point = event.touches.length > 0 ? event.touches[0] :
      (event.changedTouches.length > 0 ? event.changedTouches[0] : undefined);
    if (point === undefined) return;
    if (event.type === TouchType.Down) {
      this.touchStartX = point.x;
      this.touchStartY = point.y;
      return;
    }
    if (event.type !== TouchType.Up || Math.abs(point.y - this.touchStartY) > 36) return;
    const delta: number = point.x - this.touchStartX;
    if (Math.abs(delta) < 80 || this.sessions.length < 2) return;
    const activeIndex: number = this.sessions.findIndex((session: TerminalSessionState): boolean =>
      session.task.id === this.activeId);
    const nextIndex: number = delta < 0 ? Math.min(activeIndex + 1, this.sessions.length - 1) : Math.max(activeIndex - 1, 0);
    this.coordinator.focus(this.sessions[nextIndex].task.id);
  }
}
