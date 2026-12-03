import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { TerminalBuffer } from './TerminalBuffer';
import { readTerminalClipboard, TerminalClipboardReadResult, writeTerminalClipboard } from './TerminalClipboard';

export type CtrlCAction = 'copy' | 'interrupt';

/** Selected output is copied. Ctrl+C reaches the remote PTY only when there is no selection. */
export function dispatchCtrlC(selectedText: string, copy: (text: string) => void, send: (text: string) => void): CtrlCAction {
  if (selectedText.length > 0) {
    copy(selectedText);
    return 'copy';
  }
  send('\u0003');
  return 'interrupt';
}

interface QuickKey {
  label: string;
  value: string;
}

export class TerminalInputCallbacks {
  onSend: (text: string) => void = (_text: string): void => {};
  onCopied: (text: string) => void = (_text: string): void => {};
  onSelectionClear: () => void = (): void => {};
  onPageScroll: (up: boolean) => void = (_up: boolean): void => {};
}

const QUICK_ROWS: QuickKey[][] = [
  [
    { label: 'ESC', value: '\u001b' }, { label: 'SHIFT', value: '' }, { label: '/', value: '/' },
    { label: 'PAST', value: '' }, { label: 'PG↑', value: '' }, { label: 'HOME', value: '' }, { label: '↑', value: '' }, { label: 'END', value: '' }
  ],
  [
    { label: 'TAB', value: '\t' }, { label: 'CTRL', value: '' }, { label: 'ALT', value: '' },
    { label: 'RESU', value: '/resume' }, { label: 'PG↓', value: '' }, { label: '←', value: '' }, { label: '↓', value: '' }, { label: '→', value: '' }
  ]
];

@Component
export struct TerminalInputBar {
  @Prop buffer: TerminalBuffer;
  @Prop selectionText: string = '';
  @Prop imeEnterSends: boolean = true;
  @Prop callbacks: TerminalInputCallbacks = new TerminalInputCallbacks();
  @State private inputValue: string = '';
  @State private imeVisible: boolean = false;
  @State private ctrlArmed: boolean = false;
  @State private altArmed: boolean = false;
  @State private shiftArmed: boolean = false;
  @State private clipboardNotice: string = '';
  private previousValue: string = '';
  private ignoreInputChange: boolean = false;

