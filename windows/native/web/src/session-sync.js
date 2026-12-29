/**
 * Pure session-sync reconciliation helpers shared by the Windows WebView UI
 * and Node automated tests.
 */

export function normalizeSessionId(id) {
  return String(id ?? '').replaceAll('-', '').toLowerCase();
}

export function isValidSessionId(id) {
  return /^[0-9a-f]{32}$/.test(normalizeSessionId(id));
}

export function formatSessionTitle({ workspace, agent, title }) {
  const workspaceName = String(workspace?.name || workspace?.path || '');
  const agentName = String(agent?.name || agent?.command || '');
  const current = String(title || '');
  if (!workspaceName) return current || agentName;
  if (!agentName) return current || workspaceName;
  const legacyDefault = `${workspaceName} · ${agentName}`;
  return !current || current === legacyDefault ? `${agentName} · ${workspaceName}` : current;
}

export function sessionWorkspaceLabel(session) {
  const workspaceName = String(session?.workspace?.name || session?.workspace?.path || '');
  const agentName = String(session?.agent?.name || session?.agent?.command || '');
  const title = formatSessionTitle({
    workspace: session?.workspace,
    agent: session?.agent,
    title: session?.title,
  });
  return title === `${agentName} · ${workspaceName}` ? workspaceName : title || workspaceName;
}

export function developerGroupCode(groupNumber) {
  let value = Number(groupNumber);
  if (!Number.isInteger(value) || value < 0) return '';
  let code = '';
  do {
    code = String.fromCharCode(65 + (value % 26)) + code;
    value = Math.floor(value / 26) - 1;
  } while (value >= 0);
  return code;
}

export function formatDeveloperGroupHeading(developerName, groupCode) {
  const name = String(developerName || '开发者');
  return groupCode ? `${groupCode}. ${name}` : name;
}

export function formatSingleInstanceLabel(session, groupCode = '') {
  const title = formatSessionTitle({
    workspace: session?.workspace,
    agent: session?.agent,
    title: session?.title,
  });
  return groupCode ? `${groupCode}. ${title}` : title;
}

export function formatGroupedInstanceLabel(session, groupIndex, groupCode = '') {
  return `${groupCode}${groupIndex}.${sessionWorkspaceLabel(session)}`;
}

export function formatWorkspaceInstanceLabel(session, groupCode = '', workspaceNumber = null) {
  const number = Number(workspaceNumber);
  const suffix = Number.isInteger(number) && number > 0 ? String(number) : '';
  const code = `${groupCode}${suffix}`;
  const label = sessionWorkspaceLabel(session);
  return code ? `${code}. ${label}` : label;
}

export function groupSessionsByDeveloper(sessions) {
  const groups = new Map();
  for (const session of sessions) {
    const agentName = String(session?.agent?.name || '');
    const command = String(session?.agent?.command || '');
    const key = agentName || command ? `${agentName}\0${command}` : String(session?.id || '');
    const group = groups.get(key) ?? [];
    group.push(session);
    groups.set(key, group);
  }
  return [...groups].map(([key, groupedSessions]) => ({ key, sessions: groupedSessions }));
}

export function annotateSessionGroups(sessions, {
  developerIndexForSession,
  workspaceIndexForSession,
} = {}) {
  const annotations = new Map();
  let groupOrder = 0;
  for (const group of groupSessionsByDeveloper(sessions)) {
    const grouped = group.sessions.length >= 2;
    const developerGroup = String(group.sessions[0]?.agent?.name || group.sessions[0]?.agent?.command || '开发者');
    const configuredDeveloperIndex = Number(developerIndexForSession?.(group.sessions[0]));
    const developerOrderIndex = Number.isInteger(configuredDeveloperIndex) && configuredDeveloperIndex >= 0
      ? configuredDeveloperIndex
      : groupOrder;
    const groupCode = developerGroupCode(developerOrderIndex);
    groupOrder += 1;
    const developerHeading = formatDeveloperGroupHeading(developerGroup, groupCode);
    const instanceCounts = new Map();
    group.sessions.forEach((session, idx) => {
      const developerIndex = idx + 1;
      const groupIndex = grouped ? developerIndex : null;
      const configuredWorkspaceIndex = Number(workspaceIndexForSession?.(session));
      const workspaceIndex = Number.isInteger(configuredWorkspaceIndex) && configuredWorkspaceIndex >= 0
        ? configuredWorkspaceIndex
        : null;
      const baseCode = workspaceIndex !== null
        ? `${groupCode}${workspaceIndex + 1}`
        : grouped ? `${groupCode}${developerIndex}` : groupCode;
      const occurrence = (instanceCounts.get(baseCode) || 0) + 1;
      instanceCounts.set(baseCode, occurrence);
      const instanceCode = occurrence === 1 ? baseCode : `${baseCode}-${occurrence}`;
      const defaultLabel = workspaceIndex !== null
        ? formatWorkspaceInstanceLabel(session, groupCode, workspaceIndex + 1)
        : grouped
          ? formatGroupedInstanceLabel(session, developerIndex, groupCode)
          : formatSingleInstanceLabel(session, groupCode);
      const key = session?.id || session;
      annotations.set(key, {
        grouped,
        developerGroup,
        developerHeading,
        groupCode,
        developerIndex,
        developerOrderIndex,
        groupIndex,
        workspaceIndex,
        instanceCode,
        instanceLabel: occurrence === 1 ? defaultLabel : `${instanceCode}. ${sessionWorkspaceLabel(session)}`,
      });
    });
  }
  return annotations;
}

