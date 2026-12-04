export type SessionMutationMethod = 'PUT' | 'DELETE';

export interface SyncSessionItem {
  id: string;
  directory_path?: string;
  directory_name?: string;
  agent_name?: string;
  agent_command?: string;
  display_name?: string;
  title_source?: string;
}

export interface PendingSessionMutation {
  mutationId: string;
  hostId: string;
  username: string;
  sessionId: string;
  method: SessionMutationMethod;
  item?: SyncSessionItem;
  createdAt: number;
}

interface ConflictResponseBody {
  revision?: number;
  error?: string;
  message?: string;
}

export class SyncConflictError extends Error {
  readonly revision: number;
  readonly responseBody: string;

  constructor(revision: number, responseBody: string, message: string = 'Sync revision conflict (HTTP 409)') {
    super(message);
    this.name = 'SyncConflictError';
    this.revision = revision;
    this.responseBody = responseBody;
  }
}

export class SyncHttpError extends Error {
  readonly status: number;
  readonly responseBody: string;

  constructor(status: number, responseBody: string, message: string) {
    super(message);
    this.name = 'SyncHttpError';
    this.status = status;
    this.responseBody = responseBody;
  }
}

export function syncErrorForResponse(status: number, responseBody: string): Error {
  if (status === 409) {
    let revision = 0;
    let message = 'Sync revision conflict (HTTP 409)';
    try {
      const body = JSON.parse(responseBody) as ConflictResponseBody;
      if (typeof body.revision === 'number' && Number.isFinite(body.revision)) revision = body.revision;
      if (typeof body.message === 'string') message = body.message;
      else if (typeof body.error === 'string') message = body.error;
    } catch (_) {
      // Keep the response body available even when the server sends malformed JSON.
    }
    return new SyncConflictError(revision, responseBody, message);
  }
  let message = `Sync service returned HTTP ${status}`;
  try {
    const body = JSON.parse(responseBody) as ConflictResponseBody;
    if (typeof body.error === 'string') message = body.error;
    else if (typeof body.message === 'string') message = body.message;
  } catch (_) {
    // A non-JSON error response remains distinguishable through its status and raw body.
  }
  return new SyncHttpError(status, responseBody, message);
}

function normalizedSessionId(id: string): string {
  return id.replace(/-/g, '').toLowerCase();
}

export function coalesceSessionMutations(
  current: PendingSessionMutation[],
  next: PendingSessionMutation
): PendingSessionMutation[] {
  const normalizedId = normalizedSessionId(next.sessionId);
  const retained = current.filter((mutation) =>
    mutation.hostId !== next.hostId ||
    mutation.username !== next.username ||
    normalizedSessionId(mutation.sessionId) !== normalizedId
  );
  return [...retained, next];
}
