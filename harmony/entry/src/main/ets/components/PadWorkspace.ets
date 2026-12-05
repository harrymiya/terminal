import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { PadPaneLayout, PadPanePlacement, PadPaneTracks, padPanePlacement, padPaneTracks } from '../session/PadPaneLayout';
import { WorkspacePageCallbacks } from './WorkspaceCallbacks';
import { TerminalTile } from './TerminalTile';

@Component
export struct PadWorkspace {
  @Prop coordinator: SessionCoordinator;
  @ObjectLink sessions: TerminalSessionState[];
  @Prop layoutMode: PadPaneLayout = 'grid';
  @Prop maximizedSessionId: string = '';
  @Prop quotaRefreshVersion: number = 0;
  @Prop callbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();

  build() {
    Column() {
      if (this.sessions.length === 0) {
        Text('当前没有活动会话').fontSize(16).fontColor('#9AAAC4').padding(24);
      } else if (this.maximizedSessionIndex() >= 0) {
        TerminalTile({
          session: this.sessions[this.maximizedSessionIndex()], coordinator: this.coordinator, compact: true,
          quotaRefreshVersion: this.quotaRefreshVersion,
          workspaceCallbacks: this.callbacks
        }).width('100%').height('100%').padding(2);
      } else {
        Grid() {
          ForEach(this.sessions, (session: TerminalSessionState, index: number) => {
            GridItem() {
              TerminalTile({ session: session, coordinator: this.coordinator, compact: true,
                quotaRefreshVersion: this.quotaRefreshVersion,
                workspaceCallbacks: this.callbacks })
                .width('100%')
                .height('100%');
            }
            .rowStart(padPanePlacement(this.layoutMode, this.sessions.length, index).rowStart)
            .rowEnd(padPanePlacement(this.layoutMode, this.sessions.length, index).rowEnd)
            .columnStart(padPanePlacement(this.layoutMode, this.sessions.length, index).columnStart)
            .columnEnd(padPanePlacement(this.layoutMode, this.sessions.length, index).columnEnd)
            .padding(2);
          }, (session: TerminalSessionState): string => session.task.id);
        }
        .columnsTemplate(this.trackTemplate(this.tracks().columns))
        .rowsTemplate(this.trackTemplate(this.tracks().rows))
        .columnsGap(0)
        .rowsGap(0)
        .scrollBar(BarState.Off)
        .width('100%')
        .height('100%')
        .padding(2);
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  private maximizedSessionIndex(): number {
    if (this.maximizedSessionId.length === 0) return -1;
    return this.sessions.findIndex((session: TerminalSessionState): boolean => session.task.id === this.maximizedSessionId);
  }

  private tracks(): PadPaneTracks {
    return padPaneTracks(this.layoutMode, this.sessions.length);
  }

  private trackTemplate(trackCount: number): string {
    let tracks: string[] = [];
    for (let index = 0; index < Math.max(1, trackCount); index++) tracks.push('1fr');
    return tracks.join(' ');
  }
}
