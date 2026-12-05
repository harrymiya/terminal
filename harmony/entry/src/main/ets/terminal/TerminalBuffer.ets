import util from '@ohos.util';
import { decodeUtf8 } from '../util/Utf8';
import { TerminalCell, TerminalCursor, TerminalRow, TerminalSnapshot } from './TerminalTypes';

interface ScreenState {
  cells: TerminalRow[];
  x: number;
  y: number;
  savedX: number;
  savedY: number;
  foreground: number;
  background: number;
  cursorVisible: boolean;
}

const DEFAULT_FOREGROUND: number = 7;
const DEFAULT_BACKGROUND: number = 0;
export const TERMINAL_SCROLLBACK_LIMIT: number = 5000;

/** VT-style screen state for interactive SSH PTYs. A session owns its buffer independently of its view. */
export class TerminalBuffer {
  private columns: number;
  private rows: number;
  private cells: TerminalRow[];
  private primaryScreen: ScreenState | undefined = undefined;
  private alternateScreen: ScreenState | undefined = undefined;
  private inAlternateScreen: boolean = false;
  private x: number = 0;
  private y: number = 0;
  private savedX: number = 0;
  private savedY: number = 0;
  private foreground: number = DEFAULT_FOREGROUND;
  private background: number = DEFAULT_BACKGROUND;
  private cursorVisible: boolean = true;
  private scrollTop: number = 0;
  private scrollBottom: number;
  private applicationCursorKeys: boolean = false;
  private bracketedPaste: boolean = false;
  private mouseTracking: boolean = false;
  private sgrMouse: boolean = false;
  private autoWrap: boolean = true;
  private wrapPending: boolean = false;
  private originMode: boolean = false;
  private insertMode: boolean = false;
  private parser: number = 0;
  private escape: string = '';
  private pendingHighSurrogate: number = -1;
  private scrollbackRows: TerminalRow[] = [];
  private discardedScrollbackRows: number = 0;
  private currentSnapshot: TerminalSnapshot;
  onAgentTitle: ((title: string) => void) | undefined = undefined;
  onJarvisCommand: ((command: string, payload: string) => void) | undefined = undefined;

  constructor(initialColumns: number = 80, initialRows: number = 32) {
    this.columns = clampInteger(initialColumns, 24, 200);
    this.rows = clampInteger(initialRows, 8, 100);
    this.scrollBottom = this.rows - 1;
    this.cells = createScreen(this.columns, this.rows);
    this.currentSnapshot = this.makeSnapshot();
  }

  isAlternateScreen(): boolean {
    return this.inAlternateScreen;
  }

  pasteSequence(text: string): string {
    if (this.bracketedPaste) return `\u001b[200~${text.replace(/\u001b\[201~/g, '')}\u001b[201~`;
    return text.replace(/\r\n/g, '\r').replace(/\n/g, '\r');
  }

  mouseWheelSequence(up: boolean, column: number, row: number): string | undefined {
    if (!this.mouseTracking) return undefined;
    const button: number = up ? 64 : 65;
    const col: number = clampInteger(column, 1, this.columns);
    const line: number = clampInteger(row, 1, this.rows);
    if (this.sgrMouse) return `\u001b[<${button};${col};${line}M`;
    return `\u001b[M${String.fromCharCode(button + 32)}${String.fromCharCode(Math.min(col, 223) + 32)}${String.fromCharCode(Math.min(line, 223) + 32)}`;
  }

  mouseClickSequence(column: number, row: number): string | undefined {
    if (!this.mouseTracking) return undefined;
    const col: number = clampInteger(column, 1, this.columns);
    const line: number = clampInteger(row, 1, this.rows);
    if (this.sgrMouse) return `\u001b[<0;${col};${line}M\u001b[<0;${col};${line}m`;
    const position: string = `${String.fromCharCode(Math.min(col, 223) + 32)}${String.fromCharCode(Math.min(line, 223) + 32)}`;
    return `\u001b[M ${position}\u001b[M#${position}`;
  }

  cursorSequence(direction: string, control: boolean = false, alt: boolean = false, shift: boolean = false): string {
    if (!control && !alt && !shift && this.applicationCursorKeys) return `\u001bO${direction}`;
    if (control || alt || shift) {
      const modifier: number = 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (control ? 4 : 0);
      return `\u001b[1;${modifier}${direction}`;
    }
    return `\u001b[${direction}`;
  }

