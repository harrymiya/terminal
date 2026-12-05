export function rememberTerminalSelection(previousText, observedText) {
  const observed = String(observedText ?? '');
  return observed.length > 0 ? observed : String(previousText ?? '');
}

export function resolveTerminalSelection(liveText, cachedText) {
  return String(liveText ?? '') || String(cachedText ?? '');
}

export function terminalCtrlCAction({ liveSelection, cachedSelection, shiftKey }) {
  if (String(liveSelection ?? '').length > 0 || String(cachedSelection ?? '').length > 0) return 'copy';
  return shiftKey ? 'consume' : 'interrupt';
}
