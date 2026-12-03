export interface ProjectDirectory {
  id: string;
  name: string;
  path: string;
  icon: string;
}

export interface AgentPreset {
  id: string;
  name: string;
  command: string;
  icon: string;
}

export interface HostEndpoint {
  address: string;
  port: number;
  isLan: boolean;
}

export interface HostRoute {
  address: string;
  port: number;
  isLan: boolean;
  reachable: boolean;
}

/** Password and key text are transient fields and are never included in profile JSON. */
export interface HostProfile {
  id: string;
  name: string;
  address: string;
  port: number;
  username: string;
  password?: string;
  icon: string;
  directories: ProjectDirectory[];
  syncFingerprint: string;
  syncId: string;
  lanAddress: string;
  externalAddress: string;
  legacyAddress: string;
  lanPort: number;
  externalPort: number;
  agents?: AgentPreset[];
  selectedAgent?: string;
  selectedAgentCommand?: string;
  /** Present only on profiles returned by sync; never written to local profile JSON. */
  legacyKeys?: string[];
  /** Tombstone metadata is sync-only and never persisted in local profile JSON. */
  syncDeleted?: boolean;
  syncCanonicalId?: string;
}

export interface TerminalTask {
  id: string;
  host: HostProfile;
  directory: ProjectDirectory;
  agent: AgentPreset;
  displayName: string;
  titleSource: string;
}

export interface QuotaWindow {
  minutes: number;
  remainingPercent: number;
  resetsAt?: number;
}

export interface OperationLogEntry {
  id: string;
  createdAt: number;
  updatedAt: number;
  hostId: string;
  hostName: string;
  sshUsername: string;
  directoryId: string;
  directoryName: string;
  directoryPath: string;
  agentId: string;
  agentName: string;
  agentCommand: string;
  sessionId: string;
  sessionName: string;
  client: string;
  action: string;
  account: string;
  agentIcon: string;
  titleSource: string;
}

export interface DownloadedFileRecord {
  id: string;
  hostName: string;
  remotePath: string;
  localPath: string;
  uri: string;
  displayName: string;
  mimeType: string;
  sizeBytes: number;
  downloadedAt: number;
}

export interface WechatFriendOpenIdMapping {
  id: string;
  nickname: string;
  openId: string;
}

/** Non-secret preferences only. Tokens, passwords and API keys belong in SecretVault. */
export interface AccountSettings {
  syncUrl: string;
  autoSyncEnabled: boolean;
  offlineMode: boolean;
  syncIntervalSeconds: number;
  autoEnterEnabled: boolean;
  autoEnterDelaySeconds: number;
  quotaIntervalSeconds: number;
  deviceLayoutMode: string;
  tiledMode: boolean;
  jarvisEnabled: boolean;
  jarvisWakeWord: string;
  jarvisAutoConfirm: boolean;
  jarvisNotifyFinished: boolean;
  jarvisScoEnabled: boolean;
  jarvisAsrMode: string;
  jarvisTargetHostId: string;
  jarvisTargetAgentCommand: string;
  jarvisModel: string;
  jarvisEffort: string;
  jarvisModelApiEnabled: boolean;
  jarvisModelApiUrl: string;
  jarvisModelApiName: string;
  jarvisCloudAsrEnabled: boolean;
  jarvisCloudAsrUrl: string;
  jarvisCloudAsrModel: string;
  jarvisWatchSpeakEnabled: boolean;
  jarvisStallRingtoneUri: string;
  terminalFontSize: number;
  imeEnterSends: boolean;
  monitorAlertsEnabled: boolean;
  meetingContinueInBackground: boolean;
  updateManifestUrl: string;
  appGalleryUrl: string;
}

interface DirectoryWire {
  id?: string;
  name?: string;
  path?: string;
  icon?: string;
}

interface AgentWire {
  id?: string;
  name?: string;
  command?: string;
  icon?: string;
}

