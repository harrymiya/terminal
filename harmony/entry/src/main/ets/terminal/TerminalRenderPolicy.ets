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

export function terminalVisibleRowRange(totalRows: number, firstVisibleRow: number,
  viewportRows: number): TerminalRowWindow {
  const total: number = Math.max(0, Math.floor(totalRows));
  const first: number = Math.min(Math.max(0, Math.floor(firstVisibleRow)), total);
  const count: number = Math.max(0, Math.floor(viewportRows));
  return { first, last: Math.min(total, first + count) };
}

/** IME preview text is not terminal input; only a committed replacement becomes remote edits. */
export function committedTerminalEdit(previousCommittedText: string, nextValue: string,
  isPreview: boolean): CommittedTerminalEdit {
  if (isPreview) {
    return { sendText: '', deletedCodePoints: 0, nextCommittedText: previousCommittedText, isPreview: true };
  }
  let prefix: number = 0;
  while (prefix < previousCommittedText.length && prefix < nextValue.length &&
    previousCommittedText.charAt(prefix) === nextValue.charAt(prefix)) prefix++;
  // Keep a UTF-16 surrogate pair together when the common prefix lands between its halves.
  if (prefix > 0 && prefix < previousCommittedText.length && prefix < nextValue.length &&
    isLowSurrogate(previousCommittedText.charCodeAt(prefix)) &&
    isLowSurrogate(nextValue.charCodeAt(prefix))) prefix--;
  let suffix: number = 0;
  while (previousCommittedText.length - suffix > prefix && nextValue.length - suffix > prefix &&
    previousCommittedText.charAt(previousCommittedText.length - suffix - 1) ===
      nextValue.charAt(nextValue.length - suffix - 1)) suffix++;
  const removed: string = previousCommittedText.substring(prefix, previousCommittedText.length - suffix);
  const inserted: string = nextValue.substring(prefix, nextValue.length - suffix);
  return {
    sendText: inserted,
    deletedCodePoints: countCodePoints(removed),
    nextCommittedText: nextValue,
    isPreview: false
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
