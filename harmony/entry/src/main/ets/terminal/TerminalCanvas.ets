import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { dispatchCtrlC } from './TerminalInputBar';
import { TerminalBuffer, terminalColor } from './TerminalBuffer';
import { readTerminalClipboard, TerminalClipboardReadResult, writeTerminalClipboard } from './TerminalClipboard';
import { TerminalCell, TerminalPoint, TerminalRow, TerminalSelectionRange, TerminalSnapshot } from './TerminalTypes';
import { TerminalSelection } from './TerminalSelection';
import { TerminalScrollState } from './TerminalScrollState';
import { measureTerminalViewport } from './TerminalViewport';
import { CommittedTerminalEdit, committedTerminalEdit, HardwareTerminalTextEdit, hardwareTerminalTextEdit,
  terminalVisibleRowRange } from './TerminalRenderPolicy';
import { DARK_TEXT_INPUT } from '../components/DarkTextInputModifier';

export class TerminalCanvasCallbacks {
  onViewportChange: (columns: number, rows: number) => void = (_columns: number, _rows: number): void => {};
  onRequestInput: () => void = (): void => {};
  onSelectionChange: (text: string) => void = (_text: string): void => {};
  onSend: (text: string) => void = (_text: string): void => {};
  onPageScroll: (up: boolean) => void = (_up: boolean): void => {};
  onCopy: (text: string) => void = (_text: string): void => {};
  onClipboardNotice: (text: string) => void = (_text: string): void => {};
  onInputConsumed: () => void = (): void => {};
}

@Component
export struct TerminalCanvas {
  @Prop buffer: TerminalBuffer = new TerminalBuffer();
  @Prop @Watch('renderCanvas') snapshot: TerminalSnapshot = {
    columns: 80, rows: 24, screen: [], scrollback: [], scrollbackBase: 0,
    cursor: { column: 0, row: 0, visible: true }, alternateScreen: false
  };
  @Prop @Watch('selectedTextChanged') selectedText: string = '';
  @Prop callbacks: TerminalCanvasCallbacks = new TerminalCanvasCallbacks();
  @Prop @Watch('terminalPresentationChanged') fontSize: number = 11;
  @Prop @Watch('terminalPresentationChanged') allowRemoteResize: boolean = true;
  @Prop @Watch('imeVisibilityChanged') imeVisible: boolean = false;
  @Prop imeEnterSends: boolean = true;
  @Prop inputId: string = 'terminal-ime-input';
  @Prop ctrlArmed: boolean = false;
  @Prop altArmed: boolean = false;
  @Prop shiftArmed: boolean = false;
  @State private imeValue: string = '';
  private committedImeValue: string = '';
  private hardwareKeyboardActive: boolean = false;
  private hardwareInputValue: string = '';
  private ignoreEmptyImeEcho: boolean = false;
  private focusRestoreTimer: number = -1;
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D();
  private selection: TerminalSelection = new TerminalSelection((): TerminalRow[] => this.displayRows());
  private scrollState: TerminalScrollState = new TerminalScrollState();
  private areaWidth: number = 0;
  private areaHeight: number = 0;
  private cellWidth: number = 8;
  private lineHeight: number = 19.5;
  private viewportColumns: number = 80;
  private viewportRows: number = 24;
  private touchStartX: number = 0;
  private touchStartY: number = 0;
  private lastTouchY: number = 0;
  private isSelecting: boolean = false;
  private touchMoved: boolean = false;
  private longPressTimer: number = -1;
  private viewportResizeTimer: number = -1;
  private pendingColumns: number = 80;
  private pendingRows: number = 24;
  private cachedRowsSnapshot: TerminalSnapshot | undefined = undefined;
  private cachedRows: TerminalRow[] = [];

  build() {
    Stack() {
      Canvas(this.context)
        .width('100%')
        .height('100%')
        .backgroundColor('#070B10')
        .focusable(true)
        .focusOnTouch(true)
        .onReady((): void => {
          this.renderCanvas();
          this.queueViewportResize();
        })
        .onAreaChange((_oldArea: Area, newArea: Area): void => this.updateArea(newArea))
        .onTouch((event: TouchEvent): void => this.handleTouch(event))
        .onKeyEvent((event: KeyEvent): void => this.handleKeyEvent(event));
      // A one-pixel transparent editor lets the system IME write directly into the terminal stream.
      TextInput({ text: this.imeValue, placeholder: '' }).attributeModifier(DARK_TEXT_INPUT)
        .id(this.inputId)
        .width(1)
        .height(1)
        .opacity(0.01)
        .position({ x: 0, y: 0 })
        .padding(0)
        .onChange((value: string, previewText?: PreviewText): void => this.handleImeChange(value, previewText))
        .onSubmit((): void => this.submitIme())
        .onKeyEvent((event: KeyEvent): void => this.handleKeyEvent(event));
    }
    .width('100%')
    .height('100%');
  }

