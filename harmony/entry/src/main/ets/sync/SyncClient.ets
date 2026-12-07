import http from '@ohos.net.http';
import {
  AgentPreset,
  HostProfile,
  OperationLogEntry,
  ProjectDirectory,
  TerminalTask,
  deserializeHostProfiles,
  normalizeAccountName
} from '../model/Models';
import {
  PendingSessionMutation,
  SyncConflictError,
  SyncHttpError,
  SyncSessionItem,
  syncErrorForResponse
} from './SyncConflict';
import { decodeUtf8, encodeUtf8, sha256Hex } from '../util/Utf8';

export interface SyncAuthResult {
  username: string;
  accessToken: string;
  responseBody: string;
}

export interface RevisionResult {
  revision: number;
  responseBody: string;
}

export interface Revisioned<T> {
  items: T[];
  revision: number;
  configured: boolean;
  responseBody: string;
}

export interface HostState {
  revision: number;
  state: Record<string, Object>;
  responseBody: string;
}

export interface SessionSyncBatch {
  remoteItems: SyncSessionItem[];
  completedMutationIds: string[];
  failedMutations: number;
}

export interface HostSyncPayload {
  id: string;
  name: string;
  lan_address: string;
  external_address: string;
  lan_port: number;
  external_port: number;
  port: number;
  username: string;
  icon: string;
  selected_agent_command: string;
  legacy_keys: string[];
}

export interface OperationLogSyncPayload {
  id: string;
  created_at: number;
  updated_at: number;
  host_id: string;
  host_name: string;
  ssh_username: string;
  directory_id: string;
  directory_name: string;
  directory_path: string;
  agent_id: string;
  agent_name: string;
  agent_command: string;
  session_id: string;
  session_name: string;
  title_source: string;
  client: string;
  action: string;
  agent_icon: string;
}

interface AuthResponse {
  username?: string;
  access_token?: string;
  error?: string;
}

interface HostListResponse {
  hosts?: Object[];
}

interface WorkspacesResponse {
  workspaces?: WorkspaceWire[];
  revision?: number;
  configured?: boolean;
}

interface WorkspaceWire {
  id?: string;
  name?: string;
  path?: string;
  icon?: string;
}

interface AgentsResponse {
  agents?: AgentWire[];
  revision?: number;
  configured?: boolean;
}

interface AgentWire {
  id?: string;
  name?: string;
  command?: string;
  icon?: string;
}

interface HostStateResponse {
  state?: Record<string, Object>;
  revision?: number;
}

interface SessionListResponse {
  sessions?: SyncSessionItem[];
}

interface OperationLogsResponse {
  logs?: OperationLogSyncPayload[];
}

interface ApiSuccessResponse {
  revision?: number;
}

interface AuthRequestPayload {
  username: string;
  password: string;
}

interface HostStateUpdatePayload {
  state: Record<string, Object>;
  base_revision: number;
}

interface WorkspaceWirePayload {
  id: string;
  name: string;
  path: string;
  icon: string;
}

interface WorkspacesUpdatePayload {
  workspaces: WorkspaceWirePayload[];
  base_revision: number;
  order_changed: boolean;
}

interface AgentWirePayload {
  id: string;
  name: string;
  command: string;
  icon: string;
}

interface AgentsUpdatePayload {
  agents: AgentWirePayload[];
  base_revision: number;
}

interface OperationLogsPayload {
  logs: OperationLogSyncPayload[];
}

interface SyncHttpHeaders {
  Accept: string;
  'Content-Type': string;
  Authorization?: string;
}

function workspacePayload(item: ProjectDirectory): WorkspaceWirePayload {
  return { id: item.id, name: item.name, path: item.path, icon: item.icon };
}

function agentPayload(item: AgentPreset): AgentWirePayload {
  return { id: item.id, name: item.name, command: item.command, icon: item.icon };
}

function normalizeSessionId(id: string): string {
  return id.replace(/-/g, '').toLowerCase();
}

function safeRevision(value: number | undefined): number {
  return value !== undefined && Number.isFinite(value) ? value : 0;
}

function safeText(value: string | undefined, fallback: string): string {
  return value === undefined ? fallback : value;
}

