import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { TerminalTile } from './TerminalTile';

@Component
export struct PadWorkspace {
  @Prop coordinator: SessionCoordinator;
  @Prop sessions: TerminalSessionState[] = [];
  @Prop activeId: string = '';
  @Prop tiled: boolean = true;

  build() {
    Column() {
      if (!this.tiled) {
        if (this.focusedSession() !== undefined) {
          TerminalTile({
            session: this.focusedSession()!, coordinator: this.coordinator, compact: false
          }).width('100%').height('100%').padding(8);
        } else {
          Text('当前没有活动会话').fontSize(16).fontColor('#9AAAC4').padding(24);
        }
      } else {
        Scroll() {
          Column({ space: 8 }) {
            if (this.sessions.length === 0) {
              Text('当前没有活动会话').fontSize(16).fontColor('#9AAAC4').padding(24);
            }
            ForEach(sessionRows(this.sessions), (row: TerminalSessionState[]) => {
              Row({ space: 8 }) {
                ForEach(row, (session: TerminalSessionState) => {
                  TerminalTile({ session, coordinator: this.coordinator, compact: true })
                    .layoutWeight(1)
                    .height(430);
                }, (session: TerminalSessionState): string => session.task.id);
                if (row.length === 1) Blank().layoutWeight(1);
              }
              .width('100%');
            }, (row: TerminalSessionState[]): string => row[0].task.id);
          }
          .width('100%')
          .padding(8);
        }
        .scrollBar(BarState.Auto)
        .width('100%')
        .height('100%')
        .backgroundColor('#0B1020');
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  private focusedSession(): TerminalSessionState | undefined {
    return this.sessions.find((session: TerminalSessionState): boolean => session.task.id === this.activeId);
  }
}

function sessionRows(sessions: TerminalSessionState[]): TerminalSessionState[][] {
  const rows: TerminalSessionState[][] = [];
  for (let index = 0; index < sessions.length; index += 2) {
    const row: TerminalSessionState[] = [sessions[index]];
    if (index + 1 < sessions.length) row.push(sessions[index + 1]);
    rows.push(row);
  }
  return rows;
}
