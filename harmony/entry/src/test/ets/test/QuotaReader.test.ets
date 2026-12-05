import { describe, expect, it } from '@ohos/hypium';
import { QuotaWindow } from '../../../main/ets/model/Models';
import { buildCodexQuotaScript, parseCodexQuotaStream } from '../../../main/ets/settings/QuotaReader';

export default function quotaReaderTest(): void {
  describe('Codex quota reader', (): void => {
    it('waits for initialize response before requesting rate limits', 0, (): void => {
      const script: string = buildCodexQuotaScript('codex');
      const responseRead: number = script.indexOf('read -r -t');
      const quotaRequest: number = script.indexOf('account/rateLimits/read');

      expect(script.includes('coproc QUOTA_CODEX')).assertEqual(true);
      expect(responseRead >= 0 && responseRead < quotaRequest).assertEqual(true);
      expect(script.includes('sleep 1')).assertEqual(false);
    });

    it('extracts the Android-compatible JSON-RPC rate limits response', 0, (): void => {
      const output: string = '{"id":1,"result":{"userAgent":"codex"}}\n' +
        '{"method":"account/rateLimits/updated","params":{}}\n' +
        '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":20,"windowDurationMins":300},' +
        '"secondary":{"usedPercent":65,"windowDurationMins":10080}}}}';
      const windows: QuotaWindow[] | undefined = parseCodexQuotaStream(output);

      expect(windows?.length).assertEqual(2);
      expect(windows?.[0].remainingPercent).assertEqual(80);
      expect(windows?.[1].remainingPercent).assertEqual(35);
    });
  });
}
