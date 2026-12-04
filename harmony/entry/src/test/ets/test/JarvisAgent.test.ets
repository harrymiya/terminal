import { describe, expect, it } from '@ohos/hypium';
import { parseModelTurn } from '../../../main/ets/jarvis/JarvisAgent';

export default function jarvisAgentTest(): void {
  describe('Jarvis model turn parser', () => {
    it('parses bounded MCP calls even when JSON strings contain braces', 0, () => {
      const turn = parseModelTurn('{"kind":"tool_calls","calls":[{"tool":"web_fetch","arguments":{"url":"https://example.test/{id}","query":"quote } and \\"brace"}}]}');
      expect(turn.kind).assertEqual('tool_calls');
      expect(turn.calls.length).assertEqual(1);
      expect(turn.calls[0].tool).assertEqual('web_fetch');
    });

    it('accepts fenced reply JSON and falls back to ordinary model text', 0, () => {
      const structured = parseModelTurn('```json\n{"kind":"reply","text":"The session is ready."}\n```');
      expect(structured.kind).assertEqual('reply');
      expect(structured.text).assertEqual('The session is ready.');
      expect(parseModelTurn('Plain answer').text).assertEqual('Plain answer');
    });
  });
}