  private renderCanvas(): void {
    if (this.areaWidth <= 0 || this.areaHeight <= 0) return;
    const context: CanvasRenderingContext2D = this.context;
    context.clearRect(0, 0, this.areaWidth, this.areaHeight);
    context.fillStyle = '#070B10';
    context.fillRect(0, 0, this.areaWidth, this.areaHeight);
    // Canvas accepts the generic monospace family; unsupported named families fall
    // back to a proportional font and leave visible gaps between terminal cells.
    context.font = `${this.fontSize}vp monospace`;
    context.textBaseline = 'alphabetic';
    const metrics = measureTerminalViewport(this.areaWidth, this.areaHeight, this.fontSize,
      context.measureText('M').width, context.measureText('中').width);
    this.cellWidth = metrics.cellWidth;
    this.lineHeight = metrics.lineHeight;
    this.viewportColumns = metrics.columns;
    this.viewportRows = metrics.rows;

    const rows: TerminalRow[] = this.displayRows();
    const firstRow: number = this.scrollState.firstVisibleRow(rows.length, this.viewportRows);
    const visibleRows = terminalVisibleRowRange(rows.length, firstRow, this.viewportRows + 1);
    const lastRow: number = visibleRows.last;
    const selected: TerminalSelectionRange | undefined = this.selection.getRange();
    for (let rowIndex = firstRow; rowIndex < lastRow; rowIndex++) {
      const screenRow: number = rowIndex - firstRow;
      const y: number = screenRow * this.lineHeight;
      const row: TerminalRow = rows[rowIndex];
      for (let column = 0; column < Math.min(row.length, this.viewportColumns); column++) {
        const cell: TerminalCell = row[column];
        if (cell.background !== 0) {
          context.fillStyle = terminalColor(cell.background);
          context.fillRect(column * this.cellWidth, y, this.cellWidth, this.lineHeight);
        }
        if (selected !== undefined && isSelected(selected, rowIndex, column)) {
          context.fillStyle = '#315F83';
          context.fillRect(column * this.cellWidth, y, this.cellWidth, this.lineHeight);
        }
        if (cell.text.length > 0 && cell.text !== ' ') {
          context.fillStyle = terminalColor(cell.foreground);
          context.fillText(cell.text, column * this.cellWidth, y + this.lineHeight * 0.78);
        }
      }
    }

    const cursorRow: number = this.snapshot.scrollback.length + this.snapshot.cursor.row;
    const cursorY: number = (cursorRow - firstRow) * this.lineHeight;
    const cursorX: number = this.snapshot.cursor.column * this.cellWidth;
    if (selected === undefined && this.snapshot.cursor.visible && cursorRow >= firstRow &&
      cursorRow < lastRow && cursorX < this.areaWidth) {
      context.fillStyle = '#28D7D0';
      context.globalAlpha = 0.72;
      context.fillRect(cursorX, cursorY, this.cellWidth, this.lineHeight);
      context.globalAlpha = 1;
      const cursorCell: TerminalCell | undefined = this.snapshot.screen[this.snapshot.cursor.row]?.[this.snapshot.cursor.column];
      if (cursorCell !== undefined && cursorCell.text.trim().length > 0) {
        context.fillStyle = '#07111A';
        context.fillText(cursorCell.text, cursorX, cursorY + this.lineHeight * 0.78);
      }
    }
  }

  aboutToDisappear(): void {
    this.cancelLongPress();
    this.cancelViewportResize();
    if (this.focusRestoreTimer >= 0) clearTimeout(this.focusRestoreTimer);
    this.focusRestoreTimer = -1;
  }

  private updateArea(area: Area): void {
    this.areaWidth = parseDimension(area.width);
    this.areaHeight = parseDimension(area.height);
    this.renderCanvas();
    this.queueViewportResize();
  }

  private terminalPresentationChanged(): void {
    this.renderCanvas();
    this.queueViewportResize();
  }

