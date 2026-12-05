import test from 'node:test';
import assert from 'node:assert/strict';

import {
  resolveTerminalSelection,
  rememberTerminalSelection,
} from '../windows/native/web/src/terminal-selection.js';

test('remembered selection survives focus loss and a later live selection replaces it', () => {
  let cached = rememberTerminalSelection('', 'selected output');
  cached = rememberTerminalSelection(cached, '');
  assert.equal(cached, 'selected output');
  assert.equal(resolveTerminalSelection('', cached), 'selected output');
  assert.equal(resolveTerminalSelection('new output', cached), 'new output');
});

test('terminal selection state remains isolated by session', () => {
  const firstSession = { selectedText: 'first window' };
  const secondSession = { selectedText: 'second window' };
  assert.equal(resolveTerminalSelection('', firstSession.selectedText), 'first window');
  assert.equal(resolveTerminalSelection('', secondSession.selectedText), 'second window');
});