  visibleTextTail(maxRows: number = 8): string {
    const firstRow: number = Math.max(this.cells.length - Math.max(1, maxRows), 0);
    const textRows: string[] = [];
    for (let row = firstRow; row < this.cells.length; row++) textRows.push(rowText(this.cells[row]));
    return textRows.join('\n').trimEnd();
  }

  resize(newColumns: number, newRows: number): void {
    const width: number = clampInteger(newColumns, 24, 200);
    const height: number = clampInteger(newRows, 8, 100);
    if (width === this.columns && height === this.rows) return;
    const sameWidth: boolean = width === this.columns;
    if (!sameWidth) {
      this.scrollbackRows = this.scrollbackRows.map((row: TerminalRow) => resizeRow(row, width));
    }

    if (this.inAlternateScreen) {
      // Keep the current full-screen frame until the remote SIGWINCH redraw
      // arrives. publish() removes superseded tmux status rows after redraw.
      this.cells = resizeScreenCells(this.cells, width, height);
      this.y = Math.min(this.y, height - 1);
      this.savedY = Math.min(this.savedY, height - 1);
    } else if (height !== this.rows) {
      if (height < this.rows) {
        const shift: number = clampInteger(this.y - height + 1, 0, this.rows - height);
        for (let index = 0; index < shift; index++) this.appendHistory(this.cells[index]);
        const resized: TerminalRow[] = [];
        for (let row = 0; row < height; row++) resized.push(resizeRow(this.cells[row + shift], width));
        this.cells = resized;
        this.y = Math.max(this.y - shift, 0);
        this.savedY = Math.max(this.savedY - shift, 0);
      } else {
        const restored: number = Math.min(height - this.rows, this.scrollbackRows.length);
        const history: TerminalRow[] = [];
        for (let index = 0; index < restored; index++) {
          const last: TerminalRow | undefined = this.scrollbackRows.pop();
          if (last !== undefined) history.push(last);
        }
        history.reverse();
        const oldCells: TerminalRow[] = this.cells;
        const expanded: TerminalRow[] = [];
        for (let row = 0; row < height; row++) {
          expanded.push(row < restored ? resizeRow(history[row], width) : resizeRow(oldCells[row - restored], width));
        }
        this.cells = expanded;
        this.y += restored;
        this.savedY += restored;
      }
    } else {
      this.cells = resizeScreenCells(this.cells, width, height);
    }

    this.columns = width;
    this.rows = height;
    this.x = Math.min(this.x, width - 1);
    this.y = Math.min(this.y, height - 1);
    this.savedX = clampInteger(this.savedX, 0, width - 1);
    this.savedY = clampInteger(this.savedY, 0, height - 1);
    this.scrollTop = 0;
    this.scrollBottom = height - 1;
    this.wrapPending = false;
    if (this.primaryScreen !== undefined) this.primaryScreen = resizeScreen(this.primaryScreen, width, height);
    if (this.alternateScreen !== undefined) this.alternateScreen = resizeScreen(this.alternateScreen, width, height);
    this.publish();
  }

  feed(chunk: string): void {
    for (let index = 0; index < chunk.length; index++) this.consumeCharacter(chunk.charAt(index));
    this.publish();
  }

  snapshot(): TerminalSnapshot {
    return cloneSnapshot(this.currentSnapshot);
  }

  readScrollback(offset: number, limit: number): TerminalRow[] {
    const start: number = clampInteger(offset, 0, this.scrollbackRows.length);
    const count: number = clampInteger(limit, 0, this.scrollbackRows.length);
    const end: number = Math.min(start + count, this.scrollbackRows.length);
    const result: TerminalRow[] = [];
    for (let row = start; row < end; row++) result.push(cloneRow(this.scrollbackRows[row]));
    return result;
  }

