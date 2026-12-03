import { common } from '@kit.AbilityKit';
import { TerminalCanvas, TerminalCanvasCallbacks } from '../terminal/TerminalCanvas';
import { TerminalInputBar, TerminalInputCallbacks } from '../terminal/TerminalInputBar';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { SessionCoordinator } from '../session/SessionCoordinator';
import { TerminalSnapshot } from '../terminal/TerminalTypes';
import { SystemShare } from '../files/SystemShare';
import { QuotaWindow } from '../model/Models';
import { localStore } from '../storage/LocalStore';

@Component
export struct TerminalTile {
  @Prop session: TerminalSessionState;
  @Prop coordinator: SessionCoordinator;
  @Prop compact: boolean = false;
  @State private selectionText: string = '';
  @State private shareError: string = '';
  @State private statusText: string = '';
  @State private autoConfirmSeconds: number = 0;
  @State private quotaWindows: QuotaWindow[] = [];
  @State private terminalFontSize: number = 13;
  @State private imeEnterSends: boolean = true;
  @State private snapshot: TerminalSnapshot = {
    columns: 80, rows: 24, screen: [], scrollback: [], scrollbackBase: 0,
    cursor: { column: 0, row: 0, visible: true }, alternateScreen: false
  };
  private unsubscribe: (() => void) | undefined = undefined;
  private readonly canvasCallbacks: TerminalCanvasCallbacks = new TerminalCanvasCallbacks();
  private readonly inputCallbacks: TerminalInputCallbacks = new TerminalInputCallbacks();

  aboutToAppear(): void {
    this.canvasCallbacks.onViewportChange = (columns: number, rows: number): void => {
      void this.coordinator.resize(this.session.task.id, columns, rows);
    };
    this.canvasCallbacks.onSelectionChange = (text: string): void => { this.selectionText = text; };
    this.canvasCallbacks.onSend = (text: string): void => { void this.send(text); };
    this.canvasCallbacks.onPageScroll = (up: boolean): void => { void this.send(up ? '\u001b[5~' : '\u001b[6~'); };
    this.canvasCallbacks.onCopy = (_text: string): void => { this.selectionText = ''; };
    this.canvasCallbacks.onClipboardNotice = (notice: string): void => { this.session.setStatus(notice, this.session.connectionState); };
    this.inputCallbacks.onSend = (text: string): void => { void this.send(text); };
    this.inputCallbacks.onCopied = (_text: string): void => { this.selectionText = ''; };
    this.inputCallbacks.onSelectionClear = (): void => { this.selectionText = ''; };
    this.inputCallbacks.onPageScroll = (up: boolean): void => { void this.send(up ? '\u001b[5~' : '\u001b[6~'); };
    this.unsubscribe = this.session.subscribe((): void => {
      this.snapshot = this.session.snapshot;
      this.statusText = this.session.status;
      this.autoConfirmSeconds = this.session.autoConfirmRemainingSeconds;
      this.quotaWindows = this.session.quotaWindows.slice();
    });
    void this.loadTerminalSettings();
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  build() {
    Column({ space: 5 }) {
      Row({ space: 5 }) {
        Column({ space: 2 }) {
          Text(this.session.task.displayName)
            .fontSize(this.compact ? 12 : 14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#E9EFF8')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          Text(this.autoConfirmSeconds > 0 ? `自动确认倒计时 ${this.autoConfirmSeconds}s` : this.statusText)
            .fontSize(10)
            .fontColor(this.session.connectionState === 'connected' ? '#52C8A0' : '#E4B36A')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start);
        if (this.selectionText.length > 0) {
          Button('分享选中文本').fontSize(10).height(30).onClick((): void => { void this.shareSelection(); });
        }
        if (this.compact) {
          Button('激活').fontSize(10).height(30).onClick((): void => this.coordinator.focus(this.session.task.id));
        }
        if (this.session.connectionState === 'disconnected') {
          Button('重连').fontSize(10).height(30).onClick((): void => { void this.coordinator.reconnect(this.session.task.id); });
        }
        Button('关闭标签')
          .fontSize(10)
          .height(30)
          .onClick((): void => { void this.closeSession(false); });
        Button('结束远端')
          .fontSize(10)
          .height(30)
          .fontColor('#F2A6A6')
          .onClick((): void => this.confirmRemoteTermination());
      }
      .width('100%');

      TerminalCanvas({
        buffer: this.session.buffer,
        snapshot: this.snapshot,
        selectedText: this.selectionText,
        callbacks: this.canvasCallbacks,
        fontSize: this.compact ? Math.max(9, this.terminalFontSize - 2) : this.terminalFontSize
      })
        .width('100%')
        .layoutWeight(1)
        .border({ width: 1, color: '#293952', radius: 8 });

      if (this.quotaWindows.length > 0) {
        Text(this.quotaSummary()).fontSize(9).fontColor('#91A4C0').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%');
      }
      TerminalInputBar({ buffer: this.session.buffer, selectionText: this.selectionText,
        imeEnterSends: this.imeEnterSends, callbacks: this.inputCallbacks });
      if (this.shareError.length > 0) Text(this.shareError).fontSize(10).fontColor('#F1A2A2');
    }
    .width('100%')
    .height('100%')
    .padding(7)
    .backgroundColor('#0D1422')
    .border({ width: 1, color: '#24344B', radius: 10 });
  }

  private async send(text: string): Promise<void> {
    try {
      await this.coordinator.send(this.session.task.id, text);
    } catch (error) {
      this.session.setStatus(`未发送 · ${errorText(error)}`, 'disconnected');
    }
  }

  private async loadTerminalSettings(): Promise<void> {
    try {
      const settings = await localStore.loadAccountSettings(localStore.activeAccountName());
      this.terminalFontSize = Math.min(28, Math.max(9, settings.terminalFontSize));
      this.imeEnterSends = settings.imeEnterSends;
    } catch (error) {
      console.warn(`Terminal preferences unavailable: ${errorText(error)}`);
    }
  }

  private quotaSummary(): string {
    return this.quotaWindows.map((window: QuotaWindow): string => {
      const name: string = window.minutes >= 10000 ? '周' : `${Math.round(window.minutes / 60)}h`;
      const reset: string = window.resetsAt === undefined ? '' : ` · 重置 ${formatReset(window.resetsAt)}`;
      return `${name} 剩余 ${window.remainingPercent}%${reset}`;
    }).join('　');
  }

  private async shareSelection(): Promise<void> {
    if (this.selectionText.length === 0) return;
    try {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await SystemShare.shareText(context, this.selectionText);
      this.shareError = '';
    } catch (error) {
      this.shareError = errorText(error);
    }
  }

  private async closeSession(terminateRemote: boolean): Promise<void> {
    try {
      await this.coordinator.close(this.session.task.id, terminateRemote);
    } catch (error) {
      this.session.setStatus(`远端结束失败 · ${errorText(error)}`, 'connected');
    }
  }

  private confirmRemoteTermination(): void {
    AlertDialog.show({
      title: '结束远端会话？',
      message: `这会终止 ${this.session.task.displayName} 对应的远端 tmux 会话。仅关闭本地标签请使用“关闭标签”。`,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '结束远端',
        fontColor: '#D75A5A',
        action: (): void => { void this.closeSession(true); }
      }
    });
  }
}

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}

function formatReset(value: number): string {
  const date: Date = new Date(value < 1000000000000 ? value * 1000 : value);
  return `${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')} ` +
    `${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`;
}
