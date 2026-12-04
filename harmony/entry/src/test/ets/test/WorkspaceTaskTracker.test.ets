import { describe, expect, it } from '@ohos/hypium';
import { WorkspaceTaskObservation, WorkspaceTaskTracker, classifyWorkspaceTaskState, workspaceTaskIdentity } from '../../../main/ets/jarvis/watcher/WorkspaceTaskTracker';

function observation(sessionId: string, hostId: string, path: string, status: string, needsAction: boolean = false): WorkspaceTaskObservation {
  return { sessionId, hostId, hostName: '同名主机', workspaceName: 'backend', workspacePath: path,
    agentCommand: 'codex', status, needsAction, outputTail: '' };
}

export default function workspaceTaskTrackerTest(): void {
  describe('workspace task tracker', () => {
    it('keeps same-name workspaces distinct by host and canonical path', 0, () => {
      expect(workspaceTaskIdentity(observation('s1', 'host-a', '/srv/backend', 'running')) ===
        workspaceTaskIdentity(observation('s2', 'host-b', '/srv/backend', 'running'))).assertFalse();
      expect(workspaceTaskIdentity(observation('s1', 'host-a', '/srv/backend', 'running')) ===
        workspaceTaskIdentity(observation('s3', 'host-a', '/opt/backend', 'running'))).assertFalse();
    });

    it('reports only new completion, failure, or approval transitions', 0, () => {
      const tracker: WorkspaceTaskTracker = new WorkspaceTaskTracker();
      expect(tracker.update([observation('s1', 'h1', '/srv/backend', 'running')]).length).assertEqual(0);
      expect(tracker.update([observation('s1', 'h1', '/srv/backend', 'running')]).length).assertEqual(0);
      expect(tracker.update([observation('s1', 'h1', '/srv/backend', 'running', true)]).length).assertEqual(1);
      expect(tracker.update([observation('s1', 'h1', '/srv/backend', 'running', true)]).length).assertEqual(0);
      expect(tracker.update([observation('s1', 'h1', '/srv/backend', 'completed')]).length).assertEqual(1);
    });

    it('classifies approval before completion and distinguishes disconnects and failures', 0, () => {
      expect(classifyWorkspaceTaskState('connected', false, 'Task completed')).assertEqual('completed');
      expect(classifyWorkspaceTaskState('connected', false, 'Build failed')).assertEqual('failed');
      expect(classifyWorkspaceTaskState('connected', false, 'Waiting for input; task completed')).assertEqual('needs_action');
      expect(classifyWorkspaceTaskState('disconnected', false, '')).assertEqual('disconnected');
      expect(classifyWorkspaceTaskState('connected', false, 'working')).assertEqual('running');
      const tracker: WorkspaceTaskTracker = new WorkspaceTaskTracker();
      expect(tracker.update([observation('s2', 'h1', '/srv/backend', 'disconnected')]).length).assertEqual(1);
      expect(tracker.update([observation('s2', 'h1', '/srv/backend', 'disconnected')]).length).assertEqual(0);
    });
  });
}