  private consumeCharacter(char: string): void {
    if (this.parser === 1) {
      switch (char) {
        case '[': this.parser = 2; this.escape = ''; break;
        case ']': this.escape = ''; this.parser = 3; break;
        case '(':
        case ')':
        case '*':
        case '+':
        case '-':
        case '.':
        case '/': this.parser = 5; break;
        case 'D': this.lineFeed(); this.parser = 0; break;
        case 'E': this.x = 0; this.lineFeed(); this.parser = 0; break;
        case 'M': this.reverseIndex(); this.parser = 0; break;
        case '7': this.savedX = this.x; this.savedY = this.y; this.parser = 0; break;
        case '8':
          this.x = clampInteger(this.savedX, 0, this.columns - 1);
          this.y = clampInteger(this.savedY, 0, this.rows - 1);
          this.parser = 0;
          break;
        default: this.parser = 0;
      }
      return;
    }
    if (this.parser === 2) {
      if (char >= '@' && char <= '~') {
        this.executeCsi(this.escape, char);
        this.parser = 0;
      } else this.escape += char;
      return;
    }
    if (this.parser === 3) {
      if (char === '\u0007') {
        this.handleOsc(this.escape);
        this.escape = '';
        this.parser = 0;
      } else if (char === '\u001b') this.parser = 4;
      else this.escape += char;
      return;
    }
    if (this.parser === 4) {
      if (char === '\\') {
        this.handleOsc(this.escape);
        this.escape = '';
        this.parser = 0;
      } else {
        this.escape += `\u001b${char}`;
        this.parser = 3;
      }
      return;
    }
    if (this.parser === 5) {
      this.parser = 0;
      return;
    }
    switch (char) {
      case '\u001b': this.parser = 1; break;
      case '\r': this.x = 0; this.wrapPending = false; break;
      case '\n': this.lineFeed(); this.wrapPending = false; break;
      case '\b': this.x = Math.max(this.x - 1, 0); this.wrapPending = false; break;
      case '\t': this.x = Math.min((Math.floor(this.x / 8) + 1) * 8, this.columns - 1); break;
      default:
        if (char.charCodeAt(0) >= 32) this.putUtf16(char.charCodeAt(0));
    }
  }

  private handleOsc(value: string): void {
    const titleMarker: string = '0;RDT_TITLE:';
    if (value.startsWith(titleMarker)) {
      try {
        const bytes: Uint8Array = new util.Base64Helper().decodeSync(value.substring(titleMarker.length));
        const title: string = decodeUtf8(bytes).trim();
        if (title.length > 0 && title.length <= 512) this.onAgentTitle?.(title);
      } catch (_) {
        return;
      }
      return;
    }
    const jarvisPrefix: string = value.startsWith('0;JARVIS:') ? '0;JARVIS:' :
      (value.startsWith('1337;JARVIS:') ? '1337;JARVIS:' : '');
    if (jarvisPrefix.length > 0) {
      const body: string = value.substring(jarvisPrefix.length);
      const separator: number = body.indexOf(':');
      const command: string = separator >= 0 ? body.substring(0, separator) : body;
      const payload: string = separator >= 0 ? body.substring(separator + 1) : '';
      this.onJarvisCommand?.(command, payload);
    }
  }

