const TIME_NOISE = /\b\d{1,2}:\d{2}(?::\d{2})?\b/g;
const DURATION_NOISE = /\(\d+(?:\.\d+)?(?:ms|s|m|h)(?:\s+\d+(?:\.\d+)?s)?\)/gi;
const SPINNER_NOISE = /[\u2800-\u28ff◐◓◑◒]/g;
const TMUX_STATUS = /^\[(?:rdt_[0-9a-fA-F]+|\d+)\]\s+\d+:\S+/;
const OPTION = /^\s*(?:[›❯>➜→*●◉▸▶►➤]|\[[xX*]\]|\([xX*]\))\s*(?:\d+[.)]\s*)?(.*)$/;
const NUMBERED_OPTION = /^\s*(?:[›❯>➜→*●◉▸▶►➤]|\[[xX*]\]|\([xX*]\))\s*\d+[.)]/;
const EXPLICIT_CURSOR = /^\s*(?:[›❯●◉▸▶►➤]|\[[xX*]\]|\([xX*]\))/;
const AFFIRMATIVE = /^(?:yes\b|allow\b|approve\b|proceed\b|continue\b|resume\b|restore\b|confirm\b|always\b|accept\b|apply\b|run\b|execute\b|ok\b|允许|批准|同意|继续|确认|总是|恢复|执行|确定|应用)/i;
const NEGATIVE = /^(?:no\b|deny\b|reject\b|cancel\b|abort\b|decline\b|skip\b|stop\b|dismiss\b|never\b|don't\b|do not\b|exit\b|quit\b|否\b|拒绝|取消|中止|跳过|停止|不允许|不执行|不同意|不继续|不确认)/i;
const REQUEST = /(?:approv(?:e|al)|allow|would you like|do you want|proceed|continue|permission|confirm|execute|apply|install|run|resume|recover|restore|授权|批准|是否允许|需要确认|是否继续|确认执行|[?？])/i;
const ENTER_PROMPT = /(?:(?:press|hit)\s+(?:<enter>|\[enter\]|enter|return)\b.*?(?:continue|confirm|approve|resume|proceed|accept|apply|run|execute|继续|确认|批准|同意|恢复|执行)|按\s*(?:<回车>|\[回车\]|回车|enter)\s*(?:键)?.*?(?:继续|确认|批准|同意|恢复|执行)|\[enter\]\s*(?:continue|confirm|approve|resume|proceed|继续|确认|恢复))/i;
const YES_DEFAULT = /(?:\[Y\/(?:n|no)\]|\(Y\/(?:n|no)\)|\[Yes\/no\]|\(Yes\/no\)|\[Y\]\/n)\s*[:?？>›❯.!]*\s*$/;
const WRAPPED_FOOTER = /press\s+(?:enter|return)\s+to\s+confirm\s+or\s+(?:esc|escape)\s+to\s+cancel[.!]?/i;
const APPROVAL_CURSOR = /^(?:[›❯➜●◉▸▶►➤]|>\s*\d+[.)])/;
const APPROVAL_CHOICE = /^(?:[›❯>➜●◉▸▶►➤]\s*)?\d+[.)]\s*(.*)$/;
const APPROVE_ONCE = /(?:yes,\s*(?:proceed|just this once|grant these permissions for this turn|grant for this turn with strict auto review)|allow once)\s*(?:\([a-z]\))?/i;
const TERMINAL_RESPONSE = /^(?:\x1b\[\??\d+(?:;\d+)*R|\x1b\[[?>=]?[\d;]*c|\x1b\[[IO]|\x1b\[<\d+;\d+;\d+[mM]|\x1b\][\d;]*;[^\x07\x1b]*(?:\x07|\x1b\\))+$/;

export function createAutoConfirmState() {
  return { signature: '', since: 0, sent: false };
}

export function resetAutoConfirm(state) {
  state.signature = '';
  state.since = 0;
  state.sent = false;
}

export function isTerminalResponseData(data) {
  return typeof data === 'string' && data.length > 0 && TERMINAL_RESPONSE.test(data);
}

function normalizePromptSignature(value) {
  return String(value || '')
    .replace(TIME_NOISE, '')
    .replace(DURATION_NOISE, '')
    .replace(SPINNER_NOISE, '')
    .trim();
}

export function autoEnterSignatureFromLines(rawLines) {
  const lines = [];
  for (const raw of rawLines || []) {
    const line = String(raw || '').trim().replace(/^[│┃║| ]+|[│┃║| ]+$/g, '').trim();
    if (line && !TMUX_STATUS.test(line)) lines.push(line);
  }
  if (!lines.length) return '';

  for (let index = lines.length - 1; index > Math.max(-1, lines.length - 45); index--) {
    const match = OPTION.exec(lines[index]);
    if (!match) continue;
    const label = (match[1] || '').trim();
    if (!label) continue;
    if (AFFIRMATIVE.test(label)) {
      for (let question = index - 1; question > Math.max(-1, index - 150); question--) {
        if (REQUEST.test(lines[question])) {
          return normalizePromptSignature(lines.slice(Math.max(0, question - 4), index + 1).join('\n'));
        }
      }
      if (EXPLICIT_CURSOR.test(lines[index])) {
        return normalizePromptSignature(lines.slice(Math.max(0, index - 4), index + 1).join('\n'));
      }
      return '';
    }
    if (NEGATIVE.test(label) || (NUMBERED_OPTION.test(lines[index]) && (EXPLICIT_CURSOR.test(lines[index]) || /^\s*>/.test(lines[index])))) {
      return '';
    }
  }

  for (let index = lines.length - 1; index > Math.max(-1, lines.length - 20); index--) {
    if (YES_DEFAULT.test(lines[index]) || ENTER_PROMPT.test(lines[index])) {
      return normalizePromptSignature(lines.slice(Math.max(0, index - 4), index + 1).join('\n'));
    }
  }

  const clean = lines.filter((line) => !Array.from(line).every((char) => '─━═╭╮╰╯┌┐└┘+ '.includes(char)));
  let footer = -1;
  for (let index = clean.length - 1; index > Math.max(-1, clean.length - 7); index--) {
    if (WRAPPED_FOOTER.test(clean.slice(index, Math.min(clean.length, index + 3)).join(' '))) {
      footer = index;
      break;
    }
  }
  if (footer < 0) return '';

  let selected = -1;
  for (let index = footer - 1; index >= 0; index--) {
    if (APPROVAL_CURSOR.test(clean[index])) {
      selected = index;
      break;
    }
  }
  if (selected < 0) return '';

  const choice = APPROVAL_CHOICE.exec(clean[selected]);
  if (!choice) return '';
  const parts = [choice[1]];
  for (const line of clean.slice(selected + 1, Math.min(footer, selected + 6))) {
    if (APPROVAL_CHOICE.test(line)) break;
    if (line) parts.push(line);
  }
  const label = parts.join(' ').replace(/\s+/g, ' ').trim();
  if (!APPROVE_ONCE.test(label) && !AFFIRMATIVE.test(label)) return '';
  return normalizePromptSignature([...clean.slice(Math.max(0, selected - 2), selected), label].join('\n'));
}

export function autoEnterSignature(term) {
  const buffer = term?.buffer?.active;
  if (!buffer) return '';
  const start = Math.max(0, buffer.baseY ?? buffer.viewportY ?? 0);
  const rawLines = [];
  for (let row = start; row < start + term.rows; row++) {
    rawLines.push(buffer.getLine(row)?.translateToString(true) || '');
  }
  return autoEnterSignatureFromLines(rawLines);
}

export function observeAutoConfirm(state, signature, now, delay) {
  if (!signature) {
    resetAutoConfirm(state);
    return false;
  }
  if (signature !== state.signature) {
    state.signature = signature;
    state.since = now;
    state.sent = false;
    return false;
  }
  if (state.sent || now - state.since < Math.max(50, Number(delay) || 1000)) return false;
  state.sent = true;
  return true;
}
