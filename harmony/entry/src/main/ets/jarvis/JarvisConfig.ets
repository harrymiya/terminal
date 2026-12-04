import { AccountSettings } from '../model/Models';
import { LocalStore, localStore } from '../storage/LocalStore';
import { SyncCoordinator, syncCoordinator } from '../sync/SyncCoordinator';

export interface JarvisRuntimeConfig {
  enabled: boolean;
  useApi: boolean;
  apiUrl: string;
  apiName: string;
  apiKey: string;
  model: string;
  effort: string;
  targetHostId: string;
  targetAgentCommand: string;
  targetWorkspacePath: string;
  asrMode: string;
  wakeWord: string;
  cloudAsrEnabled: boolean;
  cloudAsrUrl: string;
  cloudAsrModel: string;
  cloudAsrApiKey: string;
  voiceRate: number;
  voicePitch: number;
  voiceVolume: number;
  watchSpeakEnabled: boolean;
  meetingContinueInBackground: boolean;
}

/** Loads account preferences and API credentials through the encrypted LocalStore vault. */
export class JarvisConfig {
  private readonly store: LocalStore;
  private readonly sync: SyncCoordinator;

  constructor(store: LocalStore = localStore, sync: SyncCoordinator = syncCoordinator) {
    this.store = store;
    this.sync = sync;
  }

  async load(): Promise<JarvisRuntimeConfig> {
    const account: string = this.store.activeAccountName();
    const settings: AccountSettings = await this.store.loadAccountSettings(account);
    return {
      enabled: settings.jarvisEnabled,
      useApi: settings.jarvisModelApiEnabled,
      apiUrl: settings.jarvisModelApiUrl,
      apiName: settings.jarvisModelApiName,
      apiKey: await this.store.loadSecret(account, 'jarvis.model.apiKey') ?? '',
      model: settings.jarvisModel,
      effort: settings.jarvisEffort,
      targetHostId: settings.jarvisTargetHostId,
      targetAgentCommand: settings.jarvisTargetAgentCommand,
      targetWorkspacePath: await this.store.loadSecret(account, 'jarvis.targetWorkspacePath') ?? '',
      asrMode: settings.jarvisAsrMode,
      wakeWord: settings.jarvisWakeWord,
      cloudAsrEnabled: settings.jarvisCloudAsrEnabled,
      cloudAsrUrl: settings.jarvisCloudAsrUrl,
      cloudAsrModel: settings.jarvisCloudAsrModel,
      cloudAsrApiKey: await this.store.loadSecret(account, 'jarvis.cloudAsr.apiKey') ?? '',
      voiceRate: 1,
      voicePitch: 1,
      voiceVolume: 1,
      watchSpeakEnabled: settings.jarvisWatchSpeakEnabled,
      meetingContinueInBackground: settings.meetingContinueInBackground
    };
  }

  async setTarget(hostId: string, agentCommand: string, workspacePath: string = ''): Promise<void> {
    const account: string = this.store.activeAccountName();
    const settings: AccountSettings = await this.store.loadAccountSettings(account);
    settings.jarvisTargetHostId = hostId;
    settings.jarvisTargetAgentCommand = agentCommand;
    await this.sync.updateSettings(settings);
    await this.store.saveSecret(account, 'jarvis.targetWorkspacePath', workspacePath);
  }

  async saveApiKey(value: string): Promise<void> {
    await this.store.saveSecret(this.store.activeAccountName(), 'jarvis.model.apiKey', value.trim());
  }
}
