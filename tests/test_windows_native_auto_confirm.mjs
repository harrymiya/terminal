import assert from 'node:assert/strict';
import fs from 'node:fs';
import {
  autoEnterSignature,
  autoEnterSignatureFromLines,
  createAutoConfirmState,
  isTerminalResponseData,
  observeAutoConfirm,
} from '../windows/native/web/src/auto-confirm.js';

const state = createAutoConfirmState();

assert.equal(observeAutoConfirm(state, 'approval one', 0, 1000), false);
assert.equal(observeAutoConfirm(state, 'approval one', 999, 1000), false);
assert.equal(observeAutoConfirm(state, 'approval one', 1000, 1000), true);

// A cleared prompt rearms the same signature for a later confirmation.
assert.equal(observeAutoConfirm(state, '', 1100, 1000), false);
assert.equal(observeAutoConfirm(state, 'approval one', 1200, 1000), false);
assert.equal(observeAutoConfirm(state, 'approval one', 2200, 1000), true);

// A distinct prompt that follows immediately also gets its own delay and Enter.
assert.equal(observeAutoConfirm(state, 'approval two', 2300, 1000), false);
assert.equal(observeAutoConfirm(state, 'approval two', 3300, 1000), true);

// Shared prompt vectors must match Windows auto-confirm detection.
const vectors = JSON.parse(fs.readFileSync(new URL('../shared/auto_confirm_vectors.json', import.meta.url), 'utf8'));
for (const vector of vectors) {
  const actual = autoEnterSignatureFromLines(vector.screen.split('\n'));
  if (vector.signature === null) {
    assert.equal(actual, '', `expected empty signature for vector ${vector.name}`);
  } else {
    assert.notEqual(actual, '', `expected non-empty signature for vector ${vector.name}`);
  }
}

// Antigravity CLI (agy) UI elements below a prompt must not suppress detection.
assert.notEqual(
  autoEnterSignatureFromLines([
    'Do you want to run this command?',
    '❯ 1. Yes, allow once',
    '  2. No, cancel',
    '────────────────────────────────────',
    '>',
    '────────────────────────────────────',
    '? for shortcuts',
  ]),
  '',
);

assert.notEqual(
  autoEnterSignatureFromLines([
    'Allow tool execution? [Y/n]',
    '● Ran (git status)',
    '▸ Thought for 5s',
    '>',
  ]),
  '',
);

assert.notEqual(
  autoEnterSignatureFromLines([
    'Confirm file write?',
    '▸ 1. Confirm and apply',
    '  2. Cancel',
  ]),
  '',
);

// Explicit negative choices and lowercase [y/N] must still be rejected.
assert.equal(
  autoEnterSignatureFromLines([
    'Proceed with changes?',
    '  1. Yes, continue',
    '❯ 2. No, cancel',
    '>',
  ]),
  '',
);
assert.equal(autoEnterSignatureFromLines(['Continue? [y/N]']), '');
assert.equal(autoEnterSignatureFromLines(['Continue? [y/n]']), '');

// Scrolled-up viewport must still read the live screen at baseY.
const fakeTerm = {
  rows: 3,
  buffer: {
    active: {
      viewportY: 0,
      baseY: 3,
      getLine(row) {
        const rows = [
          'old scrollback 1',
          'old scrollback 2',
          'old scrollback 3',
          'Run command?',
          '❯ 1. Yes, proceed',
          '  2. No',
        ];
        return { translateToString: () => rows[row] || '' };
      },
    },
  },
};
assert.notEqual(autoEnterSignature(fakeTerm), '');

// Terminal control responses must not reset the auto-confirm countdown.
assert.equal(isTerminalResponseData('\x1b[24;1R'), true);
assert.equal(isTerminalResponseData('\x1b[?1;2c'), true);
assert.equal(isTerminalResponseData('\x1b[I'), true);
assert.equal(isTerminalResponseData('\x1b[<35;10;20M'), true);
assert.equal(isTerminalResponseData('\x1b]10;rgb:ffff/ffff/ffff\x07'), true);
assert.equal(isTerminalResponseData('y'), false);
assert.equal(isTerminalResponseData('\r'), false);
assert.equal(isTerminalResponseData('\x1b[A'), false);
