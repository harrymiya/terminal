import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { PhoneWorkspace } from '../components/PhoneWorkspace';
import { PadWorkspace } from '../components/PadWorkspace';
import { WorkspacePageCallbacks } from '../components/WorkspaceCallbacks';
import { WorkspaceLayout } from '../session/SessionPolicy';

@Component
export struct WorkspacePage {
  @Prop coordinator: SessionCoordinator;
  @Prop layout: WorkspaceLayout = 'phone';
  @Prop tiledMode: boolean = true;
  @Prop gridColumns: number = 2;
  @Prop callbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();
  @Prop sessions: TerminalSessionState[] = [];
  @Prop activeSessionId: string = '';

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
        if (this.layout === 'phone') {
          this.iconButton('＋', 'create-session', (): void => this.callbacks.onNavigateHome());
        }
        if (this.layout === 'pad') {
          this.iconButton(this.tiledMode ? '⛶' : '⊞', 'toggle-tile-mode',
            (): void => this.callbacks.onToggleTiled());
          if (this.tiledMode) {
            Button() {
              Row({ space: 2 }) {
                Text('▦').fontSize(15).fontColor('#D8E1EF');
                Text(String(this.gridColumns)).fontSize(9).fontColor('#9AAAC4');
              }
              .justifyContent(FlexAlign.Center)
              .width('100%')
              .height('100%');
            }
            .width(38)
            .height(32)
            .padding(0)
            .backgroundColor('#172236')
            .onClick((): void => this.callbacks.onCycleGrid());
          }
        }
      }
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .width('100%')
      .backgroundColor('#10182A');

      if (this.layout === 'pad') {
        PadWorkspace({
          coordinator: this.coordinator,
          sessions: this.sessions,
          activeId: this.activeSessionId,
          tiled: this.tiledMode,
          gridColumns: this.gridColumns
        }).layoutWeight(1);
      } else {
        PhoneWorkspace({
          coordinator: this.coordinator,
          sessions: this.sessions,
          activeId: this.activeSessionId,
          callbacks: this.callbacks
        }).layoutWeight(1);
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  @Builder
  private iconButton(icon: string, _name: string, action: () => void) {
    Button() {
      Text(icon).fontSize(17).fontColor('#D8E1EF').width('100%').height('100%')
        .textAlign(TextAlign.Center);
    }
    .width(36)
    .height(32)
    .padding(0)
    .backgroundColor('#172236')
    .onClick(action);
  }

}
