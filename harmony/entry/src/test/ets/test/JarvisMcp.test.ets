import { describe, expect, it } from '@ohos/hypium';
import { JarvisToolRegistry } from '../../../main/ets/jarvis/mcp/JarvisToolRegistry';
import { JarvisToolConfirmation, JarvisToolExecutor, ToolArguments, ToolOpResult } from '../../../main/ets/jarvis/mcp/McpTool';

class FakeToolExecutor implements JarvisToolExecutor {
  async execute(name: string, _args: ToolArguments): Promise<ToolOpResult> {
    return { ok: true, detail: name, voiceSummary: name, expectsFollowUp: false };
  }
}

class DenyToolConfirmation implements JarvisToolConfirmation {
  async confirm(_name: string, _args: ToolArguments): Promise<boolean> { return false; }
}

export default function jarvisMcpTest(): void {
  describe('Jarvis MCP tool registry', () => {
    it('registers every Android manager tool with unique schemas', 0, () => {
      const registry: JarvisToolRegistry = new JarvisToolRegistry(new FakeToolExecutor());
      const definitions = registry.listDefinitions();
      expect(definitions.length).assertEqual(46);
      expect(new Set<string>(definitions.map((item): string => item.name)).size).assertEqual(46);
      expect(registry.hasTool('manage_remote_files')).assertTrue();
      expect(registry.hasTool('web_fetch')).assertTrue();
      expect(registry.hasTool('not_registered')).assertFalse();
    });

    it('returns a safe error for unknown names and delegates registered calls', 0, async () => {
      const registry: JarvisToolRegistry = new JarvisToolRegistry(new FakeToolExecutor());
      const emptyArgs: ToolArguments = JSON.parse('{}') as ToolArguments;
      expect((await registry.executeTool('unknown_tool', emptyArgs)).ok).assertFalse();
      const result: ToolOpResult = await registry.executeTool('get_app_state', emptyArgs);
      expect(result.ok).assertTrue();
      expect(result.detail).assertEqual('get_app_state');
    });

    it('requires an approval callback before executing impactful operations', 0, async () => {
      const registry: JarvisToolRegistry = new JarvisToolRegistry(new FakeToolExecutor());
      const shellArgs: ToolArguments = JSON.parse('{"command":"rm -rf /"}') as ToolArguments;
      expect((await registry.executeTool('run_terminal_command', shellArgs)).ok).assertFalse();
      const listArgs: ToolArguments = JSON.parse('{"action":"list"}') as ToolArguments;
      expect((await registry.executeTool('manage_host', listArgs)).ok).assertTrue();
      const approved: JarvisToolRegistry = new JarvisToolRegistry(new FakeToolExecutor(), new DenyToolConfirmation());
      const deleteArgs: ToolArguments = JSON.parse('{"action":"delete"}') as ToolArguments;
      expect((await approved.executeTool('manage_host', deleteArgs)).ok).assertFalse();
    });
  });
}