  private executeCsi(raw: string, command: string): void {
    this.wrapPending = false;
    const params: number[] = [];
    const normalized: string = raw.replace(/^[?>]+/, '');
    const parts: string[] = normalized.split(';');
    for (let index = 0; index < parts.length; index++) params.push(Number.parseInt(parts[index], 10) || 0);
    const param = (index: number, fallback: number = 1): number => {
      const value: number | undefined = params[index];
      return value === undefined || value === 0 ? fallback : value;
    };
    const cursorTop: number = this.originMode ? this.scrollTop : 0;
    const cursorBottom: number = this.originMode ? this.scrollBottom : this.rows - 1;
    switch (command) {
      case 'A': this.y = Math.max(this.y - param(0), cursorTop); break;
      case 'B': this.y = Math.min(this.y + param(0), cursorBottom); break;
      case 'C': this.x = Math.min(this.x + param(0), this.columns - 1); break;
      case 'D': this.x = Math.max(this.x - param(0), 0); break;
      case 'E': this.y = Math.min(this.y + param(0), cursorBottom); this.x = 0; break;
      case 'F': this.y = Math.max(this.y - param(0), cursorTop); this.x = 0; break;
      case 'G': this.x = clampInteger(param(0) - 1, 0, this.columns - 1); break;
      case 'd': this.y = clampInteger(cursorTop + param(0) - 1, cursorTop, cursorBottom); break;
      case 'H':
      case 'f':
        this.y = clampInteger(cursorTop + param(0) - 1, cursorTop, cursorBottom);
        this.x = clampInteger(param(1) - 1, 0, this.columns - 1);
        break;
      case 'r': {
        this.scrollTop = clampInteger(param(0) - 1, 0, this.rows - 1);
        const bottom: number | undefined = params[1];
        this.scrollBottom = clampInteger((bottom === undefined ? this.rows : bottom) - 1, this.scrollTop, this.rows - 1);
        this.x = 0;
        this.y = 0;
        break;
      }
      case 'S':
        for (let count = 0; count < param(0); count++) this.scrollUp(this.scrollTop === 0 && !this.inAlternateScreen);
        break;
      case 'T': for (let count = 0; count < param(0); count++) this.scrollDown(); break;
      case '@': for (let count = 0; count < param(0); count++) this.insertCharacter(); break;
      case 'P': for (let count = 0; count < param(0); count++) this.deleteCharacter(); break;
      case 'X':
        for (let column = this.x; column < Math.min(this.x + param(0), this.columns); column++) this.cells[this.y][column] = blankCell();
        break;
      case 'L': for (let count = 0; count < param(0); count++) if (this.y >= this.scrollTop && this.y <= this.scrollBottom) this.scrollDownFrom(this.y); break;
      case 'M': for (let count = 0; count < param(0); count++) if (this.y >= this.scrollTop && this.y <= this.scrollBottom) this.scrollUpFrom(this.y); break;
      case 'J': {
        const mode: number = param(0, 0);
        if (mode === 2 || mode === 3) {
          this.cells = createScreen(this.columns, this.rows);
          if (mode === 3) {
            this.scrollbackRows = [];
            this.discardedScrollbackRows = 0;
          }
        } else if (mode === 0) {
          this.clearLineFromCursor();
          for (let row = this.y + 1; row < this.rows; row++) this.clearLine(row);
        } else if (mode === 1) {
          for (let row = 0; row < this.y; row++) this.clearLine(row);
          this.clearLineToCursor();
        }
        break;
      }
      case 'K':
        if (param(0, 0) === 0) this.clearLineFromCursor();
        else if (param(0, 0) === 1) this.clearLineToCursor();
        else if (param(0, 0) === 2) this.clearLine(this.y);
        break;
      case 'm': this.applySgr(params); break;
      case 's': this.savedX = this.x; this.savedY = this.y; break;
      case 'u':
        this.x = clampInteger(this.savedX, 0, this.columns - 1);
        this.y = clampInteger(this.savedY, 0, this.rows - 1);
        break;
      case 'h':
      case 'l': {
        const enabled: boolean = command === 'h';
        if (!raw.startsWith('?')) {
          if (params.indexOf(4) >= 0) this.insertMode = enabled;
        } else {
          if (params.indexOf(25) >= 0) this.cursorVisible = enabled;
          if (params.indexOf(1) >= 0) this.applicationCursorKeys = enabled;
          if (params.indexOf(2004) >= 0) this.bracketedPaste = enabled;
          if (params.indexOf(1000) >= 0 || params.indexOf(1002) >= 0 || params.indexOf(1003) >= 0) this.mouseTracking = enabled;
          if (params.indexOf(1006) >= 0) this.sgrMouse = enabled;
          if (params.indexOf(7) >= 0) this.autoWrap = enabled;
          if (params.indexOf(6) >= 0) {
            this.originMode = enabled;
            this.x = 0;
            this.y = enabled ? this.scrollTop : 0;
          }
          if (params.indexOf(1049) >= 0 || params.indexOf(1047) >= 0) this.switchAlternateScreen(enabled, true);
          else if (params.indexOf(47) >= 0) this.switchAlternateScreen(enabled, false);
        }
        break;
      }
    }
  }

