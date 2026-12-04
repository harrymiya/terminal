import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { TerminalTile } from './TerminalTile';

@Component
export struct PadWorkspace {
  @Prop coordinator: SessionCoordinator;
  @Prop sessions: TerminalSessionState[] = [];
  @Prop activeId: string = '';
  @Prop tiled: boolean = true;
  @Prop gridColumns: number = 2;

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
        if (this.sessions.length === 0) {
          Text('当前没有活动会话').fontSize(16).fontColor('#9AAAC4').padding(24);
        } else {
          Column({ space: 8 }) {
            ForEach(sessionRows(this.sessions, this.gridColumns), (row: TerminalSessionState[]) => {
              Row({ space: 8 }) {
                ForEach(row, (session: TerminalSessionState) => {
                  TerminalTile({ session, coordinator: this.coordinator, compact: true })
                    .layoutWeight(1)
                    .height('100%');
                }, (session: TerminalSessionState): string => session.task.id);
              }
              .layoutWeight(1)
              .width('100%');
            }, (row: TerminalSessionState[]): string => row[0].task.id);
          }
          .width('100%')
          .height('100%')
          .padding(8);
        }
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

function sessionRows(sessions: TerminalSessionState[], columns: number): TerminalSessionState[][] {
  const rows: TerminalSessionState[][] = [];
  const safeColumns: number = Math.max(1, Math.min(3, columns, sessions.length));
  for (let index = 0; index < sessions.length; index += safeColumns) {
    const row: TerminalSessionState[] = [];
    for (let offset = 0; offset < safeColumns && index + offset < sessions.length; offset++) {
      row.push(sessions[index + offset]);
    }
    rows.push(row);
  }
  return rows;
}
