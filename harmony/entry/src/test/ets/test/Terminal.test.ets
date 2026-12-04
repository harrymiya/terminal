import { describe, expect, it } from '@ohos/hypium';
import { TerminalBuffer } from '../../../main/ets/terminal/TerminalBuffer';
import { TerminalCell, TerminalRow } from '../../../main/ets/terminal/TerminalTypes';
import { TerminalSelection } from '../../../main/ets/terminal/TerminalSelection';
import { dispatchCtrlC } from '../../../main/ets/terminal/TerminalInputBar';

function rowText(row: TerminalRow): string {
  return row.map((cell: TerminalCell) => cell.text).join('').trimEnd();
}

function rowFromText(text: string): TerminalRow {
  const row: TerminalRow = [];
  for (let index = 0; index < text.length; index++) {
    row.push({ text: text.charAt(index), foreground: 7, background: 0 });
  }
  return row;
}

export default function terminalTest() {
  describe('Terminal buffer and input behavior', () => {
    it('keeps incomplete CSI sequences between feed chunks and applies SGR when completed', 0, () => {
      const buffer = new TerminalBuffer(24, 8);
      buffer.feed('A\u001b[3');
      expect(rowText(buffer.snapshot().screen[0])).assertEqual('A');
      buffer.feed('1mB\u001b[0m');
      const row = buffer.snapshot().screen[0];
      expect(row[1].text).assertEqual('B');
      expect(row[1].foreground).assertEqual(1);
    });

    it('stores CJK glyphs in two cells and appends combining marks to the prior glyph', 0, () => {
      const buffer = new TerminalBuffer(24, 8);
      buffer.feed('中e\u0301');
      const row = buffer.snapshot().screen[0];
      expect(row[0].text).assertEqual('中');
      expect(row[1].text).assertEqual('');
      expect(row[2].text).assertEqual('e\u0301');
    });

    it('drops stale alternate-screen status rows when a viewport shrinks and grows', 0, () => {
      const buffer = new TerminalBuffer(40, 50);
      buffer.feed('\u001b[?1049h\u001b[50;1H\u001b[42m[rdt_a128b0:bash* "Agent" 15:00]\u001b[0m\u001b[41;1H');
      buffer.resize(40, 25);
      buffer.feed('\u001b[25;1H\u001b[2K\u001b[42m[rdt_a128b0:bash* "Agent" 15:01]\u001b[0m');
      buffer.resize(40, 50);
      buffer.feed('\u001b[50;1H\u001b[2K\u001b[42m[rdt_a128b0:bash* "Agent" 15:02]\u001b[0m');
      const snapshot = buffer.snapshot();
      const visible = snapshot.scrollback.concat(snapshot.screen).map((row: TerminalRow): string => rowText(row));
      const statusRows = visible.filter((row: string): boolean => row.includes('[rdt_a128b0:'));
      expect(statusRows.length).assertEqual(1);
      expect(statusRows[0].includes('15:02')).assertTrue();
    });

    it('preserves the active alternate-screen frame until the remote redraw arrives', 0, () => {
      const buffer = new TerminalBuffer(40, 20);
      buffer.feed('\u001b[?1049h\u001b[3;1Hcurrent frame');
      buffer.resize(60, 30);
      expect(buffer.snapshot().alternateScreen).assertTrue();
      expect(rowText(buffer.snapshot().screen[2])).assertEqual('current frame');
    });

    it('keeps only the newest tmux status row when stale rows are replayed', 0, () => {
      const buffer = new TerminalBuffer(40, 10);
      buffer.feed('\u001b[?1049h\u001b[5;1H\u001b[42m[rdt_a128b0:bash* "Agent" 15:00]\u001b[0m');
      buffer.feed('\u001b[10;1H\u001b[42m[rdt_a128b0:bash* "Agent" 15:01]\u001b[0m');
      const screen = buffer.snapshot().screen;
      const statusRows = screen.filter((row: TerminalRow): boolean => rowText(row).includes('[rdt_a128b0:'));
      expect(statusRows.length).assertEqual(1);
      expect(rowText(statusRows[0]).includes('15:01')).assertTrue();
    });

    it('deduplicates tmux right-side status rows without the session prefix', 0, () => {
      const buffer = new TerminalBuffer(60, 10);
      buffer.feed('\u001b[?1049h');
      buffer.feed('\u001b[3;1H\u001b[42m"Agent" 15:00 04-12-26\u001b[0m');
      buffer.feed('\u001b[6;1H\u001b[42m"Agent" 15:01 04-12-26\u001b[0m');
      buffer.feed('\u001b[9;1H\u001b[42m"Agent" 15:02 04-12-26\u001b[0m');

      const statusRows = buffer.snapshot().screen.filter((row: TerminalRow): boolean =>
        rowText(row).indexOf('"Agent"') >= 0);
      expect(statusRows.length).assertEqual(1);
      expect(rowText(statusRows[0]).includes('15:02')).assertTrue();
    });

    it('preserves colored terminal output that has a clock but no date', 0, () => {
      const buffer = new TerminalBuffer(60, 10);
      buffer.feed('\u001b[?1049h');
      buffer.feed('\u001b[2;1H\u001b[42m15:00 BUILD FAILED\u001b[0m');
      buffer.feed('\u001b[5;1H\u001b[42m15:01 BUILD SUCCEEDED\u001b[0m');

      const timedRows = buffer.snapshot().screen.filter((row: TerminalRow): boolean =>
        /15:0[01]/.test(rowText(row)));
      expect(timedRows.length).assertEqual(2);
    });

    it('preserves timestamped colored output with a date but no tmux label', 0, () => {
      const buffer = new TerminalBuffer(60, 10);
      buffer.feed('\u001b[?1049h');
      buffer.feed('\u001b[2;1H\u001b[42m15:00 BUILD 04-12 deploy\u001b[0m');
      buffer.feed('\u001b[5;1H\u001b[42m15:01 BUILD 04-12 release\u001b[0m');

      const timedRows = buffer.snapshot().screen.filter((row: TerminalRow): boolean =>
        /15:0[01]/.test(rowText(row)));
      expect(timedRows.length).assertEqual(2);
    });

    it('deduplicates short tmux status rows in a wide terminal viewport', 0, () => {
      const buffer = new TerminalBuffer(120, 14);
      buffer.feed('\u001b[?1049h\u001b[4;1H\u001b[42m[rdt_a128b0:bash* 15:00]\u001b[0m');
      buffer.feed('\u001b[12;1H\u001b[42m[rdt_a128b0:bash* 15:01]\u001b[0m');
      const statusRows = buffer.snapshot().screen.filter((row: TerminalRow): boolean =>
        rowText(row).includes('[rdt_a128b0:'));
      expect(statusRows.length).assertEqual(1);
      expect(rowText(statusRows[0]).includes('15:01')).assertTrue();
    });

    it('moves the cursor and erases only the portion requested by CSI K', 0, () => {
      const buffer = new TerminalBuffer(24, 8);
      buffer.feed('abcdef\u001b[3D\u001b[K');
      const row = buffer.snapshot().screen[0];
      expect(rowText(row)).assertEqual('abc');
      expect(buffer.snapshot().cursor.column).assertEqual(3);
    });

    it('restores the primary screen after leaving the alternate screen', 0, () => {
      const buffer = new TerminalBuffer(24, 8);
      buffer.feed('primary');
      buffer.feed('\u001b[?1049halt');
      expect(buffer.snapshot().alternateScreen).assertTrue();
      expect(rowText(buffer.snapshot().screen[0])).assertEqual('alt');
      buffer.feed('\u001b[?1049l');
      expect(buffer.snapshot().alternateScreen).assertFalse();
      expect(rowText(buffer.snapshot().screen[0])).assertEqual('primary');
    });

    it('retains scrolled rows and returns scrollback from oldest to newest', 0, () => {
      const buffer = new TerminalBuffer(24, 8);
      for (let line = 0; line < 10; line++) buffer.feed(`line${line}\r\n`);
      const history = buffer.readScrollback(0, 2);
      expect(history.length).assertEqual(2);
      expect(rowText(history[0])).assertEqual('line0');
      expect(rowText(history[1])).assertEqual('line1');
    });

    it('keeps a selection after pointer release and extracts multi-row text', 0, () => {
      const rows: TerminalRow[] = [rowFromText('hello'), rowFromText('world')];
      const selection = new TerminalSelection(() => rows);
      selection.begin({ row: 0, column: 1 });
      selection.update({ row: 1, column: 2 });
      expect(selection.finish()).assertEqual('ello\nwor');
      expect(selection.getRange() !== undefined).assertTrue();
      selection.clear();
      expect(selection.getRange() === undefined).assertTrue();
    });

    it('copies selected text on Ctrl+C and sends ETX only when nothing is selected', 0, () => {
      let copied = '';
      let sent = '';
      dispatchCtrlC('selected output', (text: string) => { copied = text; }, (text: string) => { sent = text; });
      expect(copied).assertEqual('selected output');
      expect(sent).assertEqual('');
      dispatchCtrlC('', (text: string) => { copied = text; }, (text: string) => { sent = text; });
      expect(copied).assertEqual('selected output');
      expect(sent).assertEqual('\u0003');
    });
  });
}