  private applySgr(params: number[]): void {
    let index: number = 0;
    while (index < params.length) {
      const code: number = params[index];
      if (code === 0) { this.foreground = DEFAULT_FOREGROUND; this.background = DEFAULT_BACKGROUND; }
      else if (code === 1 && this.foreground < 8) this.foreground += 8;
      else if (code === 22 && this.foreground >= 8 && this.foreground <= 15) this.foreground -= 8;
      else if (code >= 30 && code <= 37) this.foreground = code - 30;
      else if (code >= 90 && code <= 97) this.foreground = code - 90 + 8;
      else if (code === 39) this.foreground = DEFAULT_FOREGROUND;
      else if (code >= 40 && code <= 47) this.background = code - 40;
      else if (code >= 100 && code <= 107) this.background = code - 100 + 8;
      else if (code === 49) this.background = DEFAULT_BACKGROUND;
      else if (code === 38 || code === 48) {
        const mode: number | undefined = params[index + 1];
        let color: number | undefined = undefined;
        if (mode === 5) {
          const value: number | undefined = params[index + 2];
          if (value !== undefined && value >= 0 && value <= 255) color = indexedColor(value);
        } else if (mode === 2 && index + 4 < params.length) {
          const red: number = params[index + 2];
          const green: number = params[index + 3];
          const blue: number = params[index + 4];
          if (red >= 0 && red <= 255 && green >= 0 && green <= 255 && blue >= 0 && blue <= 255) {
            color = 0x1000000 | (red << 16) | (green << 8) | blue;
          }
        }
        if (color !== undefined) {
          if (code === 38) this.foreground = color;
          else this.background = color;
        }
        index += mode === 5 ? 2 : (mode === 2 ? 4 : 0);
      }
      index++;
    }
  }

  private putUtf16(codeUnit: number): void {
    if (this.pendingHighSurrogate >= 0) {
      const high: number = this.pendingHighSurrogate;
      this.pendingHighSurrogate = -1;
      if (codeUnit >= 0xdc00 && codeUnit <= 0xdfff) {
        const codePoint: number = (high - 0xd800) * 0x400 + (codeUnit - 0xdc00) + 0x10000;
        this.putText(String.fromCodePoint(codePoint), isWide(codePoint) ? 2 : 1);
        return;
      }
      this.putText(String.fromCharCode(high), 1);
    }
    if (codeUnit >= 0xd800 && codeUnit <= 0xdbff) {
      this.pendingHighSurrogate = codeUnit;
    } else {
      if (isCombining(codeUnit)) {
        const previous: number = Math.max(this.x - 1, 0);
        this.cells[this.y][previous].text = this.cells[this.y][previous].text.trimEnd() + String.fromCharCode(codeUnit);
      } else this.putText(String.fromCharCode(codeUnit), isWide(codeUnit) ? 2 : 1);
    }
  }

  private putText(text: string, width: number): void {
    if (this.wrapPending) {
      if (this.autoWrap) { this.x = 0; this.lineFeed(); }
      this.wrapPending = false;
    }
    let cellWidth: number = clampInteger(width, 1, 2);
    if (cellWidth === 2 && this.x === this.columns - 1) {
      if (this.autoWrap) { this.x = 0; this.lineFeed(); }
      else cellWidth = 1;
    }
    if (this.insertMode) for (let count = 0; count < cellWidth; count++) this.insertCharacter();
    this.cells[this.y][this.x] = { text, foreground: this.foreground, background: this.background };
    if (cellWidth === 2 && this.x + 1 < this.columns) {
      this.cells[this.y][this.x + 1] = { text: '', foreground: this.foreground, background: this.background };
    }
    if (this.x + cellWidth >= this.columns) {
      this.x = this.columns - 1;
      this.wrapPending = this.autoWrap;
    } else this.x += cellWidth;
  }

  private lineFeed(): void {
    if (this.y === this.scrollBottom) {
      this.scrollUp(this.scrollTop === 0 && this.scrollBottom === this.rows - 1 && !this.inAlternateScreen);
    } else this.y = Math.min(this.y + 1, this.rows - 1);
  }

  private reverseIndex(): void {
    if (this.y === this.scrollTop) this.scrollDown();
    else this.y = Math.max(this.y - 1, 0);
  }

  private scrollUp(keepHistory: boolean): void {
    if (keepHistory) this.appendHistory(this.cells[this.scrollTop]);
    for (let row = this.scrollTop; row < this.scrollBottom; row++) this.cells[row] = this.cells[row + 1];
    this.cells[this.scrollBottom] = createRow(this.columns);
  }

