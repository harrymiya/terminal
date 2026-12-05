import { common } from '@kit.AbilityKit';
import { TerminalCanvas, TerminalCanvasCallbacks } from '../terminal/TerminalCanvas';
import { resizeViewportBuffer } from '../terminal/TerminalViewport';
import { TerminalInputBar, TerminalInputCallbacks } from '../terminal/TerminalInputBar';
import { CodexQuotaBatteries } from './CodexQuotaBatteries';
import { TerminalSessionState } from '../session/TerminalSessionState';
import { SessionCoordinator } from '../session/SessionCoordinator';
import { SystemShare } from '../files/SystemShare';
import { WorkspacePageCallbacks } from './WorkspaceCallbacks';
import { QuotaWindow } from '../model/Models';
import { localStore } from '../storage/LocalStore';
import { readTerminalClipboard, TerminalClipboardReadResult, writeTerminalClipboard } from '../terminal/TerminalClipboard';
import { codexQuotaSummary, quotaKind } from '../settings/QuotaPolicy';
import { TerminalInputBatcher } from '../terminal/TerminalInputBatcher';

@Component
export struct TerminalTile {
  @ObjectLink session: TerminalSessionState;
  @Prop coordinator: SessionCoordinator;
  @Prop compact: boolean = false;
  @Prop workspaceCallbacks: WorkspacePageCallbacks = new WorkspacePageCallbacks();
  @State private selectionText: string = '';
  @State private shareError: string = '';
  @State private terminalFontSize: number = 11;
  @State private sendFeedback: string = '';
  @State private imeEnterSends: boolean = true;
  @State private imeVisible: boolean = false;
  @State private imeCtrlArmed: boolean = false;
  @State private imeAltArmed: boolean = false;
  @State private imeShiftArmed: boolean = false;
  @State private quickKeysVisible: boolean = false;
  @State private clipboardNotice: string = '';
  private readonly canvasCallbacks: TerminalCanvasCallbacks = new TerminalCanvasCallbacks();
  private readonly inputCallbacks: TerminalInputCallbacks = new TerminalInputCallbacks();
  private sendFeedbackTimer: number = -1;
  private viewportResizeSequence: number = 0;
  private inputBatcher: TerminalInputBatcher | undefined = undefined;

  aboutToAppear(): void {
    this.inputBatcher = new TerminalInputBatcher((text: string): void => { void this.send(text); });
    this.canvasCallbacks.onRequestInput = (): void => this.requestTerminalInput();
    this.canvasCallbacks.onSelectionChange = (text: string): void => { this.selectionText = text; };
    this.canvasCallbacks.onSend = (text: string): void => this.queueTerminalInput(text);
    this.canvasCallbacks.onPageScroll = (up: boolean): void => { void this.send(up ? '\u001b[5~' : '\u001b[6~'); };
    this.canvasCallbacks.onCopy = (_text: string): void => { this.selectionText = ''; };
    this.canvasCallbacks.onClipboardNotice = (notice: string): void => { this.clipboardNotice = notice; };
    this.inputCallbacks.onSend = (text: string): void => { void this.send(text); };
    this.inputCallbacks.onCopied = (_text: string): void => { this.selectionText = ''; };
    this.inputCallbacks.onSelectionClear = (): void => { this.selectionText = ''; };
    this.inputCallbacks.onPageScroll = (up: boolean): void => { void this.send(up ? '\u001b[5~' : '\u001b[6~'); };
    this.inputCallbacks.onPaste = (): void => { void this.pasteFromClipboard(); };
    this.inputCallbacks.onModifiersChanged = (ctrl: boolean, alt: boolean, shift: boolean): void => {
      this.imeCtrlArmed = ctrl;
      this.imeAltArmed = alt;
      this.imeShiftArmed = shift;
    };
    void this.loadTerminalSettings();
  }

  aboutToDisappear(): void {
    if (this.sendFeedbackTimer >= 0) clearTimeout(this.sendFeedbackTimer);
    this.sendFeedbackTimer = -1;
    this.inputBatcher?.dispose();
    this.inputBatcher = undefined;
  }

