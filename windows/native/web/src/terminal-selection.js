export function rememberTerminalSelection(previousText, observedText) {
  const observed = String(observedText ?? '');
  return observed.length > 0 ? observed : String(previousText ?? '');
}

export function resolveTerminalSelection(liveText, cachedText) {
  return String(liveText ?? '') || String(cachedText ?? '');
}