  private queueViewportResize(): void {
    if (this.areaWidth <= 0 || this.areaHeight <= 0) return;
    const context: CanvasRenderingContext2D = this.context;
    context.font = `${this.fontSize}vp monospace`;
    const metrics = measureTerminalViewport(this.areaWidth, this.areaHeight, this.fontSize,
      context.measureText('M').width, context.measureText('中').width);
    this.viewportColumns = metrics.columns;
    this.viewportRows = metrics.rows;
    if (!this.allowRemoteResize) {
      this.cancelViewportResize();
      return;
    }
    if (metrics.columns === this.snapshot.columns && metrics.rows === this.snapshot.rows) {
      this.cancelViewportResize();
      return;
    }
    if (metrics.columns === this.pendingColumns && metrics.rows === this.pendingRows && this.viewportResizeTimer >= 0) return;
    this.pendingColumns = metrics.columns;
    this.pendingRows = metrics.rows;
    this.cancelViewportResize();
    this.viewportResizeTimer = setTimeout((): void => {
      this.viewportResizeTimer = -1;
      if (!this.allowRemoteResize ||
        (this.pendingColumns === this.snapshot.columns && this.pendingRows === this.snapshot.rows)) return;
      this.callbacks.onViewportChange(this.pendingColumns, this.pendingRows);
    }, 160);
  }

  private cancelViewportResize(): void {
    if (this.viewportResizeTimer < 0) return;
    clearTimeout(this.viewportResizeTimer);
    this.viewportResizeTimer = -1;
  }

  private selectedTextChanged(): void {
    if (this.selectedText.length === 0 && this.selection.getRange() !== undefined) {
      this.selection.clear();
      this.renderCanvas();
    }
  }