interface HostWire {
  id?: string;
  name?: string;
  address?: string;
  port?: number;
  username?: string;
  password?: string;
  icon?: string;
  directories?: DirectoryWire[];
  sync_fingerprint?: string;
  sync_id?: string;
  lan_address?: string;
  external_address?: string;
  legacy_address?: string;
  lan_port?: number;
  external_port?: number;
  agents?: AgentWire[];
  selected_agent?: string;
  selected_agent_id?: string;
  selected_agent_command?: string;
  legacy_keys?: string[];
  deleted?: boolean;
  canonical_id?: string;
}

interface OperationLogWire {
  id?: string;
  created_at?: number;
  updated_at?: number;
  host_id?: string;
  host_name?: string;
  ssh_username?: string;
  directory_id?: string;
  directory_name?: string;
  directory_path?: string;
  agent_id?: string;
  agent_name?: string;
  agent_command?: string;
  session_id?: string;
  session_name?: string;
  client?: string;
  action?: string;
  account?: string;
  agent_icon?: string;
  title_source?: string;
}

interface SettingsWire {
  sync_url?: string;
  auto_sync_enabled?: boolean;
  offline_mode?: boolean;
  sync_interval_seconds?: number;
  auto_enter_enabled?: boolean;
  auto_enter_delay_seconds?: number;
  agent_quota_interval_seconds?: number;
  quota_interval_seconds?: number;
  device_layout_mode?: string;
  tiled_mode?: boolean;
  jarvis_enabled?: boolean;
  jarvis_wake_word?: string;
  jarvis_auto_confirm?: boolean;
  jarvis_notify_finished?: boolean;
  jarvis_sco_enabled?: boolean;
  jarvis_asr_mode?: string;
  jarvis_target_host_id?: string;
  jarvis_target_agent_command?: string;
  jarvis_model?: string;
  jarvis_effort?: string;
  jarvis_model_api_enabled?: boolean;
  jarvis_model_api_url?: string;
  jarvis_model_api_name?: string;
  jarvis_cloud_asr_enabled?: boolean;
  jarvis_cloud_asr_url?: string;
  jarvis_cloud_asr_model?: string;
  jarvis_watch_speak_enabled?: boolean;
  jarvis_stall_ringtone_uri?: string;
  terminal_font_size?: number;
  ime_enter_sends?: boolean;
  monitor_alerts_enabled?: boolean;
  meeting_continue_in_background?: boolean;
  harmony_update_manifest_url?: string;
  app_gallery_url?: string;
}

function safeString(value: string | undefined, fallback: string): string {
  return value === undefined ? fallback : value;
}

function safeNumber(value: number | undefined, fallback: number): number {
  return value === undefined || !Number.isFinite(value) ? fallback : value;
}

function safeBoolean(value: boolean | undefined, fallback: boolean): boolean {
  return value === undefined ? fallback : value;
}

export function normalizeAccountName(account: string): string {
  const normalized = account.trim().toLowerCase();
  return normalized.length === 0 ? 'local' : normalized;
}

export function hostEndpoints(host: HostProfile): HostEndpoint[] {
  const endpoints: HostEndpoint[] = [];
  if (host.lanAddress.trim().length > 0 && host.lanPort >= 1 && host.lanPort <= 65535) {
    endpoints.push({ address: host.lanAddress.trim(), port: host.lanPort, isLan: true });
  }
  if (host.externalAddress.trim().length > 0 && host.externalPort >= 1 && host.externalPort <= 65535) {
    endpoints.push({ address: host.externalAddress.trim(), port: host.externalPort, isLan: false });
  }
  if (endpoints.length === 0 && host.address.trim().length > 0 && host.port >= 1 && host.port <= 65535) {
    endpoints.push({ address: host.address.trim(), port: host.port, isLan: false });
  }
  return endpoints.filter((endpoint, index) => endpoints.findIndex((candidate) =>
    candidate.address === endpoint.address && candidate.port === endpoint.port) === index);
}

export function defaultAgentPresets(): AgentPreset[] {
  return [
    { id: 'codex', name: 'Codex', command: 'codex', icon: '✳' },
    { id: 'opencode', name: 'OpenCode', command: 'opencode', icon: '⌘' },
    { id: 'antigravity', name: 'Antigravity', command: 'agy', icon: '🚀' },
    { id: 'shell', name: 'Shell', command: 'bash -l', icon: 'brand:shell' }
  ];
}

