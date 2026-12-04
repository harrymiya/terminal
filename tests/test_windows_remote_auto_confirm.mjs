import test from 'node:test';
import assert from 'node:assert/strict';

import {
  createRemoteAutoConfirmState,
  remoteAutoConfirmMode,
  remoteAutoConfirmMonitorReady,
  withRemoteInputLease,
  createRemoteInputQueue,
  deliverRemoteEvents,
  remoteMonitorPaneName,
} from '../windows/native/web/src/remote-auto-confirm.js';

test('remote setting is host scoped and start must be acknowledged before remote mode', async () => {
  const state = createRemoteAutoConfirmState({ sessionId: 'rdt_0123456789abcdef01', hostId: 'host-a' });
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: true, state }), 'unavailable');
  state.configureReply = { protocol_version: 1, ok: true, enabled: true, delay_seconds: 3 };
  state.startReply = { protocol_version: 1, ok: true, started: true, status: 'running' };
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: true, state }), 'remote');
  state.configureReply = { protocol_version: 1, ok: true, enabled: false, delay_seconds: 3 };
  state.startReply = null;
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: false, state }), 'disabled');
  assert.equal(remoteAutoConfirmMode({ isRemote: false, enabled: true, state }), 'local');
});

test('completion monitoring remains ready while automatic confirmation is disabled', () => {
  const state = createRemoteAutoConfirmState({ sessionId: 'rdt_0123456789abcdef01', hostId: 'host-a' });
  state.configureReply = { protocol_version: 1, ok: true, enabled: false, monitoring_enabled: true };
  state.startReply = { protocol_version: 1, ok: true, started: true, status: 'running' };
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: false, state }), 'disabled');
  assert.equal(remoteAutoConfirmMonitorReady(state), true);
});

test('monitor pane identity uses the shared remote session ID after local view ID remapping', () => {
  assert.equal(remoteMonitorPaneName('aabbccdd-1122-3344-5566-77889900aabb'), 'rdt_aabbccdd1122334455');
  assert.throws(() => remoteMonitorPaneName('short'), /invalid/i);
});

test('protocol mismatch and remote failure fail closed with no local auto-confirm fallback', () => {
  const state = createRemoteAutoConfirmState({ sessionId: 'rdt_0123456789abcdef01', hostId: 'host-a' });
  state.startReply = { protocol_version: 2, ok: true, status: 'running' };
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: true, state }), 'unavailable');
  state.startReply = { protocol_version: 1, ok: false, error: 'tmux unavailable' };
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: true, state }), 'unavailable');
});

test('host-wide disable remains gated until the remote acknowledgement arrives', () => {
  const state = createRemoteAutoConfirmState({ sessionId: 'rdt_0123456789abcdef01', hostId: 'host-a' });
  state.configureReply = { protocol_version: 1, ok: true, enabled: true, delay_seconds: 3 };
  state.startReply = { protocol_version: 1, ok: true, started: true, status: 'running' };
  state.syncPending = true;
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: false, state }), 'unavailable');
  state.syncPending = false;
  state.configureReply = { protocol_version: 1, ok: true, enabled: false, delay_seconds: 3 };
  state.startReply = null;
  assert.equal(remoteAutoConfirmMode({ isRemote: true, enabled: false, state }), 'disabled');
});

test('manual bytes wait for exclusive lease, preserve order, and always release it', async () => {
  const order = [];
  const result = await withRemoteInputLease({
    acquire: async () => { order.push('acquire'); return { granted: true }; },
    send: async () => { order.push('send'); return 'sent'; },
    release: async () => { order.push('release'); },
  });
  assert.equal(result, 'sent');
  assert.deepEqual(order, ['acquire', 'send', 'release']);
});

test('denied or failed lease never sends bytes', async () => {
  const order = [];
  await assert.rejects(withRemoteInputLease({
    acquire: async () => { order.push('acquire'); return { granted: false }; },
    send: async () => { order.push('send'); },
    release: async () => { order.push('release'); },
  }), /lease/i);
  assert.deepEqual(order, ['acquire']);
});

test('input queue acquires once for a burst, preserves byte order, and releases after idle', async () => {
  const order = [];
  const queue = createRemoteInputQueue({
    acquire: async () => { order.push('acquire'); return true; },
    renew: async () => { order.push('renew'); return true; },
    release: async () => { order.push('release'); },
    send: async data => { order.push(`send:${data}`); },
    idleMs: 10,
  });
  await queue.enqueue('a');
  await queue.enqueue('b');
  await new Promise(resolve => setTimeout(resolve, 25));
  assert.deepEqual(order, ['acquire', 'send:a', 'send:b', 'release']);
  await queue.close();
});

test('remote event acknowledgement happens only after notification publication and duplicate IDs once', async () => {
  const published = [];
  const acknowledged = [];
  const events = [
    { event_id: 'one', kind: 'completed', session_id: 'rdt_a' },
    { event_id: 'one', kind: 'completed', session_id: 'rdt_a' },
    { event_id: 'two', kind: 'failed', session_id: 'rdt_b' },
  ];
  await deliverRemoteEvents(events, async event => { published.push(event.event_id); }, async id => {
    assert.ok(published.includes(id));
    acknowledged.push(id);
  });
  assert.deepEqual(published, ['one', 'two']);
  assert.deepEqual(acknowledged, ['one', 'two']);
});

test('failed local publication leaves the remote event unacknowledged for replay', async () => {
  const acknowledged = [];
  await assert.rejects(deliverRemoteEvents([
    { event_id: 'one', kind: 'completed', session_id: 'rdt_a' },
  ], async () => { throw new Error('notification permission denied'); }, async id => acknowledged.push(id)));
  assert.deepEqual(acknowledged, []);
});
