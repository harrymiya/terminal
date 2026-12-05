import { describe, expect, it } from '@ohos/hypium';
import { measureTerminalViewport, resizeViewportBuffer } from '../../../main/ets/terminal/TerminalViewport';
import { PadPanePlacement, nextPadPaneLayout, padPanePlacement, padPaneTracks } from '../../../main/ets/session/PadPaneLayout';
import { TerminalBuffer } from '../../../main/ets/terminal/TerminalBuffer';
import { committedTerminalEdit, hardwareTerminalTextEdit, terminalVisibleRowRange } from '../../../main/ets/terminal/TerminalRenderPolicy';
import { returnRouteAfterSettings } from '../../../main/ets/session/SessionPolicy';
import { CodexQuotaLevels, codexQuotaLevels, codexQuotaSession, codexQuotaSummary, quotaBatteryFillWidth } from '../../../main/ets/settings/QuotaPolicy';
import { TerminalSessionState } from '../../../main/ets/session/TerminalSessionState';
import { QuotaWindow, TerminalTask } from '../../../main/ets/model/Models';
import { TerminalSnapshot } from '../../../main/ets/terminal/TerminalTypes';

export default function terminalViewportTest() {
  describe('terminal viewport and pad pane layout', () => {
    it('uses wide glyph measurements for a stable two-cell CJK grid', 0, () => {
      const viewport = measureTerminalViewport(800, 600, 10, 6, 20);
      expect(viewport.cellWidth).assertEqual(10);
      expect(viewport.columns).assertEqual(80);
      expect(viewport.rows).assertEqual(44);
    });

    it('resizes the visible terminal buffer to the measured fullscreen viewport', 0, () => {
      const buffer = new TerminalBuffer(80, 32);
      const visibleSnapshot: TerminalSnapshot = resizeViewportBuffer(buffer, 145, 45);
      expect(visibleSnapshot.columns).assertEqual(145);
      expect(visibleSnapshot.rows).assertEqual(45);
      expect(buffer.snapshot().columns).assertEqual(145);
      expect(buffer.snapshot().rows).assertEqual(45);
    });

    it('cycles vertical, horizontal, and grid pane layouts', 0, () => {
      expect(nextPadPaneLayout('vertical')).assertEqual('horizontal');
      expect(nextPadPaneLayout('horizontal')).assertEqual('grid');
      expect(nextPadPaneLayout('grid')).assertEqual('vertical');
    });

    it('fills the grid canvas without adding a fourth track for three panes', 0, () => {
      const tracks = padPaneTracks('grid', 3);
      expect(tracks.columns).assertEqual(2);
      expect(tracks.rows).assertEqual(2);
      const last: PadPanePlacement = padPanePlacement('grid', 3, 2);
      expect(last.columnStart).assertEqual(0);
      expect(last.columnEnd).assertEqual(1);
    });

    it('expands the final incomplete grid row for one through five panes', 0, () => {
      expect(padPaneTracks('grid', 1).columns).assertEqual(1);
      expect(padPanePlacement('grid', 1, 0).columnEnd).assertEqual(0);
      expect(padPanePlacement('grid', 2, 1).columnEnd).assertEqual(1);
      expect(padPanePlacement('grid', 3, 2).columnEnd).assertEqual(1);
      expect(padPanePlacement('grid', 4, 3).columnEnd).assertEqual(1);
      expect(padPanePlacement('grid', 5, 4).columnEnd).assertEqual(1);
      expect(padPaneTracks('grid', 5).columns).assertEqual(2);
      expect(padPaneTracks('grid', 5).rows).assertEqual(3);
    });

    it('limits terminal history and calculates a visible row window', 0, () => {
      const buffer = new TerminalBuffer(80, 8);
      buffer.feed('\n'.repeat(5100));
      const snapshot = buffer.snapshot();
      expect(snapshot.scrollback.length).assertEqual(5000);
      expect(snapshot.scrollbackBase).assertEqual(93);
      const visible = terminalVisibleRowRange(5108, 100, 24);
      expect(visible.first).assertEqual(100);
      expect(visible.last).assertEqual(124);
    });

    it('coalesces bursts of SSH output into one session frame publication', 0, () => {
      const task: TerminalTask = {
        id: 'frame-coalesce',
        host: { id: 'h', name: 'Host', address: '127.0.0.1', port: 22, username: 'u', icon: 'H',
          directories: [], syncFingerprint: '', syncId: '', lanAddress: '', externalAddress: '',
          legacyAddress: '', lanPort: 22, externalPort: 22 },
        directory: { id: 'd', name: 'Dir', path: '/tmp', icon: 'D' },
        agent: { id: 'shell', name: 'Shell', command: '', icon: '›_' },
        displayName: 'Shell', titleSource: ''
      };
      const state = new TerminalSessionState(task);
      let publishCount: number = 0;
      state.subscribe((): void => { publishCount++; });
      publishCount = 0;
      state.receiveText('A');
      state.receiveText('B');
      state.receiveText('C');
      if (publishCount === 0) state.flushPendingOutputFrame();
      expect(publishCount).assertEqual(1);
    });

    it('does not send IME preview composition and emits only the committed replacement', 0, () => {
      const preview = committedTerminalEdit('', 'ni', 0, 2);
      expect(preview.sendText).assertEqual('');
      expect(preview.nextCommittedText).assertEqual('');
      const committedPrefix = committedTerminalEdit('a', 'abni', 2, 2);
      expect(committedPrefix.sendText).assertEqual('b');
      expect(committedPrefix.nextCommittedText).assertEqual('ab');
      const committed = committedTerminalEdit('ab', 'ab你');
      expect(committed.sendText).assertEqual('你');
      expect(committed.deletedCodePoints).assertEqual(0);
      const replaced = committedTerminalEdit('a你', 'a好');
      expect(replaced.sendText).assertEqual('好');
      expect(replaced.deletedCodePoints).assertEqual(1);
      const submittedComposition = committedTerminalEdit('', 'echo');
      expect(submittedComposition.sendText).assertEqual('echo');
    });

    it('maps Bluetooth keyboard characters and backspace to terminal input', 0, () => {
      const letter = hardwareTerminalTextEdit('', 'a', false, false, false);
      expect(letter.sendText).assertEqual('a');
      expect(letter.nextInputText).assertEqual('a');
      const symbol = hardwareTerminalTextEdit('a', '!', false, false, false);
      expect(symbol.sendText).assertEqual('!');
      expect(symbol.nextInputText).assertEqual('a!');
      const control = hardwareTerminalTextEdit('a!', 'c', false, true, false);
      expect(control.sendText).assertEqual('\u0003');
      expect(control.nextInputText).assertEqual('a!');
      const backspace = hardwareTerminalTextEdit('a!', '', true, false, false);
      expect(backspace.sendText).assertEqual('\u007f');
      expect(backspace.nextInputText).assertEqual('a');
    });

    it('shows quota availability honestly and returns Pad settings to the workspace', 0, () => {
      expect(codexQuotaSummary('codex', [], false, false)).assertEqual('配额：连接后读取');
      expect(codexQuotaSummary('codex', [], true, true)).assertEqual('配额：读取中…');
      expect(codexQuotaSummary('codex', [], true, false)).assertEqual('配额暂不可用');
      const windows: QuotaWindow[] = [
        { minutes: 300, remainingPercent: 45 },
        { minutes: 10080, remainingPercent: 62 }
      ];
      expect(codexQuotaSummary('codex', windows, true, false)).assertEqual('5 小时 45% · 周 62%');
      const levels: CodexQuotaLevels = codexQuotaLevels(windows);
      expect(levels.fiveHour).assertEqual(45);
      expect(levels.weekly).assertEqual(62);
      expect(codexQuotaLevels([{ minutes: 300, remainingPercent: 0 }]).fiveHour).assertEqual(0);
      expect(quotaBatteryFillWidth(50, 16)).assertEqual(8);
      expect(quotaBatteryFillWidth(150, 16)).assertEqual(16);
      expect(quotaBatteryFillWidth(-10, 16)).assertEqual(0);
      const quotaTask: TerminalTask = {
        id: 'codex-quota',
        host: { id: 'quota-host', name: 'Host', address: '127.0.0.1', port: 22, username: 'u', icon: 'H',
          directories: [], syncFingerprint: '', syncId: '', lanAddress: '', externalAddress: '', legacyAddress: '',
          lanPort: 22, externalPort: 22 },
        directory: { id: 'dir', name: 'Dir', path: '/tmp', icon: 'D' },
        agent: { id: 'codex', name: 'Codex', command: 'codex', icon: 'C' },
        displayName: 'Codex', titleSource: ''
      };
      const otherHostTask: TerminalTask = {
        id: 'other-host',
        host: { id: 'other-host', name: 'Other host', address: '127.0.0.2', port: 22, username: 'u', icon: 'H',
          directories: [], syncFingerprint: '', syncId: '', lanAddress: '', externalAddress: '', legacyAddress: '',
          lanPort: 22, externalPort: 22 },
        directory: quotaTask.directory,
        agent: quotaTask.agent,
        displayName: 'Codex', titleSource: ''
      };
      const sameAgentOtherHost: TerminalSessionState = new TerminalSessionState(otherHostTask);
      const activeHostSession: TerminalSessionState = new TerminalSessionState(quotaTask);
      expect(codexQuotaSession([sameAgentOtherHost, activeHostSession], quotaTask.agent, quotaTask.host.id)?.task.id)
        .assertEqual(quotaTask.id);
      expect(returnRouteAfterSettings('pad')).assertEqual('terminal');
      expect(returnRouteAfterSettings('phone')).assertEqual('home');
    });
  });
}
