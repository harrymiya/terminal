import { TerminalSessionState } from '../session/TerminalSessionState';
import { SessionCoordinator } from '../session/SessionCoordinator';

@Component
export struct SessionTabs {
  @ObjectLink sessions: TerminalSessionState[];
  @Prop activeId: string = '';
  @Prop coordinator: SessionCoordinator;

  build() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.sessions, (session: TerminalSessionState) => {
          Row({ space: 5 }) {
            Button(`${session.unread ? '● ' : ''}${session.task.displayName}`)
              .fontSize(11)
              .fontColor(this.activeId === session.task.id ? '#28D7D0' : '#CBD5E5')
              .height(34)
              .backgroundColor(this.activeId === session.task.id ? '#17394A' : '#172237')
              .onClick((): void => this.coordinator.focus(session.task.id));
            Button() {
              Text('×').fontSize(15).fontColor('#9FB0C8').width('100%').height('100%')
                .textAlign(TextAlign.Center);
            }
            .width(30)
            .height(34)
            .padding(0)
            .backgroundColor('#172237')
            .onClick((): void => { void this.closeLocally(session.task.id); });
          }
          .padding({ left: 4, right: 4, top: 2, bottom: 2 })
          .borderRadius(8)
          .backgroundColor(this.activeId === session.task.id ? '#17394A' : '#111A2B');
        }, (session: TerminalSessionState): string => session.task.id);
      }
      .padding({ left: 10, right: 10, top: 8, bottom: 8 });
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .backgroundColor('#0E1525');
  }

  private async closeLocally(id: string): Promise<void> {
    try {
      await this.coordinator.close(id, false);
    } catch (error) {
      console.error(`Could not close local session tab: ${errorText(error)}`);
    }
  }
}

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}
