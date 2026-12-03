import { describe, expect, it } from '@ohos/hypium';
import {
  containsTrustedFingerprint,
  hostKeySecretKey,
  mergeTrustedFingerprints
} from '../../../main/ets/ssh/HostKeyStore';

export default function hostKeyStoreTest() {
  describe('SSH host key trust', () => {
    it('trusts only the exact fingerprint for an address and port', 0, async () => {
      const fingerprint = 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      const serialized = mergeTrustedFingerprints(undefined, fingerprint);

      expect(hostKeySecretKey('dev.example.net', 2200) === hostKeySecretKey('dev.example.net', 22)).assertFalse();
      expect(hostKeySecretKey('dev.example.net', 2200) === hostKeySecretKey('other.example.net', 2200)).assertFalse();
      expect(containsTrustedFingerprint(serialized, fingerprint)).assertTrue();
      expect(containsTrustedFingerprint(undefined, fingerprint)).assertFalse();
      expect(containsTrustedFingerprint(serialized, 'SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB')).assertFalse();
    });

    it('keeps multiple approved host keys without allowing empty or malformed approvals', 0, async () => {
      const first = 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      const second = 'SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
      let serialized = mergeTrustedFingerprints(undefined, first);
      serialized = mergeTrustedFingerprints(serialized, second);
      serialized = mergeTrustedFingerprints(serialized, first);

      expect(containsTrustedFingerprint(serialized, first)).assertTrue();
      expect(containsTrustedFingerprint(serialized, second)).assertTrue();
      expect(JSON.parse(serialized).length).assertEqual(2);
      expect(containsTrustedFingerprint(serialized, '')).assertFalse();
      expect(containsTrustedFingerprint(serialized, 'not-sha256')).assertFalse();
      expect(containsTrustedFingerprint('{bad json', first)).assertFalse();
    });
  });
}
