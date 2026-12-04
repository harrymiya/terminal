import { describe, expect, it } from '@ohos/hypium';
import { AgentPreset, HostProfile, OperationLogEntry, ProjectDirectory, TerminalTask, deserializeHostProfiles, serializeHostProfiles } from '../../../main/ets/model/Models';
import { PendingSessionMutation, SyncSessionItem, coalesceSessionMutations, syncErrorForResponse, SyncConflictError } from '../../../main/ets/sync/SyncConflict';
import { SyncClient } from '../../../main/ets/sync/SyncClient';
import { clampSyncInterval } from '../../../main/ets/sync/SyncCoordinator';
import { encodeUtf8, decodeUtf8, sha256Hex } from '../../../main/ets/util/Utf8';

const directories: ProjectDirectory[] = [
  { id: 'workspace-1', name: 'Project', path: '/srv/project', icon: '📁' }
];
const agents: AgentPreset[] = [
  { id: 'codex', name: 'Codex', command: 'codex', icon: '✳' }
];

const host: HostProfile = {
  id: 'host-1',
  name: 'Development',
  address: 'legacy.example',
  port: 22,
  username: 'dev user+测试!*()~',
  password: 'never-send-this-password',
  icon: '⌘',
  directories,
  syncFingerprint: 'fingerprint-1',
  syncId: 'server-sync-1',
  lanAddress: '192.168.1.20',
  externalAddress: 'dev.example.net',
  legacyAddress: 'legacy.example',
  lanPort: 2222,
  externalPort: 2200,
  agents,
  selectedAgent: 'codex',
  selectedAgentCommand: 'codex --full-auto'
};

const task: TerminalTask = {
  id: '11111111-2222-3333-4444-555555555555',
  host,
  directory: directories[0],
  agent: agents[0],
  displayName: 'Task title',
  titleSource: 'manual'
};

const logEntry: OperationLogEntry = {
  id: 'log-1', createdAt: 1700000000000, updatedAt: 1700000000100,
  hostId: host.id, hostName: host.name, sshUsername: host.username,
  directoryId: 'workspace-1', directoryName: 'Project', directoryPath: '/srv/project',
  agentId: 'codex', agentName: 'Codex', agentCommand: 'codex',
  sessionId: task.id, sessionName: 'Task title', client: 'harmonyos', action: 'open',
  account: 'alice@example.com', agentIcon: '✳', titleSource: 'manual'
};

export default function syncTest() {
  describe('Sync protocol and offline mutation behavior', () => {
    it('bounds the automatic sync interval to five through three hundred seconds', 0, () => {
      expect(clampSyncInterval(1)).assertEqual(5);
      expect(clampSyncInterval(30)).assertEqual(30);
      expect(clampSyncInterval(900)).assertEqual(300);
    });

    it('matches Java URL encoding for session usernames', 0, () => {
      const encoded = encodeUtf8('hello 世界');
      expect(decodeUtf8(encoded)).assertEqual('hello 世界');
      expect(sha256Hex('abc')).assertEqual('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(SyncClient.encodeUsernamePathSegment(host.username))
        .assertEqual('dev%20user%2B%E6%B5%8B%E8%AF%95%21*%28%29%7E');
    });

    it('coalesces only the newest mutation for the same session identity', 0, () => {
      const first: PendingSessionMutation = {
        mutationId: 'm-1', hostId: 'host-1', username: 'dev', sessionId: 'session-1',
        method: 'PUT', item: { id: 'session-1', directory_path: '/old' }, createdAt: 1
      };
      const other: PendingSessionMutation = {
        mutationId: 'm-2', hostId: 'host-2', username: 'dev', sessionId: 'session-1',
        method: 'PUT', item: { id: 'session-1', directory_path: '/other-host' }, createdAt: 2
      };
      const replacement: PendingSessionMutation = {
        mutationId: 'm-3', hostId: 'host-1', username: 'dev', sessionId: 'session-1',
        method: 'DELETE', createdAt: 3
      };
      const merged = coalesceSessionMutations([first, other], replacement);
      expect(merged.length).assertEqual(2);
      expect(merged[0].mutationId).assertEqual('m-2');
      expect(merged[1].mutationId).assertEqual('m-3');
    });

    it('applies queued PUT and DELETE mutations over a remote snapshot', 0, () => {
      const remote: SyncSessionItem[] = [
        { id: 'session-1', display_name: 'Remote old' },
        { id: 'session-2', display_name: 'Remove me' }
      ];
      const mutations: PendingSessionMutation[] = [
        {
          mutationId: 'put-1', hostId: 'host-1', username: 'dev', sessionId: 'session-1', method: 'PUT',
          item: { id: 'session-1', display_name: 'Local new' }, createdAt: 2
        },
        { mutationId: 'delete-2', hostId: 'host-1', username: 'dev', sessionId: 'session-2', method: 'DELETE', createdAt: 3 }
      ];
      const merged = SyncClient.mergeSessionItems(remote, mutations);
      expect(merged.length).assertEqual(1);
      expect(merged[0].display_name).assertEqual('Local new');
    });

    it('retains server revision details for HTTP 409 conflicts', 0, () => {
      const error = syncErrorForResponse(409, '{"revision":12,"message":"stale"}');
      expect(error instanceof SyncConflictError).assertTrue();
      expect((error as SyncConflictError).revision).assertEqual(12);
      expect((error as SyncConflictError).responseBody).assertEqual('{"revision":12,"message":"stale"}');
    });

    it('sends only the Android-compatible host fields and never SSH credentials', 0, async () => {
      const payload = await SyncClient.buildHostProfilePayload(host, 'codex --full-auto');
      const serialized = JSON.stringify(payload);
      expect(serialized.includes('never-send-this-password')).assertFalse();
      expect(serialized.includes('"password"')).assertFalse();
      expect(serialized.includes('"selected_agent_command":"codex --full-auto"')).assertTrue();
      expect(payload.legacy_keys.length).assertLarger(0);
      expect(payload.legacy_keys[0].length).assertEqual(64);
    });

    it('matches legacy host keys and reads server tombstones without persisting them', 0, async () => {
      const keys = await SyncClient.legacySyncKeys(host);
      expect(keys[0]).assertEqual(sha256Hex('manual:server-sync-1'));
      const decoded = deserializeHostProfiles(JSON.stringify([{
        id: 'canonical-host', name: 'Development', address: 'dev.example.net', port: 2200,
        username: 'dev', legacy_keys: keys, deleted: true, canonical_id: 'restored-host'
      }]));
      expect(decoded.length).assertEqual(1);
      expect(decoded[0].legacyKeys?.length).assertEqual(keys.length);
      expect(decoded[0].syncDeleted).assertTrue();
      expect(decoded[0].syncCanonicalId).assertEqual('restored-host');
      expect(serializeHostProfiles(decoded).includes('canonical_id')).assertFalse();
    });

    it('omits the local account field from operation-log sync payloads', 0, () => {
      const payload = SyncClient.operationLogPayload(logEntry);
      const serialized = JSON.stringify(payload);
      expect(serialized.includes('"host_id":"host-1"')).assertTrue();
      expect(serialized.includes('alice@example.com')).assertFalse();
      expect(serialized.includes('"account"')).assertFalse();
    });
  });
}