function hostToWire(host: HostProfile): HostWire {
  const wire: HostWire = {
    id: host.id,
    name: host.name,
    address: host.externalAddress.length > 0 ? host.externalAddress : host.lanAddress,
    port: host.port,
    username: host.username,
    icon: host.icon,
    directories: host.directories.map((directory): DirectoryWire => ({
      id: directory.id, name: directory.name, path: directory.path, icon: directory.icon
    })),
    sync_fingerprint: host.syncFingerprint,
    sync_id: host.syncId.trim(),
    lan_address: host.lanAddress,
    external_address: host.externalAddress,
    legacy_address: host.legacyAddress,
    lan_port: host.lanPort,
    external_port: host.externalPort
  };
  if (host.agents !== undefined) {
    wire.agents = host.agents.map((agent): AgentWire => ({
      id: agent.id, name: agent.name, command: agent.command, icon: agent.icon
    }));
  }
  if (host.selectedAgent !== undefined) wire.selected_agent = host.selectedAgent;
  if (host.selectedAgentCommand !== undefined) wire.selected_agent_command = host.selectedAgentCommand;
  return wire;
}

function wireToHost(wire: HostWire, includeLegacyPassword: boolean = false): HostProfile | undefined {
  const id = safeString(wire.id, '').trim();
  const name = safeString(wire.name, '').trim();
  if (id.length === 0 || name.length === 0) return undefined;
  const port = safeNumber(wire.port, 22);
  const address = safeString(wire.address, '');
  const lanAddress = safeString(wire.lan_address, '');
  const externalAddress = safeString(wire.external_address, address);
  const legacyAddress = safeString(wire.legacy_address, address);
  const directories: ProjectDirectory[] = (wire.directories ?? []).map((directory): ProjectDirectory => ({
    id: safeString(directory.id, ''),
    name: safeString(directory.name, ''),
    path: safeString(directory.path, ''),
    icon: safeString(directory.icon, '📁')
  })).filter((directory) => directory.id.length > 0 && directory.name.length > 0 && directory.path.length > 0);
  let agents: AgentPreset[] | undefined = undefined;
  if (wire.agents !== undefined) {
    agents = wire.agents.map((agent): AgentPreset => ({
      id: safeString(agent.id, safeString(agent.name, '')),
      name: safeString(agent.name, ''),
      command: safeString(agent.command, ''),
      icon: safeString(agent.icon, '✳')
    })).filter((agent) => agent.id.length > 0 && agent.name.length > 0 && agent.command.length > 0);
  }
  const selectedAgent = safeString(wire.selected_agent, safeString(wire.selected_agent_id, ''));
  return {
    id,
    name,
    address: externalAddress.length > 0 ? externalAddress : (lanAddress.length > 0 ? lanAddress : address),
    port,
    username: safeString(wire.username, ''),
    password: includeLegacyPassword ? safeString(wire.password, '') : undefined,
    icon: safeString(wire.icon, '⌘'),
    directories,
    syncFingerprint: safeString(wire.sync_fingerprint, ''),
    syncId: safeString(wire.sync_id, ''),
    lanAddress,
    externalAddress,
    legacyAddress,
    lanPort: safeNumber(wire.lan_port, port),
    externalPort: safeNumber(wire.external_port, port),
    agents,
    selectedAgent: selectedAgent.length > 0 ? selectedAgent : undefined,
    selectedAgentCommand: wire.selected_agent_command,
    legacyKeys: wire.legacy_keys,
    syncDeleted: wire.deleted,
    syncCanonicalId: wire.canonical_id
  };
}

export function serializeHostProfiles(hosts: HostProfile[]): string {
  return JSON.stringify(hosts.map((host) => hostToWire(host)));
}

export function deserializeHostProfiles(serialized: string): HostProfile[] {
  try {
    const wires = JSON.parse(serialized) as HostWire[];
    if (!Array.isArray(wires)) return [];
    const hosts: HostProfile[] = [];
    wires.forEach((wire) => {
      const host = wireToHost(wire);
      if (host !== undefined) hosts.push(host);
    });
    return hosts;
  } catch (_) {
    return [];
  }
}

