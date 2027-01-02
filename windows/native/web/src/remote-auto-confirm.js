export const REMOTE_AUTO_CONFIRM_PROTOCOL_VERSION = 1;

export function remoteMonitorPaneName(remoteSessionId) {
  const suffix = String(remoteSessionId || '').replace(/[^0-9a-f]/gi, '').slice(0, 18).toLowerCase();
  if (suffix.length < 8) throw new Error('Remote session ID is invalid for auto-confirm coordination.');
  return `rdt_${suffix}`;
}

export function createRemoteAutoConfirmState({ sessionId, hostId }) {
  return {
    sessionId: String(sessionId || ''),
    hostId: String(hostId || ''),
    configureReply: null,
    startReply: null,
    error: '',
    ready: false,
    monitorReady: false,
    syncPending: false,
  };
}

function validReply(reply) {
  return reply?.protocol_version === REMOTE_AUTO_CONFIRM_PROTOCOL_VERSION && reply?.ok === true;
}

export function remoteAutoConfirmMonitorReady(state) {
  return validReply(state?.configureReply) && state.configureReply.monitoring_enabled === true &&
    validReply(state?.startReply) && state.startReply.status === 'running';
}

export function remoteAutoConfirmMode({ isRemote, enabled, state }) {
  if (!isRemote) return 'local';
  const configured = validReply(state?.configureReply) && state.configureReply.enabled === true;
  const started = validReply(state?.startReply) && state.startReply.status === 'running';
  const explicitlyDisabled = validReply(state?.configureReply) && state.configureReply.enabled === false;
  if (state?.syncPending) return 'unavailable';
  if (enabled) return configured && started ? 'remote' : 'unavailable';
  if (configured && started) return 'remote';
  if (explicitlyDisabled || state?.error) return 'disabled';
  return 'disabled';
}

export async function withRemoteInputLease({ acquire, send, release }) {
  const result = await acquire();
  const granted = result === true || result?.granted === true;
  if (!granted) throw new Error('Remote input lease was not granted; terminal input was not sent.');
  try {
    return await send();
  } finally {
    await release();
  }
}

export function createRemoteInputQueue({ acquire, renew, release, send, onError = () => {}, idleMs = 4000, leaseMs = 8000, now = Date.now }) {
  let chain = Promise.resolve();
  let leaseUntil = 0;
  let lastInputAt = 0;
  let generation = 0;
  let releaseTimer = null;
  let renewInFlight = null;
  let closed = false;
  const renewMargin = Math.min(2000, leaseMs / 4);
  const ensureLease = async (renewLease = false) => {
    const result = await (renewLease ? renew() : acquire());
    if (!(result === true || result?.granted === true))
      throw new Error(renewLease ? 'Remote input lease renewal failed; terminal input was not sent.' : 'Remote input lease was not granted; terminal input was not sent.');
    leaseUntil = now() + leaseMs;
  };
  const renewInBackground = () => {
    if (closed || renewInFlight) return;
    renewInFlight = renew().then(result => {
      if (result === true || result?.granted === true) {
        leaseUntil = now() + leaseMs;
      } else {
        leaseUntil = 0;
        onError(new Error('Remote input lease renewal failed; terminal input was not sent.'));
      }
    }).catch(error => {
      leaseUntil = 0;
      onError(error);
    }).finally(() => {
      renewInFlight = null;
    });
  };
  const scheduleRelease = () => {
    generation += 1;
    const scheduledGeneration = generation;
    clearTimeout(releaseTimer);
    releaseTimer = setTimeout(() => {
      chain = chain.then(async () => {
        if (closed || scheduledGeneration !== generation || now() - lastInputAt < idleMs || leaseUntil === 0) return;
        await release();
        leaseUntil = 0;
      }).catch(onError);
    }, idleMs);
  };
  return {
    enqueue(data) {
      if (closed || !data) return Promise.resolve(false);
      lastInputAt = now();
      clearTimeout(releaseTimer);
      chain = chain.then(async () => {
        if (closed) return false;
        const current = now();
        if (leaseUntil === 0 || current >= leaseUntil) await ensureLease(leaseUntil !== 0);
        else if (current >= leaseUntil - renewMargin) renewInBackground();
        await send(data);
        scheduleRelease();
        return true;
      }).catch(error => { onError(error); return false; });
      return chain;
    },
    touch() {
      if (closed) return;
      lastInputAt = now();
      clearTimeout(releaseTimer);
      const current = now();
      if (leaseUntil === 0 || current >= leaseUntil) {
        if (!renewInFlight) {
          renewInFlight = acquire().then(result => {
            if (result === true || result?.granted === true) {
              leaseUntil = now() + leaseMs;
            } else {
              leaseUntil = 0;
            }
          }).catch(() => {
            leaseUntil = 0;
          }).finally(() => {
            renewInFlight = null;
            scheduleRelease();
          });
        }
      } else if (current >= leaseUntil - renewMargin) {
        renewInBackground();
        scheduleRelease();
      } else {
        scheduleRelease();
      }
    },
    setFocused(value) {
      if (closed) return Promise.resolve(false);
      if (value) {
        lastInputAt = now();
        clearTimeout(releaseTimer);
        chain = chain.then(async () => {
          if (!closed && leaseUntil === 0) await ensureLease(false);
          scheduleRelease();
          return true;
        }).catch(error => { onError(error); return false; });
        return chain;
      }
      scheduleRelease();
      return Promise.resolve(true);
    },
    async close() {
      closed = true;
      clearTimeout(releaseTimer);
      await chain;
      if (leaseUntil !== 0) {
        try { await release(); } catch (error) { onError(error); }
        finally { leaseUntil = 0; }
      }
    },
  };
}

export async function deliverRemoteEvents(events, publish, acknowledge) {
  const seen = new Set();
  for (const event of events || []) {
    const id = String(event?.event_id || '');
    if (!id || seen.has(id)) continue;
    seen.add(id);
    await publish(event);
    await acknowledge(id);
  }
}
