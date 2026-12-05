export interface TerminalRowWindow {
  first: number;
  /** Exclusive row index. */
  last: number;
}

export interface CommittedTerminalEdit {
  sendText: string;
  deletedCodePoints: number;
  nextCommittedText: string;
  isPreview: boolean;
}

export interface HardwareTerminalTextEdit {
  sendText: string;
  nextInputText: string;
}

/** Convert a physical keyboard text edit to a PTY sequence and keep the hidden editor in sync. */
export function hardwareTerminalTextEdit(currentInput: string, insertedText: string, backspace: boolean,
  control: boolean, alt: boolean): HardwareTerminalTextEdit {
  if (backspace) {
    let end: number = currentInput.length;
    if (end > 0 && isLowSurrogate(currentInput.charCodeAt(end - 1)) && end > 1) end--;
    return { sendText: '\u007f', nextInputText: currentInput.substring(0, Math.max(0, end - 1)) };
  }
  if (insertedText.length === 0) return { sendText: '', nextInputText: currentInput };
  let outgoing: string = insertedText;
  let nextInputText: string = currentInput + insertedText;
  if (control && outgoing.length === 1) {
    const code: number = outgoing.toLowerCase().charCodeAt(0);
    if (code >= 32 && code <= 126) {
      outgoing = String.fromCharCode(code & 0x1f);
      nextInputText = currentInput;
    }
  }
  if (alt) outgoing = `\u001b${outgoing}`;
  return { sendText: outgoing, nextInputText: nextInputText };
}

export function terminalVisibleRowRange(totalRows: number, firstVisibleRow: number,
  viewportRows: number): TerminalRowWindow {
  const total: number = Math.max(0, Math.floor(totalRows));
  const first: number = Math.min(Math.max(0, Math.floor(firstVisibleRow)), total);
  const count: number = Math.max(0, Math.floor(viewportRows));
  return { first, last: Math.min(total, first + count) };
}

/** IME preview text is not terminal input; only a committed replacement becomes remote edits. */
export function committedTerminalEdit(previousCommittedText: string, nextValue: string,
  previewOffset: number = -1, previewLength: number = 0): CommittedTerminalEdit {
  const hasPreview: boolean = previewOffset >= 0;
  const previewStart: number = hasPreview ?
    Math.min(nextValue.length, Math.max(0, Math.floor(previewOffset))) : 0;
  const previewEnd: number = hasPreview ?
    Math.min(nextValue.length, Math.max(previewStart, previewStart + previewLength)) : 0;
  const committedValue: string = !hasPreview ? nextValue :
    nextValue.substring(0, previewStart) + nextValue.substring(previewEnd);
  let prefix: number = 0;
  while (prefix < previousCommittedText.length && prefix < committedValue.length &&
    previousCommittedText.charAt(prefix) === committedValue.charAt(prefix)) prefix++;
  // Keep a UTF-16 surrogate pair together when the common prefix lands between its halves.
  if (prefix > 0 && prefix < previousCommittedText.length && prefix < committedValue.length &&
    isLowSurrogate(previousCommittedText.charCodeAt(prefix)) &&
    isLowSurrogate(committedValue.charCodeAt(prefix))) prefix--;
  let suffix: number = 0;
  while (previousCommittedText.length - suffix > prefix && committedValue.length - suffix > prefix &&
    previousCommittedText.charAt(previousCommittedText.length - suffix - 1) ===
      committedValue.charAt(committedValue.length - suffix - 1)) suffix++;
  const removed: string = previousCommittedText.substring(prefix, previousCommittedText.length - suffix);
  const inserted: string = committedValue.substring(prefix, committedValue.length - suffix);
  return {
    sendText: inserted,
    deletedCodePoints: countCodePoints(removed),
    nextCommittedText: committedValue,
    isPreview: hasPreview
  };
}

function countCodePoints(value: string): number {
  let count: number = 0;
  for (let index = 0; index < value.length; index++) {
    const code: number = value.charCodeAt(index);
    if (code < 0xdc00 || code > 0xdfff) count++;
  }
  return count;
}

function isLowSurrogate(code: number): boolean {
  return code >= 0xdc00 && code <= 0xdfff;
}
