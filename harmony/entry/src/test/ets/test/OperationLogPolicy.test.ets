import { describe, expect, it } from '@ohos/hypium';
import { HostProfile, AgentPreset, OperationLogEntry } from '../../../main/ets/model/Models';
import { mergeOperationLogs, restoreTaskFromLog } from '../../../main/ets/history/OperationLogPolicy';

const host: HostProfile = {
  id: 'host-1', name: 'dev', address: 'dev.example', port: 22, username: 'alice', icon: '🖥', directories: [],
  syncFingerprint: '', syncId: '', lanAddress: '', externalAddress: '', legacyAddress: '', lanPort: 0, externalPort: 0
};
const agent: AgentPreset = { id: 'codex', name: 'Codex', command: 'codex', icon: '✳' };
const entry: OperationLogEntry = {
  id: 'log-1', createdAt: 100, updatedAt: 100, hostId: 'host-1', hostName: 'dev', sshUsername: 'alice',
  directoryId: 'dir-1', directoryName: 'repo', directoryPath: '/work/repo', agentId: 'codex', agentName: 'Codex',
  agentCommand: 'codex', sessionId: 'session-1', sessionName: 'fix bug', client: 'android', action: 'open', account: 'alice',
  agentIcon: '✳', titleSource: 'manual'
};

function testLog(id: string, createdAt: number, updatedAt: number, sessionName: string): OperationLogEntry {
  return {
    id, createdAt, updatedAt, hostId: entry.hostId, hostName: entry.hostName, sshUsername: entry.sshUsername,
    directoryId: entry.directoryId, directoryName: entry.directoryName, directoryPath: entry.directoryPath,
    agentId: entry.agentId, agentName: entry.agentName, agentCommand: entry.agentCommand,
    sessionId: entry.sessionId, sessionName, client: entry.client, action: entry.action, account: entry.account,
    agentIcon: entry.agentIcon, titleSource: entry.titleSource
  };
}

export default function operationLogPolicyTest(): void {
  describe('Operation log restore policy', () => {
    it('merges by latest update, scopes the active account, and caps history', 0, () => {
      const older: OperationLogEntry = testLog('log-1', 100, 100, 'old title');
      const newer: OperationLogEntry = testLog('log-1', 100, 200, 'new title');
      const merged = mergeOperationLogs([newer], [older], ' Alice ', 200);
      expect(merged.length).assertEqual(1);
      expect(merged[0].sessionName).assertEqual('new title');
      expect(merged[0].account).assertEqual('alice');
      const many: OperationLogEntry[] = [];
      for (let index: number = 0; index < 205; index++) many.push(testLog(`log-${index}`, index, index, 'history'));
      expect(mergeOperationLogs([], many, 'alice', 200).length).assertEqual(200);
    });

    it('reconstructs a task from matching host, workspace and agent', 0, () => {
      const restored = restoreTaskFromLog(entry, [host], [agent]);
      expect(restored?.host.id).assertEqual('host-1');
      expect(restored?.directory.path).assertEqual('/work/repo');
      expect(restored?.agent.command).assertEqual('codex');
      expect(restored?.displayName).assertEqual('fix bug');
      expect(restored?.id).assertEqual('session-1');
    });

    it('rejects missing hosts and preserves missing workspaces and agents from history', 0, () => {
      expect(restoreTaskFromLog(entry, [], [agent])).assertEqual(undefined);
      const restored = restoreTaskFromLog(entry, [host], []);
      expect(restored?.directory.path).assertEqual('/work/repo');
      expect(restored?.agent.command).assertEqual('codex');
    });
  });
}
