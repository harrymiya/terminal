import { TerminalSessionState } from '../session/TerminalSessionState';
import { SessionCoordinator } from '../session/SessionCoordinator';

@Component
export struct SessionTabs {
  @ObjectLink sessions: TerminalSessionState[];
  @Prop activeId: string = '';
  @Prop coordinator: SessionCoordinator;

  build() {
    Scroll() {
      Row({ space: 4 }) {
        ForEach(this.sessions, (session: TerminalSessionState) => {
          Row({ space: 2 }) {
            Button() {
              Text(`${session.unread ? '● ' : ''}${session.task.displayName}`)
                .fontSize(10)
                .fontColor(this.activeId === session.task.id ? '#28D7D0' : '#CBD5E5')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .textAlign(TextAlign.Start);
            }
              .height(28)
              .constraintSize({ maxWidth: 142 })
              .backgroundColor(this.activeId === session.task.id ? '#17394A' : '#172237')
              .onClick((): void => this.coordinator.focus(session.task.id));
            Button() {
              Text('×').fontSize(15).fontColor('#9FB0C8').width('100%').height('100%')
                .textAlign(TextAlign.Center);
            }
            .width(25)
            .height(28)
            .padding(0)
            .backgroundColor('#172237')
            .onClick((): void => { void this.closeLocally(session.task.id); });
          }
          .padding({ left: 3, right: 3, top: 1, bottom: 1 })
          .borderRadius(8)
          .backgroundColor(this.activeId === session.task.id ? '#17394A' : '#111A2B');
        }, (session: TerminalSessionState): string => session.task.id);
      }
      .padding({ left: 6, right: 6, top: 3, bottom: 3 });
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