  private scrollDown(): void {
    for (let row = this.scrollBottom; row > this.scrollTop; row--) this.cells[row] = this.cells[row - 1];
    this.cells[this.scrollTop] = createRow(this.columns);
  }

  private scrollUpFrom(startRow: number): void {
    for (let row = startRow; row < this.scrollBottom; row++) this.cells[row] = this.cells[row + 1];
    this.cells[this.scrollBottom] = createRow(this.columns);
  }

  private scrollDownFrom(startRow: number): void {
    for (let row = this.scrollBottom; row > startRow; row--) this.cells[row] = this.cells[row - 1];
    this.cells[startRow] = createRow(this.columns);
  }

  private insertCharacter(): void {
    if (this.x < 0 || this.x >= this.columns) return;
    for (let column = this.columns - 1; column > this.x; column--) this.cells[this.y][column] = this.cells[this.y][column - 1];
    this.cells[this.y][this.x] = blankCell();
  }

  private deleteCharacter(): void {
    if (this.x < 0 || this.x >= this.columns) return;
    for (let column = this.x; column < this.columns - 1; column++) this.cells[this.y][column] = this.cells[this.y][column + 1];
    this.cells[this.y][this.columns - 1] = blankCell();
  }

  private appendHistory(row: TerminalRow): void {
    this.scrollbackRows.push(cloneRow(row));
    if (this.scrollbackRows.length > TERMINAL_SCROLLBACK_LIMIT) {
      const removed: number = this.scrollbackRows.length - TERMINAL_SCROLLBACK_LIMIT;
      this.scrollbackRows.splice(0, removed);
      this.discardedScrollbackRows += removed;
    }
  }

  private clearLine(row: number): void { this.cells[row] = createRow(this.columns); }

  private clearLineFromCursor(): void {
    for (let column = this.x; column < this.columns; column++) this.cells[this.y][column] = blankCell();
  }

  private clearLineToCursor(): void {
    for (let column = 0; column <= Math.min(this.x, this.columns - 1); column++) this.cells[this.y][column] = blankCell();
  }

  private switchAlternateScreen(enable: boolean, clearOnEnter: boolean): void {
    if (enable === this.inAlternateScreen) {
      if (enable && clearOnEnter) {
        this.cells = createScreen(this.columns, this.rows);
        this.x = 0; this.y = 0; this.savedX = 0; this.savedY = 0;
      }
      return;
    }
    if (enable) {
      this.primaryScreen = this.captureScreen();
      if (clearOnEnter || this.alternateScreen === undefined) {
        this.cells = createScreen(this.columns, this.rows);
        this.x = 0; this.y = 0; this.savedX = 0; this.savedY = 0;
        this.foreground = DEFAULT_FOREGROUND; this.background = DEFAULT_BACKGROUND; this.cursorVisible = true;
      } else this.restoreScreen(resizeScreen(this.alternateScreen, this.columns, this.rows));
      this.inAlternateScreen = true;
    } else {
      this.alternateScreen = this.captureScreen();
      if (this.primaryScreen !== undefined) this.restoreScreen(resizeScreen(this.primaryScreen, this.columns, this.rows));
      this.primaryScreen = undefined;
      this.inAlternateScreen = false;
    }
    this.scrollTop = 0;
    this.scrollBottom = this.rows - 1;
  }

  private captureScreen(): ScreenState {
    return {
      cells: cloneRows(this.cells), x: this.x, y: this.y, savedX: this.savedX, savedY: this.savedY,
      foreground: this.foreground, background: this.background, cursorVisible: this.cursorVisible
    };
  }

  private restoreScreen(state: ScreenState): void {
    this.cells = cloneRows(state.cells);
    this.x = clampInteger(state.x, 0, this.columns - 1);
    this.y = clampInteger(state.y, 0, this.rows - 1);
    this.savedX = clampInteger(state.savedX, 0, this.columns - 1);
    this.savedY = clampInteger(state.savedY, 0, this.rows - 1);
    this.foreground = state.foreground;
    this.background = state.background;
    this.cursorVisible = state.cursorVisible;
  }

  private publish(): void {
    this.pruneDuplicateTmuxStatusRows();
    this.currentSnapshot = this.makeSnapshot();
  }

