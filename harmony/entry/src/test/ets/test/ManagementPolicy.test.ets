import { describe, expect, it } from '@ohos/hypium';
import { AgentPreset, HostProfile, ProjectDirectory } from '../../../main/ets/model/Models';
import { moveItem, normalizeHostProfile, normalizeWorkspace, validateAgent } from '../../../main/ets/management/ManagementPolicy';

const host: HostProfile = {
  id: 'host-1', name: '  Dev host  ', address: '', port: 22, username: ' dev ', icon: 'H', directories: [],
  syncFingerprint: 'fingerprint', syncId: 'sync', lanAddress: ' 192.168.1.7 ', externalAddress: 'dev.example',
  legacyAddress: '', lanPort: 2222, externalPort: 22
};

export default function managementPolicyTest(): void {
  describe('Host and workspace management policy', () => {
    it('normalizes host identity and keeps configured LAN/external endpoints', 0, () => {
      const normalized = normalizeHostProfile(host);
      expect(normalized.name).assertEqual('Dev host');
      expect(normalized.username).assertEqual('dev');
      expect(normalized.address).assertEqual('dev.example');
      expect(normalized.port).assertEqual(22);
      expect(normalized.lanAddress).assertEqual('192.168.1.7');
      expect(normalized.lanPort).assertEqual(2222);
      expect(normalized.syncId).assertEqual('sync');
    });

    it('rejects a host with no endpoint or an invalid configured endpoint port', 0, () => {
      let noEndpoint = false;
      try {
        normalizeHostProfile({
          id: host.id, name: host.name, address: '', port: 22, username: host.username, icon: host.icon,
          directories: [], syncFingerprint: host.syncFingerprint, syncId: host.syncId, lanAddress: '',
          externalAddress: '', legacyAddress: '', lanPort: 0, externalPort: 0
        });
      } catch (_) { noEndpoint = true; }
      let badPort = false;
      try {
        normalizeHostProfile({
          id: host.id, name: host.name, address: host.address, port: 22, username: host.username, icon: host.icon,
          directories: [], syncFingerprint: host.syncFingerprint, syncId: host.syncId, lanAddress: host.lanAddress,
          externalAddress: host.externalAddress, legacyAddress: '', lanPort: host.lanPort, externalPort: 70000
        });
      } catch (_) { badPort = true; }
      expect(noEndpoint).assertTrue();
      expect(badPort).assertTrue();
    });

    it('validates and trims a workspace while preserving its stable identifier', 0, () => {
      const directory: ProjectDirectory = { id: 'dir-1', name: '  Source  ', path: ' ~/src/project ', icon: '📁' };
      const normalized = normalizeWorkspace(directory);
      expect(normalized.id).assertEqual('dir-1');
      expect(normalized.name).assertEqual('Source');
      expect(normalized.path).assertEqual('~/src/project');
    });

    it('rejects empty workspace paths and blank agent commands', 0, () => {
      let badWorkspace = false;
      try { normalizeWorkspace({ id: 'd', name: 'Source', path: ' ', icon: '📁' }); } catch (_) { badWorkspace = true; }
      let badAgent = false;
      try { validateAgent({ id: 'a', name: 'Codex', command: '  ', icon: 'C' }); } catch (_) { badAgent = true; }
      expect(badWorkspace).assertTrue();
      expect(badAgent).assertTrue();
    });

    it('moves items in both directions without mutating the original list', 0, () => {
      const source: AgentPreset[] = [
        { id: 'a', name: 'A', command: 'a', icon: 'A' },
        { id: 'b', name: 'B', command: 'b', icon: 'B' },
        { id: 'c', name: 'C', command: 'c', icon: 'C' }
      ];
      const moved = moveItem(source, 1, 1);
      expect(moved[0].id).assertEqual('a');
      expect(moved[1].id).assertEqual('c');
      expect(moved[2].id).assertEqual('b');
      expect(source[1].id).assertEqual('b');
      expect(moveItem(source, 0, -1)[0].id).assertEqual('a');
    });
  });
}
