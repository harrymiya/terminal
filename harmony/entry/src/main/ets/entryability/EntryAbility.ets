import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { sessionCoordinator } from '../session/SessionCoordinatorRuntime';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(windowStage: window.WindowStage): void {
    localStore.initialize(this.context).then(async (): Promise<void> => {
      await windowStage.loadContent('pages/Index');
      await syncCoordinator.initialize();
      await sessionCoordinator.initialize();
    }).catch((error: Error) => {
      console.error(`Local storage or sync initialization failed: ${error.message}`);
      void windowStage.loadContent('pages/Index');
    });
  }

  onForeground(): void {
    syncCoordinator.resume();
    void sessionCoordinator.onForeground();
  }

  onBackground(): void {
    syncCoordinator.stop();
  }
}
