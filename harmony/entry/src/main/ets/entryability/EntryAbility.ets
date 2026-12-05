import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { remoteAutoConfirmManager, sessionCoordinator } from '../session/SessionCoordinatorRuntime';
import { MeetingStore } from '../jarvis/meeting/MeetingStore';
import { AudioLifecycleRegistry } from '../jarvis/AudioLifecycleRegistry';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(windowStage: window.WindowStage): void {
    localStore.initialize(this.context).then(async (): Promise<void> => {
      await windowStage.loadContent('pages/Index');
      try {
        const mainWindow = await windowStage.getMainWindow();
        await mainWindow.setWindowBackgroundColor('#0B1020');
        await mainWindow.setWindowSystemBarProperties({
          statusBarColor: '#0B1020',
          statusBarContentColor: '#EAF0F8',
          navigationBarColor: '#0B1020',
          navigationBarContentColor: '#EAF0F8'
        });
      } catch (error) {
        console.warn(`Could not apply dark system bars: ${errorText(error)}`);
      }
      await syncCoordinator.initialize();
      try {
        const settings = await localStore.loadAccountSettings(localStore.activeAccountName());
        await remoteAutoConfirmManager.initialize(this.context, settings);
      } catch (error) {
        console.warn(`Remote task monitor initialization failed: ${errorText(error as Object)}`);
      }
      await sessionCoordinator.initialize();
      const meetingStore: MeetingStore = new MeetingStore(localStore);
      await meetingStore.recoverInterrupted();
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
    sessionCoordinator.onBackground();
    AudioLifecycleRegistry.onBackground();
  }
}

function errorText(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}
