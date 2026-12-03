import { JarvisAgent, JarvisModelCompleter, JarvisReply } from './JarvisAgent';
import { JarvisConfig, JarvisRuntimeConfig } from './JarvisConfig';
import { ModelClient } from './ModelClient';
import { MemoryManager } from './MemoryManager';
import { RemoteCliModel } from './RemoteCliModel';
import { JarvisToolRegistry } from './mcp/JarvisToolRegistry';
import { ToolArguments, ToolOpResult } from './mcp/McpTool';

export interface JarvisCoordinatorPort {
  appState(): Promise<string>;
}

/** Owns manual/text Jarvis turns; Task 10 attaches voice and background lifecycle adapters. */
export class JarvisCoordinator {
  private readonly configStore: JarvisConfig;
  private readonly apiModel: ModelClient;
  private readonly remoteModel: RemoteCliModel;
  private readonly tools: JarvisToolRegistry;
  private readonly agent: JarvisAgent;
  private readonly port: JarvisCoordinatorPort;
  private started: boolean = false;
  private awakeOnce: boolean = false;

  constructor(configStore: JarvisConfig, apiModel: ModelClient, remoteModel: RemoteCliModel,
    tools: JarvisToolRegistry, memory: MemoryManager, port: JarvisCoordinatorPort) {
    this.configStore = configStore;
    this.apiModel = apiModel;
    this.remoteModel = remoteModel;
    this.tools = tools;
    this.agent = new JarvisAgent(tools, memory);
    this.port = port;
  }

  isStarted(): boolean { return this.started; }

  async start(): Promise<void> {
    this.started = true;
    this.awakeOnce = false;
  }

  stop(): void {
    this.started = false;
    this.awakeOnce = false;
  }

  manualWake(): void {
    this.awakeOnce = true;
  }

  async configuration(): Promise<JarvisRuntimeConfig> {
    return await this.configStore.load();
  }

  async setTarget(hostId: string, agentCommand: string, workspacePath: string = ''): Promise<void> {
    await this.configStore.setTarget(hostId, agentCommand, workspacePath);
  }

  async respond(text: string): Promise<JarvisReply> {
    if (!this.started && !this.awakeOnce) await this.start();
    this.awakeOnce = false;
    const config: JarvisRuntimeConfig = await this.configStore.load();
    const completer: JarvisModelCompleter = async (prompt: string, current: JarvisRuntimeConfig): Promise<string> =>
      await this.complete(current, prompt);
    return await this.agent.respond(text, config, await this.port.appState(), completer);
  }

  async executeTool(name: string, args: ToolArguments): Promise<ToolOpResult> {
    return await this.tools.executeTool(name, args);
  }

  private async complete(config: JarvisRuntimeConfig, prompt: string): Promise<string> {
    let firstError: string = '';
    if (config.useApi) {
      try { return await this.apiModel.complete(config, prompt); }
      catch (error) { firstError = error instanceof Error ? error.message : String(error); }
      if (config.targetHostId.length > 0 && config.targetAgentCommand.length > 0) {
        try { return await this.remoteModel.complete(config, prompt); }
        catch (error) { throw new Error(`${firstError}；远端 CLI 备用模型也不可用：${error instanceof Error ? error.message : String(error)}`); }
      }
      throw new Error(firstError);
    }
    try { return await this.remoteModel.complete(config, prompt); }
    catch (error) { firstError = error instanceof Error ? error.message : String(error); }
    if (config.apiKey.trim().length > 0) {
      try { return await this.apiModel.complete(config, prompt); }
      catch (error) { throw new Error(`${firstError}；API 备用模型也不可用：${error instanceof Error ? error.message : String(error)}`); }
    }
    throw new Error(firstError);
  }
}
