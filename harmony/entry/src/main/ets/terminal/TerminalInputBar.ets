import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { TerminalBuffer } from './TerminalBuffer';
import { writeTerminalClipboard } from './TerminalClipboard';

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
  onPaste: () => void = (): void => {};
  onModifiersChanged: (ctrl: boolean, alt: boolean, shift: boolean) => void =
    (_ctrl: boolean, _alt: boolean, _shift: boolean): void => {};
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
  @Prop quickKeysVisible: boolean = false;
  @Prop clipboardNotice: string = '';
  @Prop callbacks: TerminalInputCallbacks = new TerminalInputCallbacks();
  @Prop ctrlArmed: boolean = false;
  @Prop altArmed: boolean = false;
  @Prop shiftArmed: boolean = false;

  build() {
    Column({ space: 5 }) {
      if (this.clipboardNotice.length > 0) {
        Text(this.clipboardNotice)
          .fontSize(11)
          .fontColor('#E5C07B')
          .width('100%');
      }
      if (this.quickKeysVisible) {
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
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 3, bottom: 3 })
    .backgroundColor('#0E1525')
    .onKeyEvent((event: KeyEvent): void => this.handleKeyEvent(event));
  }

  private isArmed(label: string): boolean {
    return (label === 'CTRL' && this.ctrlArmed) || (label === 'ALT' && this.altArmed) ||
      (label === 'SHIFT' && this.shiftArmed);
  }

  private handleKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) return;
    const controlPressed: boolean = event.getModifierKeyState?.(['Ctrl']) === true;
    if (controlPressed && event.keyCode === KeyCode.KEYCODE_C) {
      dispatchCtrlC(this.selectionText, (text: string): void => { this.copyToClipboard(text); }, (text: string): void => this.callbacks.onSend(text));
      event.stopPropagation();
    } else if (controlPressed && event.keyCode === KeyCode.KEYCODE_V) {
      this.callbacks.onPaste();
      event.stopPropagation();
    }
  }

  private clearModifiers(): void {
    this.callbacks.onModifiersChanged(false, false, false);
  }

  private sendQuickKey(key: QuickKey): void {
    switch (key.label) {
      case 'SHIFT': this.callbacks.onModifiersChanged(this.ctrlArmed, this.altArmed, !this.shiftArmed); return;
      case 'CTRL': this.callbacks.onModifiersChanged(!this.ctrlArmed, false, this.shiftArmed); return;
      case 'ALT': this.callbacks.onModifiersChanged(false, !this.altArmed, this.shiftArmed); return;
      case 'PAST': this.callbacks.onPaste(); this.clearModifiers(); return;
      case 'PG↑': this.callbacks.onPageScroll(true); this.clearModifiers(); return;
      case 'PG↓': this.callbacks.onPageScroll(false); this.clearModifiers(); return;
      case 'RESU': this.callbacks.onSend(`${key.value}\r`); this.clearModifiers(); return;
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
    this.callbacks.onSend(outgoing);
    this.clearModifiers();
  }

  private async copyToClipboard(text: string): Promise<void> {
    await writeTerminalClipboard(text);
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