  private pruneDuplicateTmuxStatusRows(): void {
    // A resized PTY can replay the last tmux status row at its old screen y.
    // Keep the newest green [rdt_*] row and discard stale copies from view state.
    const historyStatusRows: number[] = [];
    const screenStatusRows: number[] = [];
    for (let row = 0; row < this.scrollbackRows.length; row++) {
      if (isTmuxStatusRow(this.scrollbackRows[row])) historyStatusRows.push(row);
    }
    for (let row = 0; row < this.cells.length; row++) {
      if (isTmuxStatusRow(this.cells[row])) screenStatusRows.push(row);
    }
    if (historyStatusRows.length + screenStatusRows.length <= 1) return;

    const keepScreenRow: number = screenStatusRows.length > 0 ? screenStatusRows[screenStatusRows.length - 1] : -1;
    const keepHistoryRow: number = keepScreenRow < 0 ? historyStatusRows[historyStatusRows.length - 1] : -1;
    for (let index = historyStatusRows.length - 1; index >= 0; index--) {
      if (historyStatusRows[index] !== keepHistoryRow) this.scrollbackRows.splice(historyStatusRows[index], 1);
    }
    for (const row of screenStatusRows) {
      if (row !== keepScreenRow) this.cells[row] = createRow(this.columns);
    }
  }

  private makeSnapshot(): TerminalSnapshot {
    const cursor: TerminalCursor = {
      column: clampInteger(this.x, 0, this.columns - 1),
      row: clampInteger(this.y, 0, this.rows - 1),
      visible: this.cursorVisible
    };
    return {
      columns: this.columns,
      rows: this.rows,
      // Internal snapshots are replaced after each parsed chunk. The public snapshot()
      // clones only the mutable screen; history rows are immutable after insertion.
      screen: this.cells,
      scrollback: this.inAlternateScreen ? [] : this.scrollbackRows,
      scrollbackBase: this.discardedScrollbackRows,
      cursor,
      alternateScreen: this.inAlternateScreen
    };
  }
}

function clampInteger(value: number, minimum: number, maximum: number): number {
  const safe: number = Number.isFinite(value) ? Math.floor(value) : minimum;
  return Math.min(Math.max(safe, minimum), maximum);
}

function blankCell(): TerminalCell {
  return { text: ' ', foreground: DEFAULT_FOREGROUND, background: DEFAULT_BACKGROUND };
}

function createRow(columns: number): TerminalRow {
  const row: TerminalRow = [];
  for (let column = 0; column < columns; column++) row.push(blankCell());
  return row;
}

function createScreen(columns: number, rows: number): TerminalRow[] {
  const screen: TerminalRow[] = [];
  for (let row = 0; row < rows; row++) screen.push(createRow(columns));
  return screen;
}

function cloneRow(row: TerminalRow | undefined): TerminalRow {
  if (row === undefined) return [];
  const cloned: TerminalRow = [];
  for (let index = 0; index < row.length; index++) {
    const cell: TerminalCell = row[index];
    const copy: TerminalCell = { text: cell.text, foreground: cell.foreground, background: cell.background };
    cloned.push(copy);
  }
  return cloned;
}

function cloneRows(rows: TerminalRow[]): TerminalRow[] {
  return rows.map((row: TerminalRow) => cloneRow(row));
}

function resizeRow(row: TerminalRow | undefined, width: number): TerminalRow {
  const resized: TerminalRow = createRow(width);
  if (row !== undefined) {
    for (let column = 0; column < Math.min(width, row.length); column++) {
      const cell: TerminalCell = row[column];
      resized[column] = { text: cell.text, foreground: cell.foreground, background: cell.background };
    }
  }
  return resized;
}

function isTmuxStatusRow(row: TerminalRow): boolean {
  const text: string = row.map((cell: TerminalCell): string => cell.text).join('').trimStart();
  const hasSessionPrefix: boolean = text.startsWith('[rdt_') && text.indexOf(':') >= 0;
  // Our tmux status-right is a quoted label followed by a clock and date.
  // Require that shape so colored build output with timestamps is not erased.
  const hasTmuxRightStatus: boolean = /^["'][^"'\r\n]{1,64}["']\s+\d{1,2}:\d{2}\b.*(?:\b\d{1,2}[-/]\d{1,2}(?:[-/]\d{2,4})?\b|\d{1,2}月|\b(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2}\b)/i.test(text);
  if (!hasSessionPrefix && !hasTmuxRightStatus) return false;
  let coloredCells: number = 0;
  for (const cell of row) if (cell.background !== DEFAULT_BACKGROUND) coloredCells++;
  // Tmux's status-left may be short while the PTY is wide. A viewport-relative
  // threshold misses that valid row and leaves a stale copy after a resize.
  return coloredCells >= 8;
}

