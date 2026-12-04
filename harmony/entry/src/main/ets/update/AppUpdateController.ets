import common from '@ohos.app.ability.common';
import { updateManager } from '@kit.AppGalleryKit';
import { HarmonyAppUpdate } from './UpdatePolicy';
import { AppUpdateClient } from './AppUpdateClient';
import { localStore } from '../storage/LocalStore';

export interface AppUpdateStatus {
  checking: boolean;
  downloading: boolean;
  progress: number;
  offer?: HarmonyAppUpdate;
  downloadedPath?: string;
  marketUpdateAvailable: boolean;
  message: string;
  error: string;
}

/** One update lifecycle shared by Settings and later Jarvis controls. */
export class AppUpdateController {
  private readonly client: AppUpdateClient = new AppUpdateClient();
  private context: common.UIAbilityContext | undefined = undefined;
  private state: AppUpdateStatus = {
    checking: false, downloading: false, progress: 0, marketUpdateAvailable: false, message: '尚未检查更新', error: ''
  };
  private readonly listeners: Set<(state: AppUpdateStatus) => void> = new Set<(state: AppUpdateStatus) => void>();

  configure(context: common.UIAbilityContext): void { this.context = context; }

  status(): AppUpdateStatus { return copyStatus(this.state); }

  subscribe(listener: (state: AppUpdateStatus) => void): () => void {
    this.listeners.add(listener);
    listener(this.status());
    return (): void => { this.listeners.delete(listener); };
  }

  async check(): Promise<void> {
    if (this.state.checking || this.state.downloading) return;
    this.publish({ checking: true, downloading: false, progress: 0, marketUpdateAvailable: false,
      message: '正在检查 HarmonyOS HAP 更新', error: '' });
    try {
      const settings = await localStore.loadAccountSettings(localStore.activeAccountName());
      const update: HarmonyAppUpdate | undefined = await this.client.check(
        settings.updateManifestUrl, 'dev.remote.terminal.harmony', 1);
      this.publish({
        checking: false,
        downloading: false,
        progress: 0,
        marketUpdateAvailable: false,
        offer: update,
        message: update === undefined ? '当前已是最新版本' : `发现 HarmonyOS ${update.versionName}`,
        error: ''
      });
    } catch (error) {
      this.publish({ checking: false, downloading: false, progress: 0, marketUpdateAvailable: false,
        message: '版本检查失败', error: errorText(error) });
    }
  }

  async checkAppGallery(): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || this.state.checking || this.state.downloading) return;
    this.publish({ checking: true, downloading: false, progress: 0, marketUpdateAvailable: false,
      message: '正在检查 AppGallery 版本', error: '' });
    try {
      const result: updateManager.CheckUpdateResult = await updateManager.checkAppUpdate(context);
      const available: boolean = result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST;
      this.publish({ checking: false, downloading: false, progress: 0, marketUpdateAvailable: available,
        offer: this.state.offer, downloadedPath: this.state.downloadedPath,
        message: available ? 'AppGallery 有可用更新' : 'AppGallery 当前没有新版本', error: '' });
    } catch (error) {
      this.publish({ checking: false, downloading: false, progress: 0, marketUpdateAvailable: false,
        offer: this.state.offer, downloadedPath: this.state.downloadedPath,
        message: 'AppGallery 版本检查失败', error: errorText(error) });
    }
  }

  async showAppGalleryUpdate(): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || !this.state.marketUpdateAvailable) return;
    try {
      const result: updateManager.ShowUpdateResultCode = await updateManager.showUpdateDialog(context);
      if (result !== updateManager.ShowUpdateResultCode.SHOW_DIALOG_SUCCESS) {
        this.publish({ checking: false, downloading: false, progress: this.state.progress,
          marketUpdateAvailable: this.state.marketUpdateAvailable, offer: this.state.offer,
          downloadedPath: this.state.downloadedPath, message: 'AppGallery 升级窗口未能打开', error: '' });
      }
    } catch (error) {
      this.publish({ checking: false, downloading: false, progress: this.state.progress,
        marketUpdateAvailable: this.state.marketUpdateAvailable, offer: this.state.offer,
        downloadedPath: this.state.downloadedPath, message: 'AppGallery 升级窗口打开失败', error: errorText(error) });
    }
  }

  async download(): Promise<void> {
    const update: HarmonyAppUpdate | undefined = this.state.offer;
    const context: common.UIAbilityContext | undefined = this.context;
    if (update === undefined || context === undefined || this.state.downloading) return;
    this.publish({ checking: false, downloading: true, progress: 0, marketUpdateAvailable: this.state.marketUpdateAvailable, offer: update,
      message: `正在下载 HarmonyOS ${update.versionName}`, error: '' });
    try {
      const downloadedPath: string = await this.client.download(context, update, (progress: number): void => {
        this.publish({ checking: false, downloading: true, progress, marketUpdateAvailable: this.state.marketUpdateAvailable, offer: update,
          message: `正在下载 HarmonyOS ${update.versionName}`, error: '' });
      });
      this.publish({ checking: false, downloading: false, progress: 100, marketUpdateAvailable: this.state.marketUpdateAvailable, offer: update, downloadedPath,
        message: `HAP 已下载并通过 SHA-256 校验：${downloadedPath}`, error: '' });
    } catch (error) {
      const message: string = errorText(error);
      this.publish({ checking: false, downloading: false, progress: this.state.progress, marketUpdateAvailable: this.state.marketUpdateAvailable, offer: update,
        message: '下载已停止或失败', error: message });
    }
  }

  async stop(): Promise<void> {
    if (!this.state.downloading) return;
    try { await this.client.stop(); } catch (_) {}
    this.publish({ checking: false, downloading: false, progress: this.state.progress, marketUpdateAvailable: this.state.marketUpdateAvailable,
      offer: this.state.offer, message: '下载已暂停', error: '' });
  }

  async handoffToAppGallery(): Promise<void> {
    const update: HarmonyAppUpdate | undefined = this.state.offer;
    const context: common.UIAbilityContext | undefined = this.context;
    const url: string = update?.appGalleryUrl ?? '';
    if (context === undefined || url.length === 0) throw new Error('更新清单未提供应用市场版本页');
    await context.openLink(url);
  }

  private publish(next: AppUpdateStatus): void {
    this.state = copyStatus(next);
    for (const listener of this.listeners) listener(this.status());
  }
}

function copyStatus(state: AppUpdateStatus): AppUpdateStatus {
  const result: AppUpdateStatus = {
    checking: state.checking,
    downloading: state.downloading,
    progress: state.progress,
    marketUpdateAvailable: state.marketUpdateAvailable,
    message: state.message,
    error: state.error
  };
  if (state.offer !== undefined) result.offer = state.offer;
  if (state.downloadedPath !== undefined) result.downloadedPath = state.downloadedPath;
  return result;
}

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}

export const appUpdateController: AppUpdateController = new AppUpdateController();
