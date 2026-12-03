import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(windowStage: window.WindowStage): void {
    localStore.initialize(this.context).then(() => syncCoordinator.initialize()).catch((error: Error) => {
      console.error(`Local storage or sync initialization failed: ${error.message}`);
    });
    windowStage.loadContent('pages/Index');
  }

  onForeground(): void {
    syncCoordinator.resume();
  }

  onBackground(): void {
    syncCoordinator.stop();
  }
}
