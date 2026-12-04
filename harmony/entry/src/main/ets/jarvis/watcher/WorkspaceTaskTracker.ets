export interface WorkspaceTaskObservation {
  sessionId: string;
  hostId: string;
  hostName: string;
  workspaceName: string;
  workspacePath: string;
  agentCommand: string;
  status: string;
  needsAction: boolean;
  outputTail: string;
}

export interface WorkspaceTaskTransition {
  identity: string;
  observation: WorkspaceTaskObservation;
  kind: string;
}

export function workspaceTaskIdentity(observation: WorkspaceTaskObservation): string {
  return [observation.hostId, canonicalPath(observation.workspacePath), observation.agentCommand.trim().toLowerCase(),
    observation.sessionId].join('|');
}

export function classifyWorkspaceTaskState(connectionState: string, needsAction: boolean, terminalText: string): string {
  if (connectionState === 'disconnected' || connectionState === 'closed') return 'disconnected';
  if (needsAction || /\b(approve|approval required|permission required|press enter to confirm|waiting for input)\b|需要确认|等待输入|请批准/i.test(terminalText)) {
    return 'needs_action';
  }
  if (/\b(fatal error|uncaught exception|build failed|task failed|process exited with code [1-9])\b|任务失败|执行失败|构建失败/i.test(terminalText)) {
    return 'failed';
  }
  if (/\b(task completed|all tests passed|build successful|process exited with code 0)\b|任务完成|执行完成|构建成功/i.test(terminalText)) {
    return 'completed';
  }
  return 'running';
}

export class WorkspaceTaskTracker {
  private readonly previous: Map<string, WorkspaceTaskObservation> = new Map<string, WorkspaceTaskObservation>();

  update(observations: WorkspaceTaskObservation[]): WorkspaceTaskTransition[] {
    const transitions: WorkspaceTaskTransition[] = [];
    const currentIds: Set<string> = new Set<string>();
    for (const observation of observations) {
      const identity: string = workspaceTaskIdentity(observation);
      currentIds.add(identity);
      const previous: WorkspaceTaskObservation | undefined = this.previous.get(identity);
      if (observation.needsAction && (previous === undefined || !previous.needsAction)) {
        transitions.push({ identity, observation, kind: 'needs_action' });
      }
      const normalized: string = observation.status.toLowerCase();
      if ((normalized === 'completed' || normalized === 'failed') &&
        (previous === undefined || previous.status.toLowerCase() !== normalized)) {
        transitions.push({ identity, observation, kind: normalized });
      }
      if (normalized === 'disconnected' &&
        (previous === undefined || previous.status.toLowerCase() !== normalized)) {
        transitions.push({ identity, observation, kind: normalized });
      }
      this.previous.set(identity, cloneObservation(observation));
    }
    for (const identity of this.previous.keys()) {
      if (!currentIds.has(identity)) this.previous.delete(identity);
    }
    return transitions;
  }

  clear(): void { this.previous.clear(); }
}

function canonicalPath(path: string): string {
  const trimmed: string = path.trim().replace(/\\/g, '/').replace(/\/{2,}/g, '/');
  if (trimmed.length <= 1) return trimmed.toLowerCase();
  return trimmed.replace(/\/$/, '').toLowerCase();
}

function cloneObservation(value: WorkspaceTaskObservation): WorkspaceTaskObservation {
  return { sessionId: value.sessionId, hostId: value.hostId, hostName: value.hostName,
    workspaceName: value.workspaceName, workspacePath: value.workspacePath,
    agentCommand: value.agentCommand, status: value.status, needsAction: value.needsAction,
    outputTail: value.outputTail.slice(-2400) };
}