/** Only for one-time migration: callers must move returned passwords into SecretVault immediately. */
export function deserializeHostProfilesForMigration(serialized: string): HostProfile[] {
  try {
    const wires = JSON.parse(serialized) as HostWire[];
    if (!Array.isArray(wires)) return [];
    const hosts: HostProfile[] = [];
    wires.forEach((wire) => {
      const host = wireToHost(wire, true);
      if (host !== undefined) hosts.push(host);
    });
    return hosts;
  } catch (_) {
    return [];
  }
}

export function serializeAgentPresets(agents: AgentPreset[]): string {
  return JSON.stringify(agents.map((agent): AgentWire => ({
    id: agent.id, name: agent.name, command: agent.command, icon: agent.icon
  })));
}

export function deserializeAgentPresets(serialized: string): AgentPreset[] {
  try {
    const wires = JSON.parse(serialized) as AgentWire[];
    if (!Array.isArray(wires)) return [];
    return wires.map((wire): AgentPreset => ({
      id: safeString(wire.id, safeString(wire.name, '')),
      name: safeString(wire.name, ''),
      command: safeString(wire.command, ''),
      icon: safeString(wire.icon, '✳')
    })).filter((agent) => agent.id.length > 0 && agent.name.length > 0 && agent.command.length > 0);
  } catch (_) {
    return [];
  }
}

export function defaultAccountSettings(): AccountSettings {
  return {
    syncUrl: 'http://114.55.232.229:8080',
    autoSyncEnabled: true,
    offlineMode: false,
    syncIntervalSeconds: 5,
    autoEnterEnabled: false,
    autoEnterDelaySeconds: 3,
    quotaIntervalSeconds: 60,
    deviceLayoutMode: 'auto',
    tiledMode: true,
    jarvisEnabled: true,
    jarvisWakeWord: '贾维斯',
    jarvisAutoConfirm: true,
    jarvisNotifyFinished: true,
    jarvisScoEnabled: true,
    jarvisAsrMode: 'offline',
    jarvisTargetHostId: '',
    jarvisTargetAgentCommand: '',
    jarvisModel: 'Gemini 3.8 Flash',
    jarvisEffort: 'low',
    jarvisModelApiEnabled: false,
    jarvisModelApiUrl: 'https://api.deepseek.com',
    jarvisModelApiName: 'deepseek-flash',
    jarvisCloudAsrEnabled: false,
    jarvisCloudAsrUrl: 'https://api.siliconflow.cn',
    jarvisCloudAsrModel: 'FunAudioLLM/SenseVoiceSmall',
    jarvisWatchSpeakEnabled: true,
    jarvisStallRingtoneUri: '',
    terminalFontSize: 13,
    imeEnterSends: true,
    monitorAlertsEnabled: true,
    meetingContinueInBackground: true,
    updateManifestUrl: 'https://rxtest.shdmu-ch.com:18801/api/app/wish/remote-dev-terminal/version/latest',
    appGalleryUrl: ''
  };
}

