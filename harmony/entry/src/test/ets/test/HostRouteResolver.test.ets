import { describe, expect, it } from '@ohos/hypium';
import { HostProfile, HostRoute } from '../../../main/ets/model/Models';
import { HostRouteResolver } from '../../../main/ets/ssh/HostRouteResolver';

const host: HostProfile = {
  id: 'stable-host-id', name: 'Remote', address: 'legacy.example', port: 22, username: 'dev',
  icon: '⌘', directories: [], syncFingerprint: '', syncId: '',
  lanAddress: '192.168.1.9', externalAddress: 'dev.example.net', legacyAddress: 'legacy.example',
  lanPort: 2222, externalPort: 2200
};

export default function hostRouteResolverTest() {
  describe('Host route resolution', () => {
    it('probes LAN before external and caches the selected route by stable host id', 0, async () => {
      const attempts: string[] = [];
      const resolver = new HostRouteResolver(async (endpoint) => {
        attempts.push(endpoint.address);
        return endpoint.isLan;
      });

      const route = await resolver.resolve(host);
      expect(attempts.length).assertEqual(1);
      expect(attempts[0]).assertEqual('192.168.1.9');
      expect(route.isLan).assertTrue();
      expect(route.reachable).assertTrue();
      await resolver.resolve(host);
      expect(attempts.length).assertEqual(1);
    });

    it('falls back to the external endpoint when LAN is unreachable', 0, async () => {
      const attempts: string[] = [];
      const resolver = new HostRouteResolver(async (endpoint) => {
        attempts.push(endpoint.address);
        return !endpoint.isLan;
      });

      const route = await resolver.resolve(host);
      expect(attempts.length).assertEqual(2);
      expect(attempts[1]).assertEqual('dev.example.net');
      expect(route.address).assertEqual('dev.example.net');
      expect(route.isLan).assertFalse();
      expect(route.reachable).assertTrue();
    });

    it('returns the first candidate as unreachable and force retries cached routes', 0, async () => {
      let reachable = false;
      let probes = 0;
      const resolver = new HostRouteResolver(async () => {
        probes++;
        return reachable;
      });
      const fallback = await resolver.resolve(host);
      expect(fallback.reachable).assertFalse();
      expect(fallback.address).assertEqual('192.168.1.9');
      reachable = true;
      const recovered: HostRoute = await resolver.resolve(host, true);
      expect(recovered.reachable).assertTrue();
      expect(probes).assertEqual(3);
    });
  });
}