export function buildSessionSyncItem({ id, workspace, agent, title, titleSource = 'default' }) {
  const normalizedId = normalizeSessionId(id);
  const directoryPath = String(workspace?.path ?? '');
  const directoryName = String(workspace?.name || directoryPath);
  const agentCommand = String(agent?.command ?? '');
  const agentName = String(agent?.name || agentCommand);
  const displayName = formatSessionTitle({ workspace, agent, title });
  return {
    id: normalizedId,
    directory_path: directoryPath,
    directory_name: directoryName,
    agent_name: agentName,
    agent_command: agentCommand,
    display_name: displayName,
    title_source: titleSource,
  };
}

export function findExistingSession(sessions, { id = '', hostId = '', directoryPath = '', agentCommand = '' }) {
  const normalizedId = normalizeSessionId(id);
  const list = [...sessions];
  if (normalizedId) {
    const byId = list.find(
      (session) =>
        normalizeSessionId(session.id) === normalizedId ||
        normalizeSessionId(session.remoteId) === normalizedId,
    );
    if (byId) return byId;
  }
  if (hostId && directoryPath && agentCommand) {
    return (
      list.find(
        (session) =>
          session.host?.id === hostId &&
          String(session.workspace?.path || '').toLowerCase() === String(directoryPath).toLowerCase() &&
          session.agent?.command === agentCommand,
      ) || null
    );
  }
  return null;
}

export function findExistingSyncedSession(sessions, { id = '', hostId = '' }) {
  const normalizedId = normalizeSessionId(id);
  if (!normalizedId || !hostId) return null;
  return [...sessions].find((session) =>
    session.host?.id === hostId &&
    (normalizeSessionId(session.id) === normalizedId || normalizeSessionId(session.remoteId) === normalizedId),
  ) || null;
}

export function mergeSessionSyncItems(remoteItems, mutations = []) {
  const merged = new Map();
  for (const item of remoteItems || []) {
    const id = normalizeSessionId(item?.id);
    if (id) merged.set(id, { ...item, id });
  }
  for (const mutation of mutations || []) {
    const id = normalizeSessionId(mutation?.session_id);
    if (!id) continue;
    if (mutation.method === 'DELETE') {
      merged.delete(id);
    } else if (mutation.method === 'PUT' && mutation.item) {
      merged.set(id, { ...mutation.item, id });
    }
  }
  return [...merged.values()];
}

