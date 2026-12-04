export type PadPaneLayout = 'vertical' | 'horizontal' | 'grid';

export interface PadPaneTracks {
  columns: number;
  rows: number;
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
  const columns: number = count < 2 ? 1 : (count <= 4 ? 2 : 3);
  return { columns, rows: Math.ceil(count / columns) };
}