function parseJson<T>(body: string, operation: string): T {
  try {
    return JSON.parse(body) as T;
  } catch (_) {
    throw new Error(`${operation} returned an empty or invalid JSON response`);
  }
}

function responseToText(result: string | Object | ArrayBuffer): string {
  if (typeof result === 'string') return result;
  if (result instanceof ArrayBuffer) return decodeUtf8(new Uint8Array(result));
  return JSON.stringify(result);
}

function workspaceFromWire(wire: WorkspaceWire): ProjectDirectory {
  return {
    id: safeText(wire.id, ''),
    name: safeText(wire.name, ''),
    path: safeText(wire.path, ''),
    icon: safeText(wire.icon, '📁')
  };
}

function agentFromWire(wire: AgentWire): AgentPreset {
  return {
    id: safeText(wire.id, safeText(wire.name, '')),
    name: safeText(wire.name, ''),
    command: safeText(wire.command, ''),
    icon: safeText(wire.icon, '✳')
  };
}

function operationLogFromWire(wire: OperationLogSyncPayload, account: string): OperationLogEntry {
  return {
    id: wire.id,
    createdAt: wire.created_at,
    updatedAt: wire.updated_at,
    hostId: wire.host_id,
    hostName: wire.host_name,
    sshUsername: wire.ssh_username,
    directoryId: wire.directory_id,
    directoryName: wire.directory_name,
    directoryPath: wire.directory_path,
    agentId: wire.agent_id,
    agentName: wire.agent_name,
    agentCommand: wire.agent_command,
    sessionId: wire.session_id,
    sessionName: wire.session_name,
    titleSource: wire.title_source,
    client: wire.client,
    action: wire.action,
    account: normalizeAccountName(account),
    agentIcon: wire.agent_icon
  };
}

/** Android-compatible /v1 HTTP client. Credentials are only held in memory while configured. */
export class SyncClient {
  private baseUrl: string = '';
  private token: string = '';
  private account: string = 'local';

  configure(url: string, token: string, account: string = 'local'): void {
    this.baseUrl = url.trim().replace(/\/+$/g, '');
    this.token = token;
    this.account = normalizeAccountName(account);
    this.endpoint('/v1');
  }

  clearCredentials(): void {
    this.token = '';
    this.baseUrl = '';
    this.account = 'local';
  }

