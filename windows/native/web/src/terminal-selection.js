export function rememberTerminalSelection(previousText, observedText) {
  const observed = String(observedText ?? '');
  return observed.length > 0 ? observed : String(previousText ?? '');
}

export function resolveTerminalSelection(liveText, cachedText) {
  return String(liveText ?? '') || String(cachedText ?? '');
}

// xterm clears its selection on mouse reporting and when the TUI sets a mouse
// mode. Keep Shift selections independent of those terminal events.
export function attachTerminalShiftSelection(term) {
  const screen = term.element.querySelector('.xterm-screen');
  const overlay = screen.ownerDocument.createElement('div');
  overlay.className = 'rdt-shift-selection';
  overlay.setAttribute('aria-hidden', 'true');
  screen.append(overlay);

  let drag = null;
  let range = null;
  let text = '';

  function paint() {
    overlay.replaceChildren();
    if (!range) return;
    const { first, last, cols } = range;
    const top = term.buffer.active.viewportY;
    const bottom = top + term.rows - 1;
    function highlight(fromRow, toRow, fromCol, toCol) {
      const start = Math.max(top, fromRow);
      const end = Math.min(bottom, toRow);
      if (start > end) return;
      const rect = screen.ownerDocument.createElement('div');
      rect.style.left = `${100 * fromCol / cols}%`;
      rect.style.width = `${100 * (toCol - fromCol) / cols}%`;
      rect.style.top = `${100 * (start - top) / term.rows}%`;
      rect.style.height = `${100 * (end - start + 1) / term.rows}%`;
      overlay.append(rect);
    }
    if (first.row === last.row) {
      highlight(first.row, first.row, first.col, last.col);
    } else {
      highlight(first.row, first.row, first.col, cols);
      highlight(first.row + 1, last.row - 1, 0, cols);
      highlight(last.row, last.row, 0, last.col);
    }
  }

  function finishDrag() {
    if (!drag) return;
    const { pointerId } = drag;
    drag = null;
    if (screen.hasPointerCapture(pointerId)) screen.releasePointerCapture(pointerId);
  }

  function clear() {
    finishDrag();
    range = null;
    text = '';
    overlay.replaceChildren();
  }

  function point(event) {
    const bounds = screen.getBoundingClientRect();
    if (!bounds.width || !bounds.height) return null;
    const index = (value, origin, size, cells) =>
      Math.max(0, Math.min(cells - 1, Math.floor((value - origin) * cells / size)));
    return {
      col: index(event.clientX, bounds.left, bounds.width, term.cols),
      row: term.buffer.active.viewportY + index(event.clientY, bounds.top, bounds.height, term.rows),
    };
  }

  function updateRange(event) {
    const end = point(event);
    if (!end) return;
    const start = drag.start;
    if (end.row === start.row && end.col === start.col) {
      range = null;
    } else {
      const reversed = end.row < start.row || (end.row === start.row && end.col < start.col);
      const first = { ...(reversed ? end : start) };
      const last = { ...(reversed ? start : end) };
      const buffer = term.buffer.active;
      if (buffer.getLine(first.row)?.getCell(first.col)?.getWidth() === 0) first.col--;
      if (buffer.getLine(last.row)?.getCell(last.col)?.getWidth() === 2) last.col++;
      last.col++;
      range = { first, last, cols: term.cols };
    }
    paint();
  }

  function onDown(event) {
    if (event.button !== 0 || !event.isPrimary) return;
    clear();
    if (!event.shiftKey || !screen.contains(event.target)) return;
    const start = point(event);
    if (!start) return;
    // Cancel the compatibility mousedown so xterm cannot report this press.
    event.preventDefault();
    screen.ownerDocument.getSelection()?.removeAllRanges();
    term.clearSelection();
    drag = { start, pointerId: event.pointerId };
    screen.setPointerCapture(event.pointerId);
  }

  function onMove(event) {
    if (event.pointerId === drag?.pointerId) updateRange(event);
  }

  function onUp(event) {
    if (event.pointerId !== drag?.pointerId || event.button !== 0) return;
    updateRange(event);
    if (range) {
      const { first, last } = range;
      const buffer = term.buffer.active;
      const lines = [];
      for (let row = first.row; row <= last.row; row++) {
        const line = buffer.getLine(row);
        if (!line) continue;
        const from = row === first.row ? first.col : 0;
        const to = row === last.row ? last.col : term.cols;
        const part = line.translateToString(true, from, to);
        if (lines.length && line.isWrapped) lines[lines.length - 1] += part;
        else lines.push(part);
      }
      text = lines.join('\r\n').replaceAll('\u00a0', ' ');
    }
    finishDrag();
  }

  function onCancel(event) {
    if (event.pointerId === drag?.pointerId) clear();
  }

  term.element.addEventListener('pointerdown', onDown, true);
  screen.addEventListener('pointermove', onMove);
  screen.addEventListener('pointerup', onUp);
  screen.addEventListener('pointercancel', onCancel);
  screen.addEventListener('lostpointercapture', onCancel);
  const listeners = [
    term.onScroll(() => { if (range) paint(); }),
    term.onKey(clear),
    term.onResize(clear),
    term.buffer.onBufferChange(clear),
  ];
  return {
    get text() { return text; },
    dispose() {
      clear();
      term.element.removeEventListener('pointerdown', onDown, true);
      screen.removeEventListener('pointermove', onMove);
      screen.removeEventListener('pointerup', onUp);
      screen.removeEventListener('pointercancel', onCancel);
      screen.removeEventListener('lostpointercapture', onCancel);
      for (const listener of listeners) listener.dispose();
      overlay.remove();
    },
  };
}
