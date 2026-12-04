import { describe, expect, it } from '@ohos/hypium';
import { AgentPreset, HostProfile, ProjectDirectory, TerminalTask } from '../../../main/ets/model/Models';
import { ToolArguments } from '../../../main/ets/jarvis/mcp/McpTool';
import { normalizeModelEndpoint, resolveJarvisTarget, requiresJarvisConfirmation } from '../../../main/ets/jarvis/JarvisPolicy';

function host(id: string, name: string): HostProfile {
  return {
    id, name, address: `${id}.example`, port: 22, username: 'dev', icon: 'H', directories: [],
    syncFingerprint: '', syncId: '', lanAddress: '', externalAddress: '', legacyAddress: '', lanPort: 0, externalPort: 0
  };
}

function task(id: string, hostId: string, hostName: string, path: string, agentCommand: string = 'codex'): TerminalTask {
  const directory: ProjectDirectory = { id: path, name: path.split('/').pop() ?? path, path, icon: 'W' };
  const agent: AgentPreset = { id: agentCommand, name: 'Codex', command: agentCommand, icon: 'C' };
  return {
    id, host: host(hostId, hostName), directory, agent, displayName: `${directory.name} · Codex`, titleSource: 'default'
  };
}

export default function jarvisPolicyTest(): void {
  describe('Jarvis model and target policy', () => {
    it('normalizes an HTTPS OpenAI-compatible endpoint without weakening URL checks', 0, () => {
      expect(normalizeModelEndpoint(' https://api.example/v1/ ')).assertEqual('https://api.example/v1/chat/completions');
      expect(normalizeModelEndpoint('https://api.example/v1/chat/completions')).assertEqual('https://api.example/v1/chat/completions');
      expect(normalizeModelEndpoint('http://api.example/v1')).assertEqual(undefined);
      expect(normalizeModelEndpoint('https://user:secret@api.example/v1')).assertEqual(undefined);
      expect(normalizeModelEndpoint('https://api.example/v1?token=x')).assertEqual(undefined);
    });

    it('selects an explicit host and agent, and disambiguates same-name workspaces by path', 0, () => {
      const tasks: TerminalTask[] = [
        task('a', 'host-a', 'Production', '/srv/one'),
        task('b', 'host-b', 'Production', '/srv/one'),
        task('c', 'host-a', 'Production', '/srv/two')
      ];
      expect(resolveJarvisTarget(tasks, 'host-b', 'codex', '/srv/one', '')?.id).assertEqual('b');
      expect(resolveJarvisTarget(tasks, 'host-a', 'codex', '/srv/two', '')?.id).assertEqual('c');
      expect(resolveJarvisTarget(tasks, 'host-a', 'codex', '', '')).assertEqual(undefined);
      expect(resolveJarvisTarget(tasks, 'missing-host', 'codex', '', 'a')).assertEqual(undefined);
    });

    it('requires user confirmation for impactful tool calls', 0, () => {
      expect(requiresJarvisConfirmation('run_terminal_command')).assertTrue();
      expect(requiresJarvisConfirmation('close_terminal')).assertTrue();
      expect(requiresJarvisConfirmation('manage_host')).assertTrue();
      expect(requiresJarvisConfirmation('get_app_state')).assertFalse();
      expect(requiresJarvisConfirmation('read_terminal_screen')).assertFalse();
      const listHostArgs: ToolArguments = JSON.parse('{"action":"list"}') as ToolArguments;
      const deleteHostArgs: ToolArguments = JSON.parse('{"action":"delete"}') as ToolArguments;
      expect(requiresJarvisConfirmation('manage_host', listHostArgs)).assertFalse();
      expect(requiresJarvisConfirmation('manage_host', deleteHostArgs)).assertTrue();
    });
  });
}
