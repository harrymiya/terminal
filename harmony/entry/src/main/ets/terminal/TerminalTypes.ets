export interface TerminalCell {
  text: string;
  foreground: number;
  background: number;
}

export type TerminalRow = TerminalCell[];

export interface TerminalCursor {
  column: number;
  row: number;
  visible: boolean;
}

export interface TerminalSnapshot {
  columns: number;
  rows: number;
  screen: TerminalRow[];
  scrollback: TerminalRow[];
  scrollbackBase: number;
  cursor: TerminalCursor;
  alternateScreen: boolean;
}

export interface TerminalPoint {
  row: number;
  column: number;
}

export interface TerminalSelectionRange {
  start: TerminalPoint;
  end: TerminalPoint;
}