function settingsToWire(settings: AccountSettings): SettingsWire {
  return {
    sync_url: settings.syncUrl.trim(),
    auto_sync_enabled: settings.autoSyncEnabled,
    offline_mode: settings.offlineMode,
    sync_interval_seconds: Math.min(300, Math.max(5, Math.round(settings.syncIntervalSeconds))),
    auto_enter_enabled: settings.autoEnterEnabled,
    auto_enter_delay_seconds: Math.min(30, Math.max(1, Math.round(settings.autoEnterDelaySeconds))),
    agent_quota_interval_seconds: Math.min(300, Math.max(15, Math.round(settings.quotaIntervalSeconds))),
    device_layout_mode: ['auto', 'pad', 'phone'].includes(settings.deviceLayoutMode) ? settings.deviceLayoutMode : 'auto',
    tiled_mode: settings.tiledMode,
    jarvis_enabled: settings.jarvisEnabled,
    jarvis_wake_word: settings.jarvisWakeWord,
    jarvis_auto_confirm: settings.jarvisAutoConfirm,
    jarvis_notify_finished: settings.jarvisNotifyFinished,
    jarvis_sco_enabled: settings.jarvisScoEnabled,
    jarvis_asr_mode: settings.jarvisAsrMode,
    jarvis_target_host_id: settings.jarvisTargetHostId,
    jarvis_target_agent_command: settings.jarvisTargetAgentCommand,
    jarvis_model: settings.jarvisModel,
    jarvis_effort: settings.jarvisEffort,
    jarvis_model_api_enabled: settings.jarvisModelApiEnabled,
    jarvis_model_api_url: settings.jarvisModelApiUrl,
    jarvis_model_api_name: settings.jarvisModelApiName,
    jarvis_cloud_asr_enabled: settings.jarvisCloudAsrEnabled,
    jarvis_cloud_asr_url: settings.jarvisCloudAsrUrl,
    jarvis_cloud_asr_model: settings.jarvisCloudAsrModel,
    jarvis_watch_speak_enabled: settings.jarvisWatchSpeakEnabled,
    jarvis_stall_ringtone_uri: settings.jarvisStallRingtoneUri,
    terminal_font_size: Math.min(28, Math.max(9, Math.round(settings.terminalFontSize))),
    ime_enter_sends: settings.imeEnterSends,
    monitor_alerts_enabled: settings.monitorAlertsEnabled,
    meeting_continue_in_background: settings.meetingContinueInBackground,
    harmony_update_manifest_url: settings.updateManifestUrl.trim(),
    app_gallery_url: settings.appGalleryUrl.trim()
  };
}

export function serializeAccountSettings(settings: AccountSettings): string {
  return JSON.stringify(settingsToWire(settings));
}

export function deserializeAccountSettings(serialized: string): AccountSettings {
  const settings = defaultAccountSettings();
  try {
    const wire = JSON.parse(serialized) as SettingsWire;
    settings.syncUrl = safeString(wire.sync_url, settings.syncUrl);
    settings.autoSyncEnabled = safeBoolean(wire.auto_sync_enabled, settings.autoSyncEnabled);
    settings.offlineMode = safeBoolean(wire.offline_mode, settings.offlineMode);
    settings.syncIntervalSeconds = Math.min(300, Math.max(5, safeNumber(wire.sync_interval_seconds, settings.syncIntervalSeconds)));
    settings.autoEnterEnabled = safeBoolean(wire.auto_enter_enabled, settings.autoEnterEnabled);
    settings.autoEnterDelaySeconds = Math.min(30, Math.max(1, safeNumber(wire.auto_enter_delay_seconds, settings.autoEnterDelaySeconds)));
    settings.quotaIntervalSeconds = Math.min(300, Math.max(15, safeNumber(wire.agent_quota_interval_seconds,
      safeNumber(wire.quota_interval_seconds, settings.quotaIntervalSeconds))));
    const layout = safeString(wire.device_layout_mode, settings.deviceLayoutMode);
    settings.deviceLayoutMode = ['auto', 'pad', 'phone'].includes(layout) ? layout : 'auto';
    settings.tiledMode = safeBoolean(wire.tiled_mode, settings.tiledMode);
    settings.jarvisEnabled = safeBoolean(wire.jarvis_enabled, settings.jarvisEnabled);
    settings.jarvisWakeWord = safeString(wire.jarvis_wake_word, settings.jarvisWakeWord);
    settings.jarvisAutoConfirm = safeBoolean(wire.jarvis_auto_confirm, settings.jarvisAutoConfirm);
    settings.jarvisNotifyFinished = safeBoolean(wire.jarvis_notify_finished, settings.jarvisNotifyFinished);
    settings.jarvisScoEnabled = safeBoolean(wire.jarvis_sco_enabled, settings.jarvisScoEnabled);
    settings.jarvisAsrMode = safeString(wire.jarvis_asr_mode, settings.jarvisAsrMode);
    settings.jarvisTargetHostId = safeString(wire.jarvis_target_host_id, settings.jarvisTargetHostId);
    settings.jarvisTargetAgentCommand = safeString(wire.jarvis_target_agent_command, settings.jarvisTargetAgentCommand);
    settings.jarvisModel = safeString(wire.jarvis_model, settings.jarvisModel);
    settings.jarvisEffort = safeString(wire.jarvis_effort, settings.jarvisEffort);
    settings.jarvisModelApiEnabled = safeBoolean(wire.jarvis_model_api_enabled, settings.jarvisModelApiEnabled);
    settings.jarvisModelApiUrl = safeString(wire.jarvis_model_api_url, settings.jarvisModelApiUrl);
    settings.jarvisModelApiName = safeString(wire.jarvis_model_api_name, settings.jarvisModelApiName);
    settings.jarvisCloudAsrEnabled = safeBoolean(wire.jarvis_cloud_asr_enabled, settings.jarvisCloudAsrEnabled);
    settings.jarvisCloudAsrUrl = safeString(wire.jarvis_cloud_asr_url, settings.jarvisCloudAsrUrl);
    settings.jarvisCloudAsrModel = safeString(wire.jarvis_cloud_asr_model, settings.jarvisCloudAsrModel);
    settings.jarvisWatchSpeakEnabled = safeBoolean(wire.jarvis_watch_speak_enabled, settings.jarvisWatchSpeakEnabled);
    settings.jarvisStallRingtoneUri = safeString(wire.jarvis_stall_ringtone_uri, settings.jarvisStallRingtoneUri);
    settings.terminalFontSize = Math.min(28, Math.max(9, safeNumber(wire.terminal_font_size, settings.terminalFontSize)));
    settings.imeEnterSends = safeBoolean(wire.ime_enter_sends, settings.imeEnterSends);
    settings.monitorAlertsEnabled = safeBoolean(wire.monitor_alerts_enabled, settings.monitorAlertsEnabled);
    settings.meetingContinueInBackground = safeBoolean(wire.meeting_continue_in_background, settings.meetingContinueInBackground);
    settings.updateManifestUrl = safeString(wire.harmony_update_manifest_url, settings.updateManifestUrl);
    settings.appGalleryUrl = safeString(wire.app_gallery_url, settings.appGalleryUrl);
    return settings;
  } catch (_) {
    return settings;
  }
}

