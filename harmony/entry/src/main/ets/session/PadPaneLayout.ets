export type PadPaneLayout = 'vertical' | 'horizontal' | 'grid';

export interface PadPaneTracks {
  columns: number;
  rows: number;
}

export interface PadPanePlacement {
  rowStart: number;
  rowEnd: number;
  columnStart: number;
  columnEnd: number;
}

export function nextPadPaneLayout(layout: PadPaneLayout): PadPaneLayout {
  if (layout === 'vertical') return 'horizontal';
  if (layout === 'horizontal') return 'grid';
  return 'vertical';
}

export function padPaneTracks(layout: PadPaneLayout, sessionCount: number): PadPaneTracks {
  const count: number = Math.max(sessionCount, 1);
  if (layout === 'vertical') return { columns: 1, rows: count };
  if (layout === 'horizontal') return { columns: count, rows: 1 };
  const columns: number = count < 2 ? 1 : 2;
  return { columns, rows: Math.ceil(count / columns) };
}

/** Places panes row-major and lets the final incomplete grid row use every column. */
export function padPanePlacement(layout: PadPaneLayout, sessionCount: number, paneIndex: number): PadPanePlacement {
  const tracks: PadPaneTracks = padPaneTracks(layout, sessionCount);
  if (layout === 'vertical') {
    return { rowStart: paneIndex, rowEnd: paneIndex, columnStart: 0, columnEnd: 0 };
  }
  if (layout === 'horizontal') {
    return { rowStart: 0, rowEnd: 0, columnStart: paneIndex, columnEnd: paneIndex };
  }
  const row: number = Math.floor(paneIndex / tracks.columns);
  const column: number = paneIndex % tracks.columns;
  const remainder: number = Math.max(sessionCount, 1) % tracks.columns;
  const isLastIncompletePane: boolean = remainder !== 0 && paneIndex === Math.max(sessionCount, 1) - 1;
  return {
    rowStart: row,
    rowEnd: row,
    columnStart: isLastIncompletePane ? 0 : column,
    columnEnd: isLastIncompletePane ? tracks.columns - 1 : column
  };
}