  static encodeUsernamePathSegment(username: string): string {
    const bytes = encodeUtf8(username);
    let encoded = '';
    for (let index = 0; index < bytes.length; index++) {
      const byte = bytes[index];
      const isLetter = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122);
      const isDigit = byte >= 48 && byte <= 57;
      if (isLetter || isDigit || byte === 45 || byte === 46 || byte === 42 || byte === 95) {
        encoded += String.fromCharCode(byte);
      } else {
        encoded += `%${byte.toString(16).toUpperCase().padStart(2, '0')}`;
      }
    }
    return encoded;
  }

  static sessionPath(hostId: string, username: string): string {
    return `/v1/hosts/${encodeURIComponent(hostId)}/users/${SyncClient.encodeUsernamePathSegment(username)}/sessions`;
  }

  static async legacySyncKeys(host: HostProfile): Promise<string[]> {
    const sources: string[] = [];
    if (host.syncId.trim().length > 0) sources.push(`manual:${host.syncId.trim()}`);
    if (host.syncFingerprint.trim().length > 0) sources.push(host.syncFingerprint);
    if (host.legacyAddress.trim().length > 0) sources.push(host.legacyAddress.toLowerCase());
    if (host.address.trim().length > 0) sources.push(host.address.toLowerCase());
    if (host.lanAddress.trim().length > 0) sources.push(host.lanAddress.toLowerCase());
    if (host.externalAddress.trim().length > 0) sources.push(host.externalAddress.toLowerCase());
    const keys: string[] = [];
    for (const source of sources) {
      const hex = sha256Hex(source);
      if (!keys.includes(hex)) keys.push(hex);
    }
    return keys;
  }

  static async buildHostProfilePayload(host: HostProfile, selectedAgentCommand: string): Promise<HostSyncPayload> {
    return {
      id: host.id,
      name: host.name,
      lan_address: host.lanAddress,
      external_address: host.externalAddress,
      lan_port: host.lanPort,
      external_port: host.externalPort,
      port: host.port,
      username: host.username,
      icon: host.icon,
      selected_agent_command: selectedAgentCommand,
      legacy_keys: await SyncClient.legacySyncKeys(host)
    };
  }

  static matchesLegacyHost(host: HostProfile, remoteLegacyKeys: string[]): Promise<boolean> {
    return SyncClient.legacySyncKeys(host).then((keys) => keys.some((key) => remoteLegacyKeys.includes(key)));
  }

  static sessionItem(task: TerminalTask): SyncSessionItem {
    return {
      id: normalizeSessionId(task.id),
      directory_path: task.directory.path,
      directory_name: task.directory.name,
      agent_name: task.agent.name,
      agent_command: task.agent.command,
      display_name: task.displayName,
      title_source: task.titleSource
    };
  }

  static mergeSessionItems(remoteItems: SyncSessionItem[], mutations: PendingSessionMutation[]): SyncSessionItem[] {
    const merged = new Map<string, SyncSessionItem>();
    for (const item of remoteItems) {
      const id = normalizeSessionId(item.id);
      if (id.length > 0) merged.set(id, item);
    }
    for (const mutation of mutations) {
      const id = normalizeSessionId(mutation.sessionId);
      if (id.length === 0) continue;
      if (mutation.method === 'DELETE') {
        merged.delete(id);
      } else if (mutation.method === 'PUT' && mutation.item !== undefined) {
        const itemId = normalizeSessionId(mutation.item.id).length > 0 ? normalizeSessionId(mutation.item.id) : id;
        merged.set(itemId, mutation.item);
      }
    }
    return Array.from(merged.values());
  }

  static operationLogPayload(entry: OperationLogEntry): OperationLogSyncPayload {
    return {
      id: entry.id,
      created_at: entry.createdAt,
      updated_at: entry.updatedAt,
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
      title_source: entry.titleSource,
      client: entry.client,
      action: entry.action,
      agent_icon: entry.agentIcon
    };
  }

  static async authenticate(url: string, action: string, username: string, password: string): Promise<SyncAuthResult> {
    const client = new SyncClient();
    client.baseUrl = url.trim().replace(/\/+$/g, '');
    const actionPath = encodeURIComponent(action.trim());
    if (actionPath.length === 0) throw new Error('Authentication action is required');
    const payload: AuthRequestPayload = {
      username: username.trim(),
      password
    };
    const responseBody = await client.request(http.RequestMethod.POST, `/v1/auth/${actionPath}`, payload, false);
    const response = parseJson<AuthResponse>(responseBody, 'Authentication');
    if (response.access_token === undefined || response.access_token.length === 0) {
      throw new Error(safeText(response.error, 'Authentication response did not contain an access token'));
    }
    return {
      username: safeText(response.username, username.trim()),
      accessToken: response.access_token,
      responseBody
    };
  }

  async listHosts(): Promise<HostProfile[]> {
    const body = await this.requestJson(http.RequestMethod.GET, '/v1/hosts');
    const response = parseJson<HostListResponse>(body, 'List hosts');
    if (!Array.isArray(response.hosts)) throw new Error('List hosts response is missing the hosts array');
    return deserializeHostProfiles(JSON.stringify(response.hosts));
  }

  async saveHost(host: HostProfile, selectedAgentCommand: string = host.selectedAgentCommand ?? ''): Promise<RevisionResult> {
    const payload = await SyncClient.buildHostProfilePayload(host, selectedAgentCommand);
    return this.revisionRequest(http.RequestMethod.PUT, `/v1/hosts/${encodeURIComponent(host.id)}`, payload, 'Save host');
  }

  async deleteHost(id: string): Promise<void> {
    await this.requestJson(http.RequestMethod.DELETE, `/v1/hosts/${encodeURIComponent(id)}`);
  }

  async getHostState(id: string): Promise<HostState> {
    const body = await this.requestJson(http.RequestMethod.GET, `/v1/hosts/${encodeURIComponent(id)}/state`);
    const response = parseJson<HostStateResponse>(body, 'Get host state');
    return {
      revision: safeRevision(response.revision),
      state: response.state ?? {},
      responseBody: body
    };
  }

  async updateHostState(id: string, changes: Record<string, Object>): Promise<RevisionResult> {
    const path = `/v1/hosts/${encodeURIComponent(id)}/state`;
    for (let attempt = 0; attempt < 3; attempt++) {
      const current = await this.getHostState(id);
      const state: Record<string, Object> = {};
      Object.keys(current.state).forEach((key) => { state[key] = current.state[key]; });
      Object.keys(changes).forEach((key) => { state[key] = changes[key]; });
      try {
        const payload: HostStateUpdatePayload = { state, base_revision: current.revision };
        return await this.revisionRequest(http.RequestMethod.PUT, path, payload, 'Update host state');
      } catch (error) {
        if (!(error instanceof SyncConflictError) || attempt === 2) {
          if (error instanceof Error) throw error;
          throw new Error(String(error));
        }
      }
    }
    throw new Error('Host state update failed after retrying revision conflicts');
  }

  async getWorkspaces(hostId: string): Promise<Revisioned<ProjectDirectory>> {
    const body = await this.requestJson(http.RequestMethod.GET, `/v1/workspaces/${encodeURIComponent(hostId)}`);
    const response = parseJson<WorkspacesResponse>(body, 'Get workspaces');
    if (!Array.isArray(response.workspaces)) throw new Error('Get workspaces response is missing the workspaces array');
    return {
      items: response.workspaces.map((item) => workspaceFromWire(item)),
      revision: safeRevision(response.revision),
      configured: response.configured ?? false,
      responseBody: body
    };
  }

  async saveWorkspaces(hostId: string, items: ProjectDirectory[], baseRevision: number, orderChanged: boolean = false): Promise<Revisioned<ProjectDirectory>> {
    const payload: WorkspacesUpdatePayload = {
      workspaces: items.map((item) => workspacePayload(item)),
      base_revision: baseRevision,
      order_changed: orderChanged
    };
    const body = await this.request(http.RequestMethod.PUT, `/v1/workspaces/${encodeURIComponent(hostId)}`, payload, true);
    const response = parseJson<WorkspacesResponse>(body, 'Save workspaces');
    if (!Array.isArray(response.workspaces)) throw new Error('Save workspaces response is missing the workspaces array');
    return {
      items: response.workspaces.map((item) => workspaceFromWire(item)),
      revision: safeRevision(response.revision),
      configured: response.configured ?? true,
      responseBody: body
    };
  }

  async getAgents(): Promise<Revisioned<AgentPreset>> {
    const body = await this.requestJson(http.RequestMethod.GET, '/v1/agents/account');
    const response = parseJson<AgentsResponse>(body, 'Get agents');
    if (!Array.isArray(response.agents)) throw new Error('Get agents response is missing the agents array');
    return {
      items: response.agents.map((item) => agentFromWire(item)),
      revision: safeRevision(response.revision),
      configured: response.configured ?? false,
      responseBody: body
    };
  }

  async saveAgents(items: AgentPreset[], baseRevision: number): Promise<Revisioned<AgentPreset>> {
    const payload: AgentsUpdatePayload = {
      agents: items.map((item) => agentPayload(item)),
      base_revision: baseRevision
    };
    const body = await this.request(http.RequestMethod.PUT, '/v1/agents/account', payload, true);
    const response = parseJson<AgentsResponse>(body, 'Save agents');
    if (!Array.isArray(response.agents)) throw new Error('Save agents response is missing the agents array');
    return {
      items: response.agents.map((item) => agentFromWire(item)),
      revision: safeRevision(response.revision),
      configured: response.configured ?? true,
      responseBody: body
    };
  }

  async listSessions(hostId: string, username: string): Promise<SyncSessionItem[]> {
    const body = await this.requestJson(http.RequestMethod.GET, SyncClient.sessionPath(hostId, username));
    const response = parseJson<SessionListResponse>(body, 'List sessions');
    if (!Array.isArray(response.sessions)) throw new Error('List sessions response is missing the sessions array');
    return response.sessions.filter((item) => typeof item.id === 'string' && item.id.length > 0);
  }

  async syncSessions(hostId: string, username: string, mutations: PendingSessionMutation[]): Promise<SessionSyncBatch> {
    const path = SyncClient.sessionPath(hostId, username);
    const completedMutationIds: string[] = [];
    let failedMutations = 0;
    for (const mutation of mutations) {
      if (mutation.hostId !== hostId || mutation.username !== username) continue;
      const sessionId = encodeURIComponent(normalizeSessionId(mutation.sessionId));
      try {
        if (mutation.method === 'PUT') {
          if (mutation.item === undefined) throw new Error('Pending session PUT has no item payload');
          await this.requestJson(http.RequestMethod.PUT, `${path}/${sessionId}`, mutation.item);
        } else {
          await this.requestJson(http.RequestMethod.DELETE, `${path}/${sessionId}`);
        }
        if (mutation.mutationId.length > 0) completedMutationIds.push(mutation.mutationId);
      } catch (error) {
        if (error instanceof SyncHttpError && (error.status === 400 || error.status === 404)) {
          if (mutation.mutationId.length > 0) completedMutationIds.push(mutation.mutationId);
        } else {
          failedMutations++;
        }
      }
    }
    const remoteItems = await this.listSessions(hostId, username);
    return { remoteItems, completedMutationIds, failedMutations };
  }

  async fetchOperationLogs(limit: number = 200): Promise<OperationLogEntry[]> {
    const boundedLimit = Math.min(500, Math.max(1, Math.floor(limit)));
    const body = await this.requestJson(http.RequestMethod.GET, `/v1/operation-logs?limit=${boundedLimit}`);
    const response = parseJson<OperationLogsResponse>(body, 'Fetch operation logs');
    if (!Array.isArray(response.logs)) throw new Error('Fetch operation logs response is missing the logs array');
    return response.logs.map((entry) => operationLogFromWire(entry, this.account));
  }

  async pushOperationLogs(items: OperationLogEntry[]): Promise<OperationLogEntry[]> {
    const payload: OperationLogsPayload = { logs: items.map((entry) => SyncClient.operationLogPayload(entry)) };
    const body = await this.requestJson(http.RequestMethod.POST, '/v1/operation-logs', payload);
    const response = parseJson<OperationLogsResponse>(body, 'Push operation logs');
    if (response.logs === undefined) return items;
    return response.logs.map((entry) => operationLogFromWire(entry, this.account));
  }

  private async revisionRequest(method: http.RequestMethod, path: string, payload: Object, operation: string): Promise<RevisionResult> {
    const body = await this.request(method, path, payload, true);
    const response = parseJson<ApiSuccessResponse>(body, operation);
    return { revision: safeRevision(response.revision), responseBody: body };
  }

  private async requestJson(method: http.RequestMethod, path: string, payload?: Object): Promise<string> {
    return this.request(method, path, payload, true);
  }

  private endpoint(path: string): string {
    const base = this.baseUrl.trim().replace(/\/+$/g, '');
    if (!/^https?:\/\/[^/?#]+(?:\/[^?#]*)?$/i.test(base)) {
      throw new Error('Sync address must begin with http:// or https://');
    }
    return `${base}${path.startsWith('/') ? path : `/${path}`}`;
  }

  private async request(method: http.RequestMethod, path: string, payload?: Object, authorized: boolean = true): Promise<string> {
    if (authorized && this.token.length === 0) throw new Error('No sync access token is configured');
    const headers: SyncHttpHeaders = {
      Accept: 'application/json',
      'Content-Type': 'application/json'
    };
    if (authorized) headers.Authorization = `Bearer ${this.token}`;
    const options: http.HttpRequestOptions = {
      method,
      header: headers,
      connectTimeout: method === http.RequestMethod.POST && !authorized ? 10000 : 5000,
      readTimeout: method === http.RequestMethod.POST && !authorized ? 10000 : 5000,
      usingCache: false,
      maxRedirects: 0,
      reuseConnections: false
    };
    if (payload !== undefined) options.body = JSON.stringify(payload);
    const request = http.createHttp();
    try {
      const response = await request.request(this.endpoint(path), options);
      const responseBody = responseToText(response.result);
      const status = Number(response.responseCode);
      if (status >= 300 && status < 400) {
        throw new SyncHttpError(status, responseBody, `Sync request redirected (HTTP ${status})`);
      }
      if (status < 200 || status >= 300) throw syncErrorForResponse(status, responseBody);
      return responseBody;
    } finally {
      request.destroy();
    }
  }
}
