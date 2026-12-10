import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index', (error) => {
      if (error.code !== 0) {
        hilog.error(0x3200, 'Xiaohe', 'Failed to open the start page: %{public}d', error.code);
      }
    });
  }
}
