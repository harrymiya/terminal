import { describe, expect, it } from '@ohos/hypium';
import { parseCodexQuota, parseClaudeQuota, parseAntigravityQuota } from '../../../main/ets/settings/QuotaPolicy';

export default function quotaPolicyTest(): void {
  describe('Agent quota parsing', () => {
    it('parses Codex primary and secondary windows and reset timestamps', 0, () => {
      const fixture: string = '{"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1800000000},"secondary":{"usedPercent":80,"windowDurationMins":10080}}}}';
      const parsed = parseCodexQuota(fixture);
      expect(parsed?.length).assertEqual(2);
      expect(parsed?.[0].remainingPercent).assertEqual(75);
      expect(parsed?.[0].resetsAt).assertEqual(1800000000);
      expect(parsed?.[1].minutes).assertEqual(10080);
    });

    it('parses Claude usage output with used and remaining percentages', 0, () => {
      const parsed = parseClaudeQuota('{"result":"Current session\\n75% used\\nWeekly limit\\n40% left"}');
      expect(parsed?.length).assertEqual(2);
      expect(parsed?.[0].minutes).assertEqual(300);
      expect(parsed?.[0].remainingPercent).assertEqual(25);
      expect(parsed?.[1].minutes).assertEqual(10080);
      expect(parsed?.[1].remainingPercent).assertEqual(40);
    });

    it('accepts Antigravity Gemini buckets and ignores unrelated models', 0, () => {
      const fixture: string = '{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","remaining_fraction":0.6,"reset_time":"2026-12-04T00:00:00Z"},{"id":"gemini-weekly","remaining_fraction":0.2,"reset_time":"2026-12-08T00:00:00Z"}]},{"name":"Other Models","buckets":[{"id":"gemini-weekly","remaining_fraction":0.9}]}]}}}';
      const parsed = parseAntigravityQuota(fixture);
      expect(parsed?.length).assertEqual(2);
      expect(parsed?.[0].minutes).assertEqual(300);
      expect(parsed?.[0].remainingPercent).assertEqual(60);
      expect(parsed?.[1].minutes).assertEqual(10080);
    });

    it('returns undefined for malformed or unsupported quota data', 0, () => {
      expect(parseCodexQuota('not json')).assertEqual(undefined);
      expect(parseClaudeQuota('{"is_error":true,"result":""}')).assertEqual(undefined);
      expect(parseAntigravityQuota('{"command":{"data":{"groups":[]}}}')).assertEqual(undefined);
    });
  });
}
