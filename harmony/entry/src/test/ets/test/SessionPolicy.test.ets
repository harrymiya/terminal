import { describe, expect, it } from '@ohos/hypium';
import { AgentPreset, HostProfile, ProjectDirectory, TerminalTask } from '../../../main/ets/model/Models';
import {
  buildRemoteTerminationCommand,
  buildSessionAttachCommand,
  resolveWorkspaceLayout,
  shouldMarkSessionUnread,
  tmuxSessionName
} from '../../../main/ets/session/SessionPolicy';

const host: HostProfile = {
  id: 'host', name: 'Host', address: 'example.test', port: 22, username: 'dev', password: 'secret', icon: 'H',
  directories: [], syncFingerprint: '', syncId: '', lanAddress: '', externalAddress: '', legacyAddress: '',
  lanPort: 0, externalPort: 0
};
const directory: ProjectDirectory = { id: 'dir', name: 'Work', path: "/srv/dev's project", icon: 'W' };
const agent: AgentPreset = { id: 'codex', name: 'Codex', command: 'codex --full-auto', icon: 'C' };
const task: TerminalTask = { id: "af4-12'../../!", host, directory, agent, displayName: 'Work · Codex', titleSource: 'default' };

export default function sessionPolicyTest(): void {
  describe('Session and adaptive workspace policy', () => {
    it('uses Android-compatible auto layout thresholds and honors explicit overrides', 0, () => {
      expect(resolveWorkspaceLayout('auto', 430, 599)).assertEqual('phone');
      expect(resolveWorkspaceLayout('auto', 700, 600)).assertEqual('pad');
      expect(resolveWorkspaceLayout('auto', 840, 430)).assertEqual('pad');
      expect(resolveWorkspaceLayout('phone', 1024, 800)).assertEqual('phone');
      expect(resolveWorkspaceLayout('pad', 390, 390)).assertEqual('pad');
    });

    it('normalizes task identifiers into stable shell-safe tmux names', 0, () => {
      expect(tmuxSessionName(task.id)).assertEqual('rdt_af412');
      expect(tmuxSessionName('')).assertEqual('rdt_unknown');
    });

    it('attaches a new task to exactly one detached tmux session with shell-quoted inputs', 0, () => {
      const command = buildSessionAttachCommand(task, false);
      expect(command.indexOf('tmux has-session') >= 0).assertTrue();
      expect(command.indexOf('tmux new-session -d') >= 0).assertTrue();
      expect(command.indexOf('tmux attach-session') >= 0).assertTrue();
      expect(command.indexOf('window-size largest') >= 0).assertTrue();
      expect(command.indexOf("'/srv/dev'\\''s project'") >= 0).assertTrue();
      expect(command.indexOf("';../../!'") < 0).assertTrue();
      expect(/[\r\n]$/.test(command)).assertFalse();
    });

    it('restores by attaching only and does not create a replacement remote task', 0, () => {
      const command = buildSessionAttachCommand(task, true);
      expect(command.indexOf('tmux has-session') >= 0).assertTrue();
      expect(command.indexOf('tmux attach-session') >= 0).assertTrue();
      expect(command.indexOf('window-size largest') >= 0).assertTrue();
      expect(command.indexOf('tmux new-session') < 0).assertTrue();
      expect(command.indexOf('agent') < 0).assertTrue();
      expect(/[\r\n]$/.test(command)).assertFalse();
    });

    it('separates closing a local view from explicitly terminating the remote session', 0, () => {
      const command = buildRemoteTerminationCommand(task.id);
      expect(command.indexOf('tmux kill-session') >= 0).assertTrue();
      expect(command.indexOf('rdt_af412') >= 0).assertTrue();
    });

    it('marks output unread only when the task is not the active terminal route', 0, () => {
      expect(shouldMarkSessionUnread('terminal', 'task-a', 'task-a')).assertFalse();
      expect(shouldMarkSessionUnread('terminal', 'task-a', 'task-b')).assertTrue();
      expect(shouldMarkSessionUnread('home', 'task-a', 'task-a')).assertTrue();
    });
  });
}
