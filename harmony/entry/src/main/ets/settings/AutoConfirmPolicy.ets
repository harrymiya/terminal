export interface AutoConfirmRecord {
  id: string;
  createdAt: number;
  taskName: string;
  prompt: string;
  selection: string;
  promptType: string;
}

const REQUEST = /(?:approv(?:e|al)?|allow|would you like|do you want|proceed|continue|resume|recover|restore|permission|needs your approval|run this command\?|run the following|confirm|execute|apply|install|是否|授权|批准|允许|确认|继续|恢复|执行)/i;
const YES_DEFAULT = /(?:\[Y\/(?:n|no)\]|\(Y\/(?:n|no)\)|\[Yes\/no\]|\(Yes\/no\)|\[Y\]\/n)\s*[:?？>›❯.!]*\s*$/i;
const ENTER_PROMPT = /(?:press|hit)\s+(?:<enter>|\[enter\]|enter|return)\b.*?(?:continue|confirm|approve|resume|proceed|accept|apply|run|execute|继续|确认|批准|同意|恢复|执行)|按\s*(?:<回车>|\[回车\]|回车|enter)\s*(?:键)?.*?(?:继续|确认|批准|同意|恢复|执行)|\[enter\]\s*(?:continue|confirm|approve|resume|proceed|继续|确认|恢复)/i;
const OPTION = /^\s*(?:[›❯>➜→*●◉]|\[[xX*]\]|\([xX*]\))\s*(?:\d+[.)]\s*)?(.*)$/;
const EXPLICIT_CURSOR = /^\s*(?:[›❯●◉]|\[[xX*]\]|\([xX*]\))/;
const AFFIRMATIVE = /^(?:yes\b|allow\b|approve\b|proceed\b|continue\b|resume\b|restore\b|confirm\b|always\b|accept\b|apply\b|run\b|execute\b|ok\b|允许|批准|同意|继续|确认|总是|恢复|执行|确定|应用)/i;
const WRAPPED_FOOTER = /press\s+(?:enter|return)\s+to\s+confirm\s+or\s+(?:esc|escape)\s+to\s+cancel[.!]?/i;
const APPROVAL_CURSOR = /^(?:[›❯➜●◉]|>\s*\d+[.)])/;
const APPROVAL_CHOICE = /^(?:[›❯>➜●◉]\s*)?\d+[.)]\s*(.*)$/;
const APPROVE_ONCE = /(?:yes,\s*(?:proceed|just this once|grant these permissions for this turn|grant for this turn with strict auto review)|allow once)\s*(?:\([a-z]\))?/i;

export function normalizePromptSignature(signature: string): string {
  return signature.replace(/\b\d{1,2}:\d{2}(?::\d{2})?\b/g, '')
    .replace(/\(\d+(?:\.\d+)?s\)/g, '')
    .replace(/[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/g, '').trim();
}

export function detectPromptSignature(text: string): string | undefined {
  const lines: string[] = text.trimEnd().split(/\r?\n/)
    .map((line: string): string => line.trim().replace(/[│┃║|]/g, '').trim())
    .filter((line: string): boolean => line.length > 0 && !/^\[(?:rdt_[0-9a-fA-F]+|\d+)\]\s+\d+:\S+/.test(line));
  if (lines.length === 0) return undefined;

  const optionStart: number = Math.max(0, lines.length - 45);
  for (let index: number = lines.length - 1; index >= optionStart; index--) {
    const match: RegExpMatchArray | null = lines[index].match(OPTION);
    if (match === null) continue;
    const label: string = (match[1] ?? '').trim();
    if (AFFIRMATIVE.test(label)) {
      let requestIndex: number = -1;
      for (let prior: number = index - 1; prior >= Math.max(0, index - 100); prior--) {
        if (REQUEST.test(lines[prior]) || lines[prior].includes('?') || lines[prior].includes('？')) {
          requestIndex = prior;
          break;
        }
      }
      return normalizePromptSignature(lines.slice(Math.max(0, (requestIndex >= 0 ? requestIndex : index) - 4), index + 1).join('\n'));
    }
    if (EXPLICIT_CURSOR.test(lines[index])) return undefined;
  }

  for (let index: number = lines.length - 1; index >= Math.max(0, lines.length - 20); index--) {
    if (YES_DEFAULT.test(lines[index]) || ENTER_PROMPT.test(lines[index])) {
      return normalizePromptSignature(lines.slice(Math.max(0, index - 4), index + 1).join('\n'));
    }
  }

  const clean: string[] = lines.filter((line: string): boolean => !/^[─━═╭╮╰╯┌┐└┘+ ]+$/.test(line));
  for (let start: number = clean.length - 1; start >= Math.max(0, clean.length - 6); start--) {
    for (let end: number = start + 1; end <= Math.min(clean.length, start + 3); end++) {
      if (!WRAPPED_FOOTER.test(clean.slice(start, end).join(' '))) continue;
      let selected: number = -1;
      for (let prior: number = start - 1; prior >= 0; prior--) {
        if (APPROVAL_CURSOR.test(clean[prior])) { selected = prior; break; }
      }
      if (selected < 0) return undefined;
      const choice: RegExpMatchArray | null = clean[selected].match(APPROVAL_CHOICE);
      if (choice === null) return undefined;
      const continuation: string[] = [];
      for (let next: number = selected + 1; next < start && next <= selected + 3; next++) {
        if (APPROVAL_CURSOR.test(clean[next])) break;
        if (clean[next].length > 0) continuation.push(clean[next]);
      }
      const label: string = [choice[1] ?? '', ...continuation].join(' ').replace(/\s+/g, ' ').trim();
      if (!APPROVE_ONCE.test(label) && !AFFIRMATIVE.test(label)) return undefined;
      return normalizePromptSignature([...clean.slice(Math.max(0, selected - 2), selected), label].join('\n'));
    }
  }
  return undefined;
}

export interface AutoConfirmDecision {
  selection: string;
  promptType: string;
}

export function describeDecision(signature: string): AutoConfirmDecision {
  const lines: string[] = signature.split(/\r?\n/);
  for (let index: number = lines.length - 1; index >= 0; index--) {
    const match: RegExpMatchArray | null = lines[index].match(OPTION);
    const label: string = match?.[1]?.trim() ?? '';
    if (match !== null && AFFIRMATIVE.test(label)) {
      return { selection: `选择并确认：${label}`, promptType: '选择题' };
    }
  }
  if (YES_DEFAULT.test(signature)) return { selection: '默认选择：是（回车确认）', promptType: '是否继续' };
  if (ENTER_PROMPT.test(signature)) return { selection: '按提示回车继续', promptType: '继续确认' };
  return { selection: '回车确认默认选项', promptType: '自动确认' };
}

export function mergeAutoConfirmRecords(local: AutoConfirmRecord[], remote: AutoConfirmRecord[]): AutoConfirmRecord[] {
  const byId: Map<string, AutoConfirmRecord> = new Map<string, AutoConfirmRecord>();
  for (const record of [...local, ...remote]) {
    const previous: AutoConfirmRecord | undefined = byId.get(record.id);
    if (previous === undefined || record.createdAt > previous.createdAt) byId.set(record.id, record);
  }
  return Array.from(byId.values()).sort((left, right) => right.createdAt - left.createdAt).slice(0, 200);
}
