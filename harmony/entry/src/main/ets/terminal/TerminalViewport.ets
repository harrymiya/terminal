import { TerminalBuffer } from './TerminalBuffer';
import { TerminalSnapshot } from './TerminalTypes';

export interface TerminalViewportMetrics {
  columns: number;
  rows: number;
  cellWidth: number;
  lineHeight: number;
}

/** Keep a terminal tile's render buffer aligned after the authoritative SSH resize completes. */
export function resizeViewportBuffer(buffer: TerminalBuffer, columns: number, rows: number): TerminalSnapshot {
  buffer.resize(columns, rows);
  return buffer.snapshot();
}

/** Derive terminal cells from actual glyph metrics so wide CJK glyphs occupy two cells. */
export function measureTerminalViewport(areaWidth: number, areaHeight: number, fontSize: number,
  asciiWidth: number, wideGlyphWidth: number): TerminalViewportMetrics {
  const cellWidth: number = Math.max(asciiWidth, wideGlyphWidth / 2, fontSize * 0.5, 1);
  const lineHeight: number = Math.max(fontSize * 1.35, 11);
  return {
    columns: clamp(Math.floor(areaWidth / cellWidth), 24, 200),
    rows: clamp(Math.floor(areaHeight / lineHeight), 8, 100),
    cellWidth,
    lineHeight
  };
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.min(Math.max(value, minimum), maximum);
}
