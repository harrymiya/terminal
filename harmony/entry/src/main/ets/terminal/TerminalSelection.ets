import { TerminalPoint, TerminalRow, TerminalSelectionRange } from './TerminalTypes';

/** Selection coordinates address the rows currently rendered by TerminalCanvas. */
export class TerminalSelection {
  private readonly rowsProvider: () => TerminalRow[];
  private anchor: TerminalPoint | undefined = undefined;
  private active: TerminalPoint | undefined = undefined;
  private dragging: boolean = false;

  constructor(rowsProvider: () => TerminalRow[]) {
    this.rowsProvider = rowsProvider;
  }

  begin(point: TerminalPoint): void {
    const rows: TerminalRow[] = this.rowsProvider();
    if (rows.length === 0) {
      this.clear();
      return;
    }
    const normalized: TerminalPoint = this.normalize(point, rows);
    this.anchor = normalized;
    this.active = normalized;
    this.dragging = true;
  }

  update(point: TerminalPoint): void {
    if (this.anchor === undefined) return;
    const rows: TerminalRow[] = this.rowsProvider();
    if (rows.length === 0) {
      this.clear();
      return;
    }
    this.active = this.normalize(point, rows);
  }

  finish(): string {
    this.dragging = false;
    return this.selectedText();
  }

  clear(): void {
    this.anchor = undefined;
    this.active = undefined;
    this.dragging = false;
  }

  isDragging(): boolean {
    return this.dragging;
  }

  getRange(): TerminalSelectionRange | undefined {
    if (this.anchor === undefined || this.active === undefined) return undefined;
    if (comparePoints(this.anchor, this.active) <= 0) {
      return { start: copyPoint(this.anchor), end: copyPoint(this.active) };
    }
    return { start: copyPoint(this.active), end: copyPoint(this.anchor) };
  }

  contains(row: number, column: number): boolean {
    const range: TerminalSelectionRange | undefined = this.getRange();
    if (range === undefined) return false;
    const point: TerminalPoint = { row, column };
    return comparePoints(point, range.start) >= 0 && comparePoints(point, range.end) <= 0;
  }

  private selectedText(): string {
    const range: TerminalSelectionRange | undefined = this.getRange();
    const rows: TerminalRow[] = this.rowsProvider();
    if (range === undefined || rows.length === 0) return '';
    const result: string[] = [];
    const firstRow: number = Math.max(0, range.start.row);
    const lastRow: number = Math.min(rows.length - 1, range.end.row);
    for (let rowIndex = firstRow; rowIndex <= lastRow; rowIndex++) {
      const row: TerminalRow = rows[rowIndex];
      const left: number = rowIndex === range.start.row ? range.start.column : 0;
      const right: number = rowIndex === range.end.row ? range.end.column + 1 : row.length;
      const start: number = Math.min(Math.max(left, 0), row.length);
      const end: number = Math.min(Math.max(right, start), row.length);
      let line: string = '';
      for (let column = start; column < end; column++) line += row[column].text;
      result.push(line.trimEnd());
    }
    return result.join('\n');
  }

  private normalize(point: TerminalPoint, rows: TerminalRow[]): TerminalPoint {
    const row: number = Math.min(Math.max(Math.floor(point.row), 0), rows.length - 1);
    const cells: TerminalRow = rows[row];
    const column: number = cells.length === 0 ? 0 : Math.min(Math.max(Math.floor(point.column), 0), cells.length - 1);
    return { row, column };
  }
}

function comparePoints(left: TerminalPoint, right: TerminalPoint): number {
  if (left.row !== right.row) return left.row - right.row;
  return left.column - right.column;
}

function copyPoint(point: TerminalPoint): TerminalPoint {
  return { row: point.row, column: point.column };
}
