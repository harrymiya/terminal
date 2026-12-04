import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { dispatchCtrlC } from './TerminalInputBar';
import { TerminalBuffer, terminalColor } from './TerminalBuffer';
import { readTerminalClipboard, TerminalClipboardReadResult, writeTerminalClipboard } from './TerminalClipboard';
import { TerminalCell, TerminalPoint, TerminalRow, TerminalSelectionRange, TerminalSnapshot } from './TerminalTypes';
import { TerminalSelection } from './TerminalSelection';
import { TerminalScrollState } from './TerminalScrollState';

export class TerminalCanvasCallbacks {
  onViewportChange: (columns: number, rows: number) => void = (_columns: number, _rows: number): void => {};
  onSelectionChange: (text: string) => void = (_text: string): void => {};
  onSend: (text: string) => void = (_text: string): void => {};
  onPageScroll: (up: boolean) => void = (_up: boolean): void => {};
  onCopy: (text: string) => void = (_text: string): void => {};
  onClipboardNotice: (text: string) => void = (_text: string): void => {};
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
  @Prop @Watch('renderCanvas') fontSize: number = 11;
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

  build() {
    Canvas(this.context)
      .width('100%')
      .height('100%')
      .backgroundColor('#070B10')
      .focusable(true)
      .focusOnTouch(true)
      .onReady((): void => this.renderCanvas())
      .onAreaChange((_oldArea: Area, newArea: Area): void => this.updateArea(newArea))
      .onTouch((event: TouchEvent): void => this.handleTouch(event))
      .onKeyEvent((event: KeyEvent): void => this.handleKeyEvent(event));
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
    this.cellWidth = Math.max(context.measureText('M').width, this.fontSize * 0.5, 1);
    this.lineHeight = Math.max(this.fontSize * 1.35, 11);
    const nextColumns: number = Math.min(Math.max(Math.floor(this.areaWidth / this.cellWidth), 24), 200);
    const nextRows: number = Math.min(Math.max(Math.floor(this.areaHeight / this.lineHeight), 8), 100);
    if (nextColumns !== this.viewportColumns || nextRows !== this.viewportRows) {
      this.viewportColumns = nextColumns;
      this.viewportRows = nextRows;
      this.callbacks.onViewportChange(nextColumns, nextRows);
    }

    const rows: TerminalRow[] = this.displayRows();
    const firstRow: number = this.scrollState.firstVisibleRow(rows.length, this.viewportRows);
    const lastRow: number = Math.min(rows.length, firstRow + this.viewportRows + 1);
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

  private updateArea(area: Area): void {
    this.areaWidth = parseDimension(area.width);
    this.areaHeight = parseDimension(area.height);
    this.renderCanvas();
  }

  private selectedTextChanged(): void {
    if (this.selectedText.length === 0 && this.selection.getRange() !== undefined) {
      this.selection.clear();
      this.renderCanvas();
    }
  }

  private handleKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down || event.getModifierKeyState?.(['Ctrl']) !== true) return;
    if (event.keyCode === KeyCode.KEYCODE_C) {
      const selectedText: string = this.selection.finish();
      dispatchCtrlC(selectedText, (text: string): void => {
        this.copyToClipboard(text);
        this.callbacks.onCopy(text);
      }, (text: string): void => this.callbacks.onSend(text));
      event.stopPropagation();
    } else if (event.keyCode === KeyCode.KEYCODE_V) {
      this.pasteFromClipboard();
      event.stopPropagation();
    }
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
    if (this.snapshot.alternateScreen) return this.snapshot.screen;
    return this.snapshot.scrollback.concat(this.snapshot.screen);
  }

  private handleTouch(event: TouchEvent): void {
    const point = event.touches.length > 0 ? event.touches[0] :
      (event.changedTouches.length > 0 ? event.changedTouches[0] : undefined);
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
        } else this.scrollState.scrollRows(rowsMoved, rows.length, this.viewportRows);
        this.lastTouchY -= rowsMoved * this.lineHeight;
        this.renderCanvas();
      }
      return;
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.cancelLongPress();
      if (this.isSelecting) {
        this.selection.update(this.pointForPosition(point.x, point.y));
        const text: string = this.selection.finish();
        this.callbacks.onSelectionChange(text);
      } else if (!this.touchMoved && this.selection.getRange() === undefined && this.scrollState.isFollowingBottom()) {
        const terminalPoint: TerminalPoint = this.pointForPosition(point.x, point.y);
        const screenRow: number = terminalPoint.row - this.snapshot.scrollback.length;
        if (screenRow >= 0 && screenRow < this.snapshot.screen.length) {
          const clickSequence: string | undefined = this.buffer.mouseClickSequence(
            terminalPoint.column + 1, screenRow + 1
          );
          if (clickSequence !== undefined) this.callbacks.onSend(clickSequence);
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
