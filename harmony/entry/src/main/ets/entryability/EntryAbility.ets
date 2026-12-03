import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { localStore } from '../storage/LocalStore';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(windowStage: window.WindowStage): void {
    localStore.initialize(this.context).catch((error: Error) => {
      console.error(`Local storage initialization failed: ${error.message}`);
    });
    windowStage.loadContent('pages/Index');
  }
}
