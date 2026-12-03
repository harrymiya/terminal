import { AgentPreset, HostProfile, OperationLogEntry, ProjectDirectory, TerminalTask } from '../model/Models';

export function mergeOperationLogs(local: OperationLogEntry[], remote: OperationLogEntry[], account: string,
  limit: number = 200): OperationLogEntry[] {
  const normalizedAccount: string = account.trim().toLowerCase() || 'local';
  const byId: Map<string, OperationLogEntry> = new Map<string, OperationLogEntry>();
  for (const entry of [...remote, ...local]) {
    const current: OperationLogEntry | undefined = byId.get(entry.id);
    if (current !== undefined && current.updatedAt > entry.updatedAt) continue;
    byId.set(entry.id, {
      id: entry.id,
      createdAt: entry.createdAt,
      updatedAt: entry.updatedAt,
      hostId: entry.hostId,
      hostName: entry.hostName,
      sshUsername: entry.sshUsername,
      directoryId: entry.directoryId,
      directoryName: entry.directoryName,
      directoryPath: entry.directoryPath,
      agentId: entry.agentId,
      agentName: entry.agentName,
      agentCommand: entry.agentCommand,
      sessionId: entry.sessionId,
      sessionName: entry.sessionName,
      client: entry.client,
      action: entry.action,
      account: normalizedAccount,
      agentIcon: entry.agentIcon,
      titleSource: entry.titleSource
    });
  }
  return Array.from(byId.values()).sort((a, b) => b.createdAt - a.createdAt).slice(0, Math.min(200, Math.max(1, limit)));
}

export function restoreTaskFromLog(entry: OperationLogEntry, hosts: HostProfile[], agents: AgentPreset[]): TerminalTask | undefined {
  const host: HostProfile | undefined = hosts.find((candidate: HostProfile): boolean => candidate.id === entry.hostId) ??
    hosts.find((candidate: HostProfile): boolean => candidate.name === entry.hostName &&
      (entry.sshUsername.length === 0 || candidate.username === entry.sshUsername));
  if (host === undefined || entry.directoryPath.trim().length === 0 || entry.agentCommand.trim().length === 0) return undefined;
  const directory: ProjectDirectory = host.directories.find((candidate: ProjectDirectory): boolean =>
    candidate.path === entry.directoryPath || (entry.directoryId.length > 0 && candidate.id === entry.directoryId)) ?? {
    id: entry.directoryId.length > 0 ? entry.directoryId : `history-dir-${Math.abs(hashText(entry.directoryPath))}`,
    name: entry.directoryName.trim() || entry.directoryPath,
    path: entry.directoryPath,
    icon: '📁'
  };
  const hostAgents: AgentPreset[] = host.agents ?? [];
  const agent: AgentPreset = hostAgents.find((candidate: AgentPreset): boolean => candidate.command === entry.agentCommand || candidate.id === entry.agentId) ??
    agents.find((candidate: AgentPreset): boolean => candidate.command === entry.agentCommand || candidate.id === entry.agentId) ?? {
      id: entry.agentId.trim() || `history-agent-${Math.abs(hashText(entry.agentCommand))}`,
      name: entry.agentName.trim() || entry.agentCommand,
      command: entry.agentCommand,
      icon: entry.agentIcon.trim() || '✳'
    };
  return {
    id: entry.sessionId.trim() || `history-${entry.id}`,
    host,
    directory,
    agent,
    displayName: entry.sessionName.trim() || `${directory.name} · ${agent.name}`,
    titleSource: entry.titleSource.trim() || 'default'
  };
}

function hashText(value: string): number {
  let hash: number = 2166136261;
  for (let index: number = 0; index < value.length; index++) hash = Math.imul(hash ^ value.charCodeAt(index), 16777619) >>> 0;
  return hash;
}
