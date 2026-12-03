import { describe, expect, it } from '@ohos/hypium';
import {
  AccountSettings,
  AgentPreset,
  HostProfile,
  OperationLogEntry,
  ProjectDirectory,
  defaultAccountSettings,
  deserializeAccountSettings,
  deserializeHostProfiles,
  deserializeHostProfilesForMigration,
  deserializeOperationLogEntry,
  normalizeAccountName,
  serializeAccountSettings,
  serializeHostProfiles,
  serializeOperationLogEntry
} from '../../../main/ets/model/Models';

const sampleDirectories: ProjectDirectory[] = [
  { id: 'workspace-1', name: 'Project', path: '/srv/project', icon: '📁' }
];

const sampleAgents: AgentPreset[] = [
  { id: 'codex', name: 'Codex', command: 'codex', icon: '✳' }
];

const sampleHost: HostProfile = {
  id: 'host-1',
  name: 'Development',
  address: 'legacy.example',
  port: 22,
  username: 'dev',
  password: 'never-write-this',
  icon: '⌘',
  directories: sampleDirectories,
  syncFingerprint: 'fingerprint-1',
  syncId: 'server-sync-1',
  lanAddress: '192.168.1.20',
  externalAddress: 'dev.example.net',
  legacyAddress: 'legacy.example',
  lanPort: 2222,
  externalPort: 2200,
  agents: sampleAgents,
  selectedAgent: 'codex',
  selectedAgentCommand: 'codex --full-auto'
};

export default function modelsTest() {
  describe('Harmony domain model codecs', () => {
    it('normalizes account names deterministically', 0, () => {
      expect(normalizeAccountName('  Alice@Example.COM ')).assertEqual('alice@example.com');
      expect(normalizeAccountName('   ')).assertEqual('local');
    });

    it('serializes hosts in stable JSON without credentials', 0, () => {
      const serialized = serializeHostProfiles([sampleHost]);
      const decoded = deserializeHostProfiles(serialized);
      expect(serialized.includes('never-write-this')).assertFalse();
      expect(serialized.includes('"password"')).assertFalse();
      expect(decoded.length).assertEqual(1);
      expect(decoded[0].id).assertEqual('host-1');
      expect(decoded[0].externalAddress).assertEqual('dev.example.net');
      expect(decoded[0].directories[0].path).assertEqual('/srv/project');
      expect(decoded[0].password === undefined).assertTrue();
      expect(serializeHostProfiles(decoded)).assertEqual(serialized);
    });

    it('migrates legacy host fields to explicit endpoints', 0, () => {
      const legacy = '[{"id":"old-host","name":"Legacy","address":"old.example","port":2022,"username":"alice","selected_agent_id":"codex"}]';
      const host = deserializeHostProfiles(legacy)[0];
      expect(host.externalAddress).assertEqual('old.example');
      expect(host.legacyAddress).assertEqual('old.example');
      expect(host.externalPort).assertEqual(2022);
      expect(host.lanPort).assertEqual(2022);
      expect(host.selectedAgent).assertEqual('codex');
    });

    it('exposes old host passwords only to the explicit migration path', 0, () => {
      const legacy = '[{"id":"legacy","name":"Legacy","address":"legacy.example",' +
        '"port":22,"username":"alice","password":"old-password"}]';
      const normal = deserializeHostProfiles(legacy);
      const migration = deserializeHostProfilesForMigration(legacy);
      expect(normal[0].password === undefined).assertTrue();
      expect(migration[0].password).assertEqual('old-password');
      expect(serializeHostProfiles(migration).includes('old-password')).assertFalse();
    });

    it('keeps operation-log JSON compatible with the existing sync payload', 0, () => {
      const entry: OperationLogEntry = {
        id: 'session-1',
        createdAt: 1700000000000,
        updatedAt: 1700000000123,
        hostId: 'host-1',
        hostName: 'Development',
        sshUsername: 'dev',
        directoryId: 'workspace-1',
        directoryName: 'Project',
        directoryPath: '/srv/project',
        agentId: 'codex',
        agentName: 'Codex',
        agentCommand: 'codex',
        sessionId: 'session-1',
        sessionName: 'Task title',
        client: 'harmonyos',
        action: 'open',
        account: ' Alice@Example.COM ',
        agentIcon: '✳',
        titleSource: 'manual'
      };
      const serialized = serializeOperationLogEntry(entry);
      const restored = deserializeOperationLogEntry(serialized);
      expect(serialized.includes('"host_id":"host-1"')).assertTrue();
      expect(serialized.includes('"created_at":1700000000000')).assertTrue();
      expect(serialized.includes('"agent_command":"codex"')).assertTrue();
      expect(restored.account).assertEqual('alice@example.com');
      expect(restored.titleSource).assertEqual('manual');
    });

    it('bounds persisted intervals and never serializes secret settings', 0, () => {
      const forgedJson = '{"sync_interval_seconds":999,"auto_enter_delay_seconds":0,' +
        '"sync_token":"secret-token","jarvis_model_api_key":"secret-model-key",' +
        '"jarvis_cloud_asr_key":"secret-asr-key"}';
      const restored: AccountSettings = deserializeAccountSettings(forgedJson);
      const serialized = serializeAccountSettings(restored);
      expect(serialized.includes('secret-token')).assertFalse();
      expect(serialized.includes('secret-model-key')).assertFalse();
      expect(serialized.includes('secret-asr-key')).assertFalse();
      expect(restored.syncIntervalSeconds).assertEqual(300);
      expect(restored.autoEnterDelaySeconds).assertEqual(1);
    });
  });
}