  build() {
    Column({ space: 5 }) {
      Row({ space: 6 }) {
        Button(this.imeVisible ? '隐藏输入法' : '打开输入法')
          .fontSize(11)
          .layoutWeight(1)
          .onClick(() => this.toggleIme());
        Button('粘贴')
          .fontSize(11)
          .layoutWeight(1)
          .onClick(() => { this.pasteFromClipboard(); });
        if (this.selectionText.length > 0) {
          Button('复制')
            .fontSize(11)
            .layoutWeight(1)
            .onClick(() => { this.copySelection(); });
        }
      }
      if (this.imeVisible) {
        TextInput({ text: this.inputValue, placeholder: '点击输入并发送到远程终端' })
          .id('terminal-ime-input')
          .height(38)
          .fontSize(14)
          .onChange((value: string): void => this.handleInputChange(value))
          .onSubmit((): void => this.submitInput())
          .onKeyEvent((event: KeyEvent): void => this.handleKeyEvent(event));
      }
      if (this.clipboardNotice.length > 0) {
        Text(this.clipboardNotice)
          .fontSize(11)
          .fontColor('#E5C07B')
          .width('100%');
      }
      ForEach(QUICK_ROWS, (row: QuickKey[], rowIndex: number) => {
        Row({ space: 4 }) {
          ForEach(row, (key: QuickKey) => {
            Button(key.label)
              .fontSize(10)
              .fontColor(this.isArmed(key.label) ? '#28D7D0' : '#E3EAF4')
              .layoutWeight(1)
              .height(34)
              .padding({ left: 2, right: 2 })
              .backgroundColor(this.isArmed(key.label) ? '#27453F' : '#17243A')
              .border({ width: 1, color: this.isArmed(key.label) ? '#28D7D0' : '#26364D', radius: 7 })
              .onClick((): void => this.sendQuickKey(key));
          }, (key: QuickKey): string => key.label);
        }
        .width('100%');
      }, (_row: QuickKey[], rowIndex: number): string => `quick-row-${rowIndex}`);
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 5, bottom: 5 })
    .backgroundColor('#0E1525')
    .onKeyEvent((event: KeyEvent): void => this.handleKeyEvent(event));
  }

  private isArmed(label: string): boolean {
    return (label === 'CTRL' && this.ctrlArmed) || (label === 'ALT' && this.altArmed) ||
      (label === 'SHIFT' && this.shiftArmed);
  }

  private toggleIme(): void {
    this.imeVisible = !this.imeVisible;
    if (this.imeVisible) {
      setTimeout((): void => {
        this.getUIContext().getFocusController().requestFocus('terminal-ime-input');
      }, 80);
    } else this.getUIContext().getFocusController().clearFocus();
  }

  private handleKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) return;
    const controlPressed: boolean = event.getModifierKeyState?.(['Ctrl']) === true;
    if (controlPressed && event.keyCode === KeyCode.KEYCODE_C) {
      dispatchCtrlC(this.selectionText, (text: string): void => { this.copyToClipboard(text); }, (text: string): void => this.callbacks.onSend(text));
      event.stopPropagation();
    } else if (controlPressed && event.keyCode === KeyCode.KEYCODE_V) {
      this.pasteFromClipboard();
      event.stopPropagation();
    }
  }

  private handleInputChange(next: string): void {
    if (this.ignoreInputChange) {
      this.ignoreInputChange = false;
      this.previousValue = next;
      this.inputValue = next;
      return;
    }
    const prefixLength: number = commonPrefixLength(this.previousValue, next);
    const suffixLength: number = commonSuffixLength(this.previousValue, next, prefixLength);
    const removed: string = this.previousValue.substring(prefixLength, this.previousValue.length - suffixLength);
    const added: string = next.substring(prefixLength, next.length - suffixLength);
    const removedCount: number = codePointCount(removed);
    if (removedCount > 0) this.callbacks.onSend((this.ctrlArmed ? '\b' : '\u007f').repeat(removedCount));
    if (added.length > 0) {
      let outgoing: string = this.shiftArmed ? added.toUpperCase() : added;
      if (this.ctrlArmed && outgoing.length === 1) {
        const code: number = outgoing.toLowerCase().charCodeAt(0);
        if (code >= 32 && code <= 126) outgoing = String.fromCharCode(code & 0x1f);
      }
      if (this.altArmed) outgoing = `\u001b${outgoing}`;
      this.callbacks.onSend(outgoing);
    }
    if (removedCount > 0 || added.length > 0) this.clearModifiers();
    this.previousValue = next;
    this.inputValue = next;
  }

  private submitInput(): void {
    if (this.imeEnterSends) this.callbacks.onSend('\r');
    this.resetInput();
    this.clearModifiers();
  }

  private resetInput(): void {
    this.ignoreInputChange = true;
    this.previousValue = '';
    this.inputValue = '';
  }

  private clearModifiers(): void {
    this.ctrlArmed = false;
    this.altArmed = false;
    this.shiftArmed = false;
  }

  private sendQuickKey(key: QuickKey): void {
    switch (key.label) {
      case 'SHIFT': this.shiftArmed = !this.shiftArmed; return;
      case 'CTRL': this.ctrlArmed = !this.ctrlArmed; this.altArmed = false; return;
      case 'ALT': this.altArmed = !this.altArmed; this.ctrlArmed = false; return;
      case 'PAST': this.pasteFromClipboard(); this.clearModifiers(); return;
      case 'PG↑': this.callbacks.onPageScroll(true); this.clearModifiers(); return;
      case 'PG↓': this.callbacks.onPageScroll(false); this.clearModifiers(); return;
      case 'RESU': this.resetInput(); this.callbacks.onSend(`${key.value}\r`); this.clearModifiers(); return;
      default: break;
    }
    const direction: string = directionForKey(key.label);
    let outgoing: string = direction.length > 0 ?
      this.buffer.cursorSequence(direction, this.ctrlArmed, this.altArmed, this.shiftArmed) : key.value;
    if (direction.length === 0 && this.shiftArmed && outgoing === '/') outgoing = '?';
    if (direction.length === 0 && this.ctrlArmed && outgoing.length === 1) {
      const code: number = outgoing.toLowerCase().charCodeAt(0);
      if (code >= 32 && code <= 126) outgoing = String.fromCharCode(code & 0x1f);
    }
    if (direction.length === 0 && this.altArmed) outgoing = `\u001b${outgoing}`;
    this.resetInput();
    this.callbacks.onSend(outgoing);
    this.clearModifiers();
  }

  private async copySelection(): Promise<void> {
    if (this.selectionText.length === 0) return;
    await this.copyToClipboard(this.selectionText);
    this.callbacks.onCopied(this.selectionText);
    this.callbacks.onSelectionClear();
  }

  private async copyToClipboard(text: string): Promise<void> {
    await writeTerminalClipboard(text);
  }

  private async pasteFromClipboard(): Promise<void> {
    const result: TerminalClipboardReadResult = await readTerminalClipboard(this);
    if (!result.permissionGranted) {
      this.clipboardNotice = '剪贴板读取未授权，请在系统设置中允许后重试。';
      return;
    }
    this.clipboardNotice = '';
    if (result.text.length === 0) return;
    this.resetInput();
    this.callbacks.onSend(this.buffer.pasteSequence(result.text));
    this.clearModifiers();
  }
}

function directionForKey(label: string): string {
  if (label === '↑') return 'A';
  if (label === '↓') return 'B';
  if (label === '→') return 'C';
  if (label === '←') return 'D';
  if (label === 'HOME') return 'H';
  if (label === 'END') return 'F';
  return '';
}

function commonPrefixLength(left: string, right: string): number {
  let index: number = 0;
  while (index < left.length && index < right.length && left.charAt(index) === right.charAt(index)) index++;
  return index;
}

function commonSuffixLength(left: string, right: string, prefixLength: number): number {
  let count: number = 0;
  while (left.length - count > prefixLength && right.length - count > prefixLength &&
    left.charAt(left.length - count - 1) === right.charAt(right.length - count - 1)) count++;
  return count;
}

function codePointCount(text: string): number {
  let count: number = 0;
  for (let index = 0; index < text.length; index++) {
    const code: number = text.charCodeAt(index);
    if (code < 0xdc00 || code > 0xdfff) count++;
  }
  return count;
}