export function planSyncedSessionChanges({
  currentSessions,
  hosts,
  syncedHosts,
  remappedHosts = {},
  dedupeByWorkspace = true,
  now = Date.now(),
  gracePeriodMs = 15_000,
  maxSessions = 20,
}) {
  const hostsById = new Map((hosts || []).map((host) => [host.id, host]));
  const syncedEntries = Object.entries(syncedHosts || {});
  const syncedByHost = new Map(
    syncedEntries.map(([hostId, items]) => [hostId, Array.isArray(items) ? items : []]),
  );

  const hostUpdates = [];
  const renames = [];
  const toClose = [];
  const remainingSessions = [];
  const claimedWorkspaceAgents = new Set();

  for (const session of currentSessions) {
    const currentHostId = session.host?.id || '';
    const effectiveHostId = remappedHosts[currentHostId] || currentHostId;
    const latestHost = hostsById.get(effectiveHostId);

    if (!latestHost) {
      if (now - (session.startedAt || 0) > gracePeriodMs) {
        toClose.push(session.id);
        continue;
      }
      remainingSessions.push(session);
      continue;
    }

    if (
      latestHost.id !== currentHostId ||
      JSON.stringify(latestHost) !== JSON.stringify(session.host)
    ) {
      hostUpdates.push({ sessionId: session.id, host: { ...latestHost } });
    }

    if (!syncedByHost.has(effectiveHostId)) {
      remainingSessions.push({ ...session, host: { ...latestHost } });
      continue;
    }

    const items = syncedByHost.get(effectiveHostId);
    const remoteIds = new Set(items.map((item) => normalizeSessionId(item?.id)).filter(Boolean));
    const sessionRemoteId = normalizeSessionId(session.remoteId || session.id);
    const matched = items.find((item) =>
      normalizeSessionId(item?.id) === sessionRemoteId ||
      normalizeSessionId(item?.id) === normalizeSessionId(session.id),
    );
    const workspacePath = String(session.workspace?.path || '').toLowerCase();
    const agentCommand = String(session.agent?.command || '');
    const workspaceAgentKey = dedupeByWorkspace && workspacePath && agentCommand
      ? `${effectiveHostId}\0${workspacePath}\0${agentCommand}`
      : '';
    const duplicateWorkspaceAgent = workspaceAgentKey && claimedWorkspaceAgents.has(workspaceAgentKey);
    if (duplicateWorkspaceAgent) {
      if (now - (session.startedAt || 0) > gracePeriodMs) {
        toClose.push(session.id);
      } else {
        remainingSessions.push({ ...session, host: { ...latestHost } });
      }
      continue;
    }

    if (matched) {
      if (workspaceAgentKey) claimedWorkspaceAgents.add(workspaceAgentKey);
      const nextRemoteId = normalizeSessionId(matched.id) || sessionRemoteId;
      const keepLocalTitle = (session.titleSource === 'manual' && matched.title_source !== 'manual')
        || (session.titleSource === 'agent' && (!matched.title_source || matched.title_source === 'default'));
      const nextTitle = formatSessionTitle({
        workspace: session.workspace,
        agent: session.agent,
        title: keepLocalTitle
          ? session.title
          : matched.display_name || session.title,
      });
      const nextTitleSource = keepLocalTitle
        ? session.titleSource
        : matched.title_source || 'default';
      if (nextRemoteId !== sessionRemoteId || (matched.display_name && matched.display_name !== session.title) || nextTitleSource !== session.titleSource) {
        renames.push({ sessionId: session.id, remoteId: nextRemoteId, title: nextTitle, titleSource: nextTitleSource });
      }
      remainingSessions.push({
        ...session,
        remoteId: nextRemoteId,
        title: nextTitle,
        titleSource: nextTitleSource,
        host: { ...latestHost },
      });
    } else if (!remoteIds.has(sessionRemoteId) && now - (session.startedAt || 0) > gracePeriodMs) {
      toClose.push(session.id);
    } else {
      if (workspaceAgentKey) claimedWorkspaceAgents.add(workspaceAgentKey);
      remainingSessions.push({ ...session, host: { ...latestHost } });
    }
  }

  const toOpen = [];
  const plannedWorkspaceAgents = new Set(claimedWorkspaceAgents);
  for (const [hostId, items] of syncedByHost.entries()) {
    const host = hostsById.get(hostId);
    if (!host) continue;
    for (const item of items) {
      if (remainingSessions.length + toOpen.length >= maxSessions) break;
      if (!isValidSessionId(item?.id) || !item?.directory_path || !item?.agent_command) continue;
      const workspaceAgentKey = dedupeByWorkspace
        ? `${hostId}\0${String(item.directory_path).toLowerCase()}\0${item.agent_command}`
        : '';
      if (workspaceAgentKey && plannedWorkspaceAgents.has(workspaceAgentKey)) continue;
      const plannedSessions = [...remainingSessions, ...toOpen.map((entry) => ({
        id: normalizeSessionId(entry.item.id),
        remoteId: normalizeSessionId(entry.item.id),
        host: entry.host,
      }))];
      const sessionId = normalizeSessionId(item.id);
      const existing = findExistingSyncedSession(plannedSessions, { id: sessionId, hostId: host.id });
      if (!existing) {
        toOpen.push({ host, item: { ...item, id: sessionId } });
        if (workspaceAgentKey) plannedWorkspaceAgents.add(workspaceAgentKey);
      }
    }
  }

  return { hostUpdates, renames, toClose, toOpen };
}
