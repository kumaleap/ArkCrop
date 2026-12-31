import { UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want): void {
    AppStorage.setOrCreate('arkcropRunCheck', want.parameters?.['arkcropCheck'] === 'yes');
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index', (error) => {
      if (error.code) {
        console.error('ArkCrop load error ' + error.code + ' ' + error.message);
      }
    });
  }
}
