import { describe, expect, it } from '@ohos/hypium';
import { TerminalScrollState } from '../../../main/ets/terminal/TerminalScrollState';

export default function terminalScrollTest(): void {
  describe('Terminal viewport scroll state', () => {
    it('holds the same history row when new output arrives while scrolled up', 0, () => {
      const state = new TerminalScrollState();
      state.scrollRows(-3, 20, 8);
      expect(state.firstVisibleRow(20, 8)).assertEqual(9);
      expect(state.firstVisibleRow(21, 8)).assertEqual(9);
    });

    it('follows the live bottom after the user scrolls back to it', 0, () => {
      const state = new TerminalScrollState();
      state.scrollRows(-5, 20, 8);
      state.scrollRows(20, 20, 8);
      expect(state.isFollowingBottom()).assertTrue();
      expect(state.firstVisibleRow(25, 8)).assertEqual(17);
    });

    it('preserves a history anchor across viewport height changes', 0, () => {
      const state = new TerminalScrollState();
      state.scrollRows(-4, 30, 10);
      expect(state.firstVisibleRow(30, 10)).assertEqual(16);
      expect(state.firstVisibleRow(30, 14)).assertEqual(16);
    });
  });
}