function resizeScreenCells(screen: TerminalRow[], width: number, height: number): TerminalRow[] {
  const resized: TerminalRow[] = [];
  for (let row = 0; row < height; row++) resized.push(resizeRow(screen[row], width));
  return resized;
}

function resizeScreen(state: ScreenState, width: number, height: number): ScreenState {
  return {
    cells: resizeScreenCells(state.cells, width, height),
    x: clampInteger(state.x, 0, width - 1),
    y: clampInteger(state.y, 0, height - 1),
    savedX: clampInteger(state.savedX, 0, width - 1),
    savedY: clampInteger(state.savedY, 0, height - 1),
    foreground: state.foreground,
    background: state.background,
    cursorVisible: state.cursorVisible
  };
}

function cloneSnapshot(snapshot: TerminalSnapshot): TerminalSnapshot {
  return {
    columns: snapshot.columns,
    rows: snapshot.rows,
    screen: cloneRows(snapshot.screen),
    scrollback: snapshot.scrollback.slice(),
    scrollbackBase: snapshot.scrollbackBase,
    cursor: { column: snapshot.cursor.column, row: snapshot.cursor.row, visible: snapshot.cursor.visible },
    alternateScreen: snapshot.alternateScreen
  };
}

function rowText(row: TerminalRow): string {
  return row.map((cell: TerminalCell) => cell.text).join('').trimEnd();
}

function isCombining(codePoint: number): boolean {
  return (codePoint >= 0x0300 && codePoint <= 0x036f) ||
    (codePoint >= 0x1ab0 && codePoint <= 0x1aff) ||
    (codePoint >= 0x1dc0 && codePoint <= 0x1dff) ||
    (codePoint >= 0x20d0 && codePoint <= 0x20ff) ||
    (codePoint >= 0xfe20 && codePoint <= 0xfe2f);
}

function isWide(codePoint: number): boolean {
  return (codePoint >= 0x1100 && codePoint <= 0x115f) || codePoint === 0x2329 || codePoint === 0x232a ||
    (codePoint >= 0x2e80 && codePoint <= 0xa4cf) || (codePoint >= 0xac00 && codePoint <= 0xd7a3) ||
    (codePoint >= 0xf900 && codePoint <= 0xfaff) || (codePoint >= 0xfe10 && codePoint <= 0xfe6f) ||
    (codePoint >= 0xff01 && codePoint <= 0xff60) || (codePoint >= 0xffe0 && codePoint <= 0xffe6) ||
    (codePoint >= 0x1f300 && codePoint <= 0x1faff) || (codePoint >= 0x20000 && codePoint <= 0x3fffd);
}

function indexedColor(index: number): number {
  if (index >= 0 && index <= 15) return index;
  if (index >= 16 && index <= 231) {
    const value: number = index - 16;
    const component = (valuePart: number): number => valuePart === 0 ? 0 : 55 + valuePart * 40;
    return 0x1000000 | (component(Math.floor(value / 36)) << 16) |
      (component(Math.floor(value / 6) % 6) << 8) | component(value % 6);
  }
  const gray: number = 8 + (index - 232) * 10;
  return 0x1000000 | (gray << 16) | (gray << 8) | gray;
}

export function terminalColor(index: number): string {
  const palette: string[] = [
    '#151B24', '#F07178', '#8BD49C', '#E5C07B', '#78A9FF', '#C792EA', '#62C6DA', '#DCE4EF',
    '#788393', '#F07178', '#8BD49C', '#E5C07B', '#78A9FF', '#C792EA', '#62C6DA', '#DCE4EF'
  ];
  if (index >= 0 && index < palette.length) return palette[index];
  if ((index & 0x1000000) !== 0) return `#${(index & 0xffffff).toString(16).padStart(6, '0')}`;
  return '#F5F7FA';
}
