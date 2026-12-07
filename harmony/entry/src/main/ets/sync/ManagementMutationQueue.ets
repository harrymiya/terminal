/** Account-scoped durable work needed to keep local management edits from being overwritten by sync. */
export interface PendingManagementSync {
  hostUpserts: string[];
  hostDeletes: string[];
  workspaceHostIds: string[];
  workspaceOrderHostIds: string[];
  agentsDirty: boolean;
}

export function emptyManagementSync(): PendingManagementSync {
  return { hostUpserts: [], hostDeletes: [], workspaceHostIds: [], workspaceOrderHostIds: [], agentsDirty: false };
}

export function normalizeManagementSync(source: PendingManagementSync): PendingManagementSync {
  return {
    hostUpserts: uniqueIds(source.hostUpserts),
    hostDeletes: uniqueIds(source.hostDeletes),
    workspaceHostIds: uniqueIds(source.workspaceHostIds),
    workspaceOrderHostIds: uniqueIds(source.workspaceOrderHostIds),
    agentsDirty: source.agentsDirty === true
  };
}

export function markHostDirty(source: PendingManagementSync, hostId: string): PendingManagementSync {
  const id: string = hostId.trim();
  if (id.length === 0) return normalizeManagementSync(source);
  const next: PendingManagementSync = normalizeManagementSync(source);
  next.hostDeletes = next.hostDeletes.filter((value: string): boolean => value !== id);
  next.hostUpserts = appendUnique(next.hostUpserts, id);
  return next;
}

export function markHostDeleted(source: PendingManagementSync, hostId: string): PendingManagementSync {
  const id: string = hostId.trim();
  if (id.length === 0) return normalizeManagementSync(source);
  const next: PendingManagementSync = normalizeManagementSync(source);
  next.hostUpserts = next.hostUpserts.filter((value: string): boolean => value !== id);
  next.workspaceHostIds = next.workspaceHostIds.filter((value: string): boolean => value !== id);
  next.workspaceOrderHostIds = next.workspaceOrderHostIds.filter((value: string): boolean => value !== id);
  next.hostDeletes = appendUnique(next.hostDeletes, id);
  return next;
}

export function markWorkspaceDirty(source: PendingManagementSync, hostId: string): PendingManagementSync {
  const id: string = hostId.trim();
  if (id.length === 0) return normalizeManagementSync(source);
  const next: PendingManagementSync = normalizeManagementSync(source);
  if (!next.hostDeletes.includes(id)) next.workspaceHostIds = appendUnique(next.workspaceHostIds, id);
  return next;
}

export function markWorkspaceOrderDirty(source: PendingManagementSync, hostId: string): PendingManagementSync {
  const id: string = hostId.trim();
  if (id.length === 0) return normalizeManagementSync(source);
  const next: PendingManagementSync = markWorkspaceDirty(source, id);
  if (!next.hostDeletes.includes(id)) next.workspaceOrderHostIds = appendUnique(next.workspaceOrderHostIds, id);
  return next;
}

export function markAgentsDirty(source: PendingManagementSync): PendingManagementSync {
  const next: PendingManagementSync = normalizeManagementSync(source);
  next.agentsDirty = true;
  return next;
}

export function remapPendingHostId(source: PendingManagementSync, oldId: string, newId: string): PendingManagementSync {
  const oldValue: string = oldId.trim();
  const newValue: string = newId.trim();
  const next: PendingManagementSync = normalizeManagementSync(source);
  if (oldValue.length === 0 || newValue.length === 0 || oldValue === newValue) return next;
  if (next.hostUpserts.includes(oldValue)) {
    next.hostUpserts = next.hostUpserts.filter((value: string): boolean => value !== oldValue);
    next.hostUpserts = appendUnique(next.hostUpserts, newValue);
  }
  if (next.hostDeletes.includes(oldValue)) {
    next.hostDeletes = next.hostDeletes.filter((value: string): boolean => value !== oldValue);
    next.hostDeletes = appendUnique(next.hostDeletes, newValue);
  }
  if (next.workspaceHostIds.includes(oldValue)) {
    next.workspaceHostIds = next.workspaceHostIds.filter((value: string): boolean => value !== oldValue);
    next.workspaceHostIds = appendUnique(next.workspaceHostIds, newValue);
  }
  if (next.workspaceOrderHostIds.includes(oldValue)) {
    next.workspaceOrderHostIds = next.workspaceOrderHostIds.filter((value: string): boolean => value !== oldValue);
    next.workspaceOrderHostIds = appendUnique(next.workspaceOrderHostIds, newValue);
  }
  return next;
}

export function clearHostUpsert(source: PendingManagementSync, hostId: string): PendingManagementSync {
  const next: PendingManagementSync = normalizeManagementSync(source);
  next.hostUpserts = next.hostUpserts.filter((value: string): boolean => value !== hostId);
  return next;
}

export function clearHostDelete(source: PendingManagementSync, hostId: string): PendingManagementSync {
  const next: PendingManagementSync = normalizeManagementSync(source);
  next.hostDeletes = next.hostDeletes.filter((value: string): boolean => value !== hostId);
  return next;
}

export function clearWorkspaceMutation(source: PendingManagementSync, hostId: string): PendingManagementSync {
  const next: PendingManagementSync = normalizeManagementSync(source);
  next.workspaceHostIds = next.workspaceHostIds.filter((value: string): boolean => value !== hostId);
  next.workspaceOrderHostIds = next.workspaceOrderHostIds.filter((value: string): boolean => value !== hostId);
  return next;
}

export function clearAgentsMutation(source: PendingManagementSync): PendingManagementSync {
  const next: PendingManagementSync = normalizeManagementSync(source);
  next.agentsDirty = false;
  return next;
}

function appendUnique(items: string[], value: string): string[] {
  return items.includes(value) ? items : [...items, value];
}

function uniqueIds(items: string[] | undefined): string[] {
  if (!Array.isArray(items)) return [];
  const result: string[] = [];
  items.forEach((value: string): void => {
    const id: string = typeof value === 'string' ? value.trim() : '';
    if (id.length > 0 && !result.includes(id)) result.push(id);
  });
  return result;
}
