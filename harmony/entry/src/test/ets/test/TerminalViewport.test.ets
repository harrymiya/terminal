import { describe, expect, it } from '@ohos/hypium';
import { measureTerminalViewport } from '../../../main/ets/terminal/TerminalViewport';
import { nextPadPaneLayout, padPaneTracks } from '../../../main/ets/session/PadPaneLayout';

export default function terminalViewportTest() {
  describe('terminal viewport and pad pane layout', () => {
    it('uses wide glyph measurements for a stable two-cell CJK grid', 0, () => {
      const viewport = measureTerminalViewport(800, 600, 10, 6, 20);
      expect(viewport.cellWidth).assertEqual(10);
      expect(viewport.columns).assertEqual(80);
      expect(viewport.rows).assertEqual(44);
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
    });
  });
}