  private canvasCallbacksForBuild(): TerminalCanvasCallbacks {
    this.canvasCallbacks.onViewportChange = (columns: number, rows: number): void => {
      const sequence: number = ++this.viewportResizeSequence;
      void this.coordinator.resize(this.session.task.id, columns, rows).then((): void => {
        this.syncVisibleViewport(sequence, columns, rows);
      }).catch((error: Object): void => {
        this.syncVisibleViewport(sequence, columns, rows);
        console.error(`Terminal viewport resize failed: ${error instanceof Error ? error.message : String(error)}`);
      });
    };
    this.canvasCallbacks.onInputConsumed = (): void => {
      this.imeCtrlArmed = false;
      this.imeAltArmed = false;
      this.imeShiftArmed = false;
      this.inputCallbacks.onModifiersChanged(false, false, false);
    };
    return this.canvasCallbacks;
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 3 }) {
        Column({ space: 1 }) {
          Text(this.session.task.displayName)
            .fontSize(this.compact ? 9 : 10)
            .fontWeight(FontWeight.Medium)
            .fontColor('#E9EFF8')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          Text(this.session.autoConfirmRemainingSeconds > 0 ?
            `自动确认倒计时 ${this.session.autoConfirmRemainingSeconds}s` :
            (this.sendFeedback.length > 0 ? this.sendFeedback :
              (this.clipboardNotice.length > 0 ? this.clipboardNotice :
                (this.session.remoteAutoConfirmError.length > 0 ? `远端监工异常 · ${this.session.remoteAutoConfirmError}` :
                  (this.session.remoteAutoConfirmReady ? this.session.remoteAutoConfirmStatus : this.session.status)))))
            .fontSize(7)
            .fontColor(this.session.connectionState === 'connected' ? '#52C8A0' : '#E4B36A')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start);
        if (this.hasQuotaInfo()) {
          if (quotaKind(this.session.task.agent.command) === 'codex') {
            CodexQuotaBatteries({ windows: this.session.quotaWindows,
              connected: this.session.connectionState === 'connected', loading: this.session.quotaLoading,
              compact: true });
          } else {
            Text(this.quotaSummary()).fontSize(7).fontColor('#91A4C0').maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis });
          }
        }
        if (this.selectionText.length > 0) {
          this.iconButton('↗', '#D8E1EF', (): void => { void this.shareSelection(); });
          this.iconButton('⧉', '#D8E1EF', (): void => { void this.copySelection(); });
        }
        this.iconButton('⌨', '#D8E1EF', (): void => this.toggleSystemKeyboard(), this.imeVisible);
        this.iconButton('⌗', '#D8E1EF', (): void => {
          this.quickKeysVisible = !this.quickKeysVisible;
        }, this.quickKeysVisible);
        this.iconButton('▣', '#D8E1EF', (): void => { void this.pasteFromClipboard(); });
        if (this.compact) {
          this.iconButton('⛶', '#D8E1EF', (): void => this.workspaceCallbacks.onToggleMaximize(this.session.task.id));
        }
        if (this.session.connectionState === 'disconnected') {
          this.iconButton('↻', '#D8E1EF', (): void => { void this.coordinator.reconnect(this.session.task.id); });
        }
        this.iconButton('×', '#D8E1EF', (): void => { void this.closeSession(false); });
        this.iconButton('■', '#F2A6A6', (): void => this.confirmRemoteTermination());
      }
      .width('100%')
      .height(22)
      .alignItems(VerticalAlign.Center);

      TerminalCanvas({
        buffer: this.session.buffer,
        snapshot: this.session.snapshot,
        selectedText: this.selectionText,
        callbacks: this.canvasCallbacksForBuild(),
        fontSize: Math.max(8, this.terminalFontSize - (this.compact ? 4 : 2)),
        allowRemoteResize: !this.quickKeysVisible,
        imeVisible: this.imeVisible,
        imeEnterSends: this.imeEnterSends,
        inputId: `terminal-ime-input-${this.session.task.id}`,
        ctrlArmed: this.imeCtrlArmed,
        altArmed: this.imeAltArmed,
        shiftArmed: this.imeShiftArmed
      })
        .width('100%')
        .layoutWeight(1)
        .border({ width: 1, color: '#293952', radius: 4 });

      if (this.quickKeysVisible || this.clipboardNotice.length > 0) {
        TerminalInputBar({ buffer: this.session.buffer, selectionText: this.selectionText,
          quickKeysVisible: this.quickKeysVisible, clipboardNotice: this.clipboardNotice,
          ctrlArmed: this.imeCtrlArmed, altArmed: this.imeAltArmed, shiftArmed: this.imeShiftArmed,
          callbacks: this.inputCallbacks });
      }
      if (this.shareError.length > 0) Text(this.shareError).fontSize(10).fontColor('#F1A2A2');
    }
    .width('100%')
    .height('100%')
    .padding(0)
    .backgroundColor('#0D1422')
    .border({ width: 1, color: '#24344B', radius: 10 });
  }

  @Builder
  private iconButton(icon: string, color: string, action: () => void, active: boolean = false) {
    Button() {
      Text(icon).fontSize(icon === '■' ? 8 : 10).fontColor(color).width('100%').height('100%')
        .textAlign(TextAlign.Center);
    }
    .width(18)
    .height(18)
    .padding(0)
    .backgroundColor(active ? '#27453F' : (icon === '■' ? '#2B1A24' : '#172236'))
    .border({ width: 1, color: active ? '#28D7D0' : '#26364D', radius: 3 })
    .onClick(action);
  }

  private async copySelection(): Promise<void> {
    if (this.selectionText.length === 0) return;
    await writeTerminalClipboard(this.selectionText);
    this.selectionText = '';
  }

  private async pasteFromClipboard(): Promise<void> {
    const result: TerminalClipboardReadResult = await readTerminalClipboard(this);
    if (!result.permissionGranted) {
      this.clipboardNotice = '剪贴板读取未授权，请在系统设置中允许后重试。';
      return;
    }
    this.clipboardNotice = '';
    if (result.text.length > 0) {
      await this.send(this.session.buffer.pasteSequence(result.text));
    }
  }

  private toggleSystemKeyboard(): void {
    this.imeVisible = !this.imeVisible;
    if (this.imeVisible) this.focusTerminalInput();
    else this.getUIContext().getFocusController().clearFocus();
  }

  private requestTerminalInput(): void {
    this.quickKeysVisible = false;
    this.imeVisible = true;
    this.focusTerminalInput();
  }

  private focusTerminalInput(): void {
    const inputId: string = `terminal-ime-input-${this.session.task.id}`;
    setTimeout((): void => this.getUIContext().getFocusController().requestFocus(inputId), 120);
  }

  private async send(text: string): Promise<void> {
    const submitted: boolean = text.indexOf('\r') >= 0 || text.indexOf('\n') >= 0;
    if (submitted) {
      this.sendFeedback = '正在发送…';
      if (this.sendFeedbackTimer >= 0) clearTimeout(this.sendFeedbackTimer);
      this.sendFeedbackTimer = -1;
    }
    try {
      await this.coordinator.send(this.session.task.id, text);
      if (submitted) this.showSendFeedback('已发送到远端');
    } catch (error) {
      if (submitted) this.showSendFeedback('发送失败');
      if (this.session.connectionState === 'connected') {
        this.session.setRemoteAutoConfirmStatus('远端输入未发送', this.session.remoteAutoConfirmReady, errorText(error));
      } else {
        this.session.setStatus(`未发送 · ${errorText(error)}`, 'disconnected');
      }
    }
  }

  private queueTerminalInput(text: string): void {
    if (this.inputBatcher === undefined) {
      void this.send(text);
      return;
    }
    this.inputBatcher.enqueue(text);
  }

  private showSendFeedback(message: string): void {
    if (this.sendFeedbackTimer >= 0) clearTimeout(this.sendFeedbackTimer);
    this.sendFeedback = message;
    this.sendFeedbackTimer = setTimeout((): void => {
      this.sendFeedback = '';
      this.sendFeedbackTimer = -1;
    }, 2500);
  }

  private async loadTerminalSettings(): Promise<void> {
    try {
      const settings = await localStore.loadAccountSettings(localStore.activeAccountName());
      this.terminalFontSize = Math.min(28, Math.max(8, settings.terminalFontSize));
      this.imeEnterSends = settings.imeEnterSends;
    } catch (error) {
      console.warn(`Terminal preferences unavailable: ${errorText(error)}`);
    }
  }

  private quotaSummary(): string {
    const codex: string | undefined = codexQuotaSummary(this.session.task.agent.command,
      this.session.quotaWindows, this.session.connectionState === 'connected', this.session.quotaLoading);
    if (codex !== undefined) return codex;
    return this.session.quotaWindows.map((window: QuotaWindow): string => {
      const name: string = window.minutes >= 10000 ? '周' : `${Math.round(window.minutes / 60)}h`;
      const reset: string = window.resetsAt === undefined ? '' : ` · 重置 ${formatReset(window.resetsAt)}`;
      return `${name} 剩余 ${window.remainingPercent}%${reset}`;
    }).join('　');
  }

  private hasQuotaInfo(): boolean {
    return this.session.quotaWindows.length > 0 || quotaKind(this.session.task.agent.command) === 'codex';
  }

  private syncVisibleViewport(sequence: number, columns: number, rows: number): void {
    if (sequence !== this.viewportResizeSequence) return;
    this.session.snapshot = resizeViewportBuffer(this.session.buffer, columns, rows);
    this.session.notifyChanged();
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
