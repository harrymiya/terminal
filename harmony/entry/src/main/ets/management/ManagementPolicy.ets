import { AgentPreset, HostProfile, ProjectDirectory, hostEndpoints } from '../model/Models';

export function normalizeHostProfile(source: HostProfile): HostProfile {
  const name: string = source.name.trim();
  const username: string = source.username.trim();
  const lanAddress: string = source.lanAddress.trim();
  const externalAddress: string = source.externalAddress.trim();
  if (name.length === 0) throw new Error('主机名称不能为空');
  if (username.length === 0) throw new Error('SSH 用户名不能为空');
  if (lanAddress.length > 0 && !validPort(source.lanPort)) throw new Error('内网 SSH 端口必须在 1 到 65535 之间');
  if (externalAddress.length > 0 && !validPort(source.externalPort)) throw new Error('外网 SSH 端口必须在 1 到 65535 之间');
  const legacyAddress: string = source.address.trim();
  if (lanAddress.length === 0 && externalAddress.length === 0 && legacyAddress.length === 0) {
    throw new Error('请至少填写内网或外网 SSH 地址');
  }
  const normalized: HostProfile = {
    id: source.id.trim(),
    name,
    address: externalAddress.length > 0 ? externalAddress : (lanAddress.length > 0 ? lanAddress : legacyAddress),
    port: externalAddress.length > 0 ? source.externalPort : (lanAddress.length > 0 ? source.lanPort : source.port),
    username,
    password: source.password,
    icon: source.icon.trim().length > 0 ? source.icon.trim() : '⌘',
    directories: source.directories.map((directory: ProjectDirectory): ProjectDirectory => normalizeWorkspace(directory)),
    syncFingerprint: source.syncFingerprint.trim(),
    syncId: source.syncId.trim(),
    lanAddress,
    externalAddress,
    legacyAddress: source.legacyAddress.trim().length > 0 ? source.legacyAddress.trim() : legacyAddress,
    lanPort: lanAddress.length > 0 ? source.lanPort : source.lanPort,
    externalPort: externalAddress.length > 0 ? source.externalPort : source.externalPort,
    agents: source.agents?.map((agent: AgentPreset): AgentPreset => validateAgent(agent)),
    selectedAgent: source.selectedAgent,
    selectedAgentCommand: source.selectedAgentCommand,
    legacyKeys: source.legacyKeys,
    syncDeleted: source.syncDeleted,
    syncCanonicalId: source.syncCanonicalId
  };
  if (hostEndpoints(normalized).length === 0) throw new Error('主机地址或端口无效');
  return normalized;
}

export function normalizeWorkspace(source: ProjectDirectory): ProjectDirectory {
  const id: string = source.id.trim();
  const name: string = source.name.trim();
  const path: string = source.path.trim().replace(/\\/g, '/').replace(/\/{2,}/g, '/');
  if (id.length === 0) throw new Error('工作目录标识不能为空');
  if (name.length === 0) throw new Error('工作目录名称不能为空');
  if (path.length === 0 || (path !== '~' && !path.startsWith('/') && !path.startsWith('~/'))) {
    throw new Error('远端工作目录必须是绝对路径或以 ~/ 开头');
  }
  return { id, name, path, icon: source.icon.trim().length > 0 ? source.icon.trim() : '📁' };
}

export function validateAgent(source: AgentPreset): AgentPreset {
  const id: string = source.id.trim();
  const name: string = source.name.trim();
  const command: string = source.command.trim();
  if (id.length === 0) throw new Error('Agent 标识不能为空');
  if (name.length === 0) throw new Error('Agent 名称不能为空');
  if (command.length === 0) throw new Error('Agent 启动命令不能为空');
  return { id, name, command, icon: source.icon.trim().length > 0 ? source.icon.trim() : '✳' };
}

export function moveItem<T>(items: T[], index: number, direction: number): T[] {
  const result: T[] = items.slice();
  const target: number = index + (direction < 0 ? -1 : 1);
  if (index < 0 || index >= result.length || target < 0 || target >= result.length) return result;
  const selected: T = result[index];
  result[index] = result[target];
  result[target] = selected;
  return result;
}

function validPort(port: number): boolean {
  return Number.isInteger(port) && port >= 1 && port <= 65535;
}
