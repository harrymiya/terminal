import { describe, expect, it } from '@ohos/hypium';
import { isHapDownloadUrl, isLatestHarmonyManifest, parseHarmonyUpdateManifest } from '../../../main/ets/update/UpdatePolicy';
function manifest(artifact: string, type: string = 'hap'): string {
  return `{"data":{"action":"update","packageName":"dev.remote.terminal.harmony","versionCode":2,"versionName":"1.0.1","artifactType":"${type}","downloadUrl":"https://updates.example/${artifact}","sha256":"${'a'.repeat(64)}","size":1024,"updateLog":"Fixes"}}`;
}

export default function updatePolicyTest(): void {
  describe('Harmony updater manifest policy', () => {
    it('accepts only a newer matching HAP from the configured HTTPS host', 0, () => {
      const result = parseHarmonyUpdateManifest(manifest('entry.hap'), 1, 'dev.remote.terminal.harmony', 'updates.example');
      expect(result?.versionName).assertEqual('1.0.1');
      expect(result?.artifactType).assertEqual('hap');
    });

    it('accepts query-signed HAP URLs and recognizes wrapped latest responses', 0, () => {
      expect(isHapDownloadUrl('https://updates.example/entry.hap?token=opaque')).assertTrue();
      expect(isHapDownloadUrl('https://updates.example/entry.apk?token=opaque')).assertFalse();
      expect(isLatestHarmonyManifest('{"code":0,"data":{"action":"latest"}}')).assertTrue();
      expect(isLatestHarmonyManifest('{"data":{"action":"update"}}')).assertFalse();
    });

    it('rejects APK artifacts, package mismatch, insecure URL and checksum errors', 0, () => {
      expect(parseHarmonyUpdateManifest(manifest('latest.apk', 'apk'), 1, 'dev.remote.terminal.harmony', 'updates.example')).assertEqual(undefined);
      expect(parseHarmonyUpdateManifest(manifest('entry.hap'), 1, 'other.bundle', 'updates.example')).assertEqual(undefined);
      expect(parseHarmonyUpdateManifest(manifest('entry.hap').replace('https://', 'http://'), 1, 'dev.remote.terminal.harmony', 'updates.example')).assertEqual(undefined);
      expect(parseHarmonyUpdateManifest(manifest('entry.hap').replace('a'.repeat(64), 'bad'), 1, 'dev.remote.terminal.harmony', 'updates.example')).assertEqual(undefined);
    });
  });
}