  private handleKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) return;
    const controlPressed: boolean = event.getModifierKeyState?.(['Ctrl']) === true;
    if (controlPressed && event.keyCode === KeyCode.KEYCODE_C) {
      const selectedText: string = this.selection.finish();
      dispatchCtrlC(selectedText, (text: string): void => {
        this.copyToClipboard(text);
        this.callbacks.onCopy(text);
      }, (text: string): void => this.callbacks.onSend(text));
      event.stopPropagation();
    } else if (controlPressed && event.keyCode === KeyCode.KEYCODE_V) {
      this.pasteFromClipboard();
      event.stopPropagation();
    } else if (event.keySource === KeySource.Keyboard) {
      this.handleHardwareKeyEvent(event, controlPressed);
    }
  }

  private handleHardwareKeyEvent(event: KeyEvent, controlPressed: boolean): void {
    if (event.keyCode === KeyCode.KEYCODE_ENTER) return;
    const altPressed: boolean = event.getModifierKeyState?.(['Alt']) === true;
    const shiftPressed: boolean = event.getModifierKeyState?.(['Shift']) === true;
    if (event.keyCode === KeyCode.KEYCODE_DEL) {
      this.beginHardwareKeyboardInput();
      this.applyHardwareTextEdit(hardwareTerminalTextEdit(this.hardwareInputValue, '', true, false, altPressed));
      event.stopPropagation();
      return;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_UP || event.keyCode === KeyCode.KEYCODE_DPAD_DOWN ||
      event.keyCode === KeyCode.KEYCODE_DPAD_LEFT || event.keyCode === KeyCode.KEYCODE_DPAD_RIGHT) {
      const direction: string = event.keyCode === KeyCode.KEYCODE_DPAD_UP ? 'A' :
        (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN ? 'B' :
          (event.keyCode === KeyCode.KEYCODE_DPAD_RIGHT ? 'C' : 'D'));
      this.callbacks.onSend(this.buffer.cursorSequence(direction, controlPressed, altPressed, shiftPressed));
      this.beginHardwareKeyboardInput();
      event.stopPropagation();
      return;
    }
    if (event.keyCode === KeyCode.KEYCODE_TAB) {
      const tab: string = controlPressed ? '\u001b[Z' : '\t';
      this.callbacks.onSend(altPressed ? `\u001b${tab}` : tab);
      this.beginHardwareKeyboardInput();
      event.stopPropagation();
      return;
    }
    let inputText: string = '';
    if (event.keyCode === KeyCode.KEYCODE_SPACE) inputText = ' ';
    else {
      const unicode: number = event.unicode ?? 0;
      if (unicode >= 0x21 && unicode <= 0x7e) inputText = String.fromCharCode(unicode);
      else if (event.keyText.length === 1) {
        const keyCode: number = event.keyText.charCodeAt(0);
        if (keyCode >= 0x21 && keyCode <= 0x7e) inputText = event.keyText;
      }
    }
    if (inputText.length === 0) return;
    this.beginHardwareKeyboardInput();
    this.applyHardwareTextEdit(hardwareTerminalTextEdit(this.hardwareInputValue, inputText, false,
      controlPressed, altPressed));
    event.stopPropagation();
  }

  private applyHardwareTextEdit(edit: HardwareTerminalTextEdit): void {
    if (edit.sendText.length > 0) this.callbacks.onSend(edit.sendText);
    // Keep physical key traffic out of @State: rebuilding the hidden TextInput for every
    // character adds visible latency and can cause Harmony to drop its focus after Enter.
    this.hardwareInputValue = edit.nextInputText;
    if (this.ctrlArmed || this.altArmed || this.shiftArmed) this.callbacks.onInputConsumed();
  }

  private beginHardwareKeyboardInput(): void {
    if (this.hardwareKeyboardActive) return;
    this.hardwareKeyboardActive = true;
    this.hardwareInputValue = this.imeValue;
  }

  private async copyToClipboard(text: string): Promise<void> {
    await writeTerminalClipboard(text);
  }

  private async pasteFromClipboard(): Promise<void> {
    const result: TerminalClipboardReadResult = await readTerminalClipboard(this);
    if (!result.permissionGranted) {
      this.callbacks.onClipboardNotice('剪贴板读取未授权，请在系统设置中允许后重试。');
      return;
    }
    if (result.text.length > 0) this.callbacks.onSend(this.buffer.pasteSequence(result.text));
  }

  private displayRows(): TerminalRow[] {
    if (this.cachedRowsSnapshot === this.snapshot) return this.cachedRows;
    this.cachedRowsSnapshot = this.snapshot;
    this.cachedRows = this.snapshot.alternateScreen ? this.snapshot.screen :
      this.snapshot.scrollback.concat(this.snapshot.screen);
    return this.cachedRows;
  }

  private imeVisibilityChanged(): void {
    if (this.imeVisible) {
      setTimeout((): void => this.getUIContext().getFocusController().requestFocus(this.inputId), 80);
    } else {
      this.hardwareKeyboardActive = false;
      this.hardwareInputValue = '';
      this.getUIContext().getFocusController().clearFocus();
    }
  }

  private handleImeChange(value: string, previewText?: PreviewText): void {
    if (this.hardwareKeyboardActive) return;
    if (this.ignoreEmptyImeEcho && value.length === 0) {
      this.ignoreEmptyImeEcho = false;
      this.imeValue = '';
      this.committedImeValue = '';
      return;
    }
    if (value.length > 0) this.ignoreEmptyImeEcho = false;
    this.imeValue = value;
    const previewOffset: number = previewText === undefined ? -1 : previewText.offset;
    const previewLength: number = previewText === undefined ? 0 : previewText.value.length;
    const edit: CommittedTerminalEdit = committedTerminalEdit(this.committedImeValue, value,
      previewOffset, previewLength);
    this.sendCommittedImeEdit(edit);
    this.committedImeValue = edit.nextCommittedText;
  }

  private sendCommittedImeEdit(edit: CommittedTerminalEdit): void {
    if (edit.deletedCodePoints > 0) {
      this.callbacks.onSend((this.ctrlArmed ? '\b' : '\u007f').repeat(edit.deletedCodePoints));
    }
    if (edit.sendText.length > 0) {
      let outgoing: string = this.shiftArmed ? edit.sendText.toUpperCase() : edit.sendText;
      if (this.ctrlArmed && outgoing.length === 1) {
        const code: number = outgoing.toLowerCase().charCodeAt(0);
        if (code >= 32 && code <= 126) outgoing = String.fromCharCode(code & 0x1f);
      }
      if (this.altArmed) outgoing = `\u001b${outgoing}`;
      this.callbacks.onSend(outgoing);
    }
    if (edit.deletedCodePoints > 0 || edit.sendText.length > 0) this.callbacks.onInputConsumed();
  }

  private submitIme(): void {
    if (!this.hardwareKeyboardActive) {
      const pendingEdit: CommittedTerminalEdit = committedTerminalEdit(this.committedImeValue, this.imeValue);
      this.sendCommittedImeEdit(pendingEdit);
      this.committedImeValue = pendingEdit.nextCommittedText;
    }
    if (this.imeEnterSends) this.callbacks.onSend('\r');
    this.ignoreEmptyImeEcho = true;
    this.imeValue = '';
    this.committedImeValue = '';
    this.hardwareInputValue = '';
    this.callbacks.onInputConsumed();
    if (this.imeVisible) {
      if (this.focusRestoreTimer >= 0) clearTimeout(this.focusRestoreTimer);
      this.focusRestoreTimer = setTimeout((): void => {
        this.focusRestoreTimer = -1;
        this.getUIContext().getFocusController().requestFocus(this.inputId);
      }, 80);
    }
  }

  private handleTouch(event: TouchEvent): void {
    const point = event.type === TouchType.Move && event.changedTouches.length > 0 ? event.changedTouches[0] :
      (event.touches.length > 0 ? event.touches[0] :
        (event.changedTouches.length > 0 ? event.changedTouches[0] : undefined));
    if (point === undefined) return;
    if (event.type === TouchType.Down) {
      this.cancelLongPress();
      this.touchStartX = point.x;
      this.touchStartY = point.y;
      this.lastTouchY = point.y;
      this.isSelecting = false;
      this.touchMoved = false;
      const start: TerminalPoint = this.pointForPosition(point.x, point.y);
      this.longPressTimer = setTimeout((): void => {
        this.selection.begin(start);
        this.isSelecting = true;
        this.renderCanvas();
      }, 460);
      return;
    }
    if (event.type === TouchType.Move) {
      if (this.isSelecting) {
        this.selection.update(this.pointForPosition(point.x, point.y));
        this.renderCanvas();
        return;
      }
      const movedY: number = this.lastTouchY - point.y;
      if (Math.abs(point.y - this.touchStartY) > 12 || Math.abs(point.x - this.touchStartX) > 18) {
        this.touchMoved = true;
        this.cancelLongPress();
      }
      const rowsMoved: number = Math.trunc(movedY / this.lineHeight);
      if (rowsMoved !== 0) {
        const rows: TerminalRow[] = this.displayRows();
        const position: TerminalPoint = this.pointForPosition(point.x, point.y);
        const screenRow: number = position.row - this.snapshot.scrollback.length;
        const wheelSequence: string | undefined = this.buffer.mouseWheelSequence(
          rowsMoved > 0, position.column + 1, screenRow + 1
        );
        if (this.scrollState.isFollowingBottom() && wheelSequence !== undefined) {
          this.callbacks.onSend(wheelSequence);
        } else if (this.scrollState.isFollowingBottom() && this.snapshot.alternateScreen) {
          this.callbacks.onPageScroll(rowsMoved > 0);
        } else {
          // Match wheel-up: a finger moving up reveals older terminal output.
          this.scrollState.scrollRows(-rowsMoved, rows.length, this.viewportRows);
        }
        this.lastTouchY -= rowsMoved * this.lineHeight;
        this.renderCanvas();
      }
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.cancelLongPress();
      this.touchMoved = true;
      this.isSelecting = false;
      this.renderCanvas();
      return;
    }
    if (event.type === TouchType.Up) {
      this.cancelLongPress();
      if (this.isSelecting) {
        this.selection.update(this.pointForPosition(point.x, point.y));
        const text: string = this.selection.finish();
        this.callbacks.onSelectionChange(text);
      } else if (!this.touchMoved && this.selection.getRange() === undefined) {
        this.callbacks.onRequestInput();
        if (this.scrollState.isFollowingBottom()) {
          const terminalPoint: TerminalPoint = this.pointForPosition(point.x, point.y);
          const screenRow: number = terminalPoint.row - this.snapshot.scrollback.length;
          if (screenRow >= 0 && screenRow < this.snapshot.screen.length) {
            const clickSequence: string | undefined = this.buffer.mouseClickSequence(
              terminalPoint.column + 1, screenRow + 1
            );
            if (clickSequence !== undefined) this.callbacks.onSend(clickSequence);
          }
        }
      }
      this.isSelecting = false;
      this.renderCanvas();
    }
  }

  private pointForPosition(x: number, y: number): TerminalPoint {
    const rows: TerminalRow[] = this.displayRows();
    const firstRow: number = this.scrollState.firstVisibleRow(rows.length, this.viewportRows);
    const row: number = firstRow + Math.floor(Math.max(y, 0) / this.lineHeight);
    const column: number = Math.floor(Math.max(x, 0) / this.cellWidth);
    return { row, column };
  }

  private cancelLongPress(): void {
    if (this.longPressTimer >= 0) {
      clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
    }
  }
}

function parseDimension(value: Length): number {
  if (typeof value === 'number') return value;
  if (typeof value !== 'string') return 0;
  const parsed: number = Number.parseFloat(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

function isSelected(range: TerminalSelectionRange, row: number, column: number): boolean {
  if (row < range.start.row || row > range.end.row) return false;
  if (range.start.row === range.end.row) return column >= range.start.column && column <= range.end.column;
  if (row === range.start.row) return column >= range.start.column;
  if (row === range.end.row) return column <= range.end.column;
  return true;
}