export function serializeOperationLogEntry(entry: OperationLogEntry): string {
  const wire: OperationLogWire = {
    id: entry.id,
    created_at: entry.createdAt,
    updated_at: entry.updatedAt,
    account: normalizeAccountName(entry.account),
    host_id: entry.hostId,
    host_name: entry.hostName,
    ssh_username: entry.sshUsername,
    directory_id: entry.directoryId,
    directory_name: entry.directoryName,
    directory_path: entry.directoryPath,
    agent_id: entry.agentId,
    agent_name: entry.agentName,
    agent_command: entry.agentCommand,
    session_id: entry.sessionId,
    session_name: entry.sessionName,
    client: entry.client,
    action: entry.action,
    agent_icon: entry.agentIcon,
    title_source: entry.titleSource
  };
  return JSON.stringify(wire);
}

export function deserializeOperationLogEntry(serialized: string): OperationLogEntry {
  const wire = JSON.parse(serialized) as OperationLogWire;
  const createdAt = safeNumber(wire.created_at, 0);
  return {
    id: safeString(wire.id, ''),
    createdAt,
    updatedAt: safeNumber(wire.updated_at, createdAt),
    hostId: safeString(wire.host_id, ''),
    hostName: safeString(wire.host_name, ''),
    sshUsername: safeString(wire.ssh_username, ''),
    directoryId: safeString(wire.directory_id, ''),
    directoryName: safeString(wire.directory_name, ''),
    directoryPath: safeString(wire.directory_path, ''),
    agentId: safeString(wire.agent_id, ''),
    agentName: safeString(wire.agent_name, ''),
    agentCommand: safeString(wire.agent_command, ''),
    sessionId: safeString(wire.session_id, ''),
    sessionName: safeString(wire.session_name, ''),
    client: safeString(wire.client, 'android'),
    action: safeString(wire.action, 'open'),
    account: normalizeAccountName(safeString(wire.account, '')),
    agentIcon: safeString(wire.agent_icon, ''),
    titleSource: safeString(wire.title_source, 'default')
  };
}
