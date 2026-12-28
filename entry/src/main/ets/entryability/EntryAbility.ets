import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppRuntime } from '../common/AppRuntime';

const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppRuntime.setContext(this.context);
    AppRuntime.handleWant(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppRuntime.handleWant(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
      this.matchWindowBackground(windowStage);
    });
  }

  /**
   * The status bar and the navigation indicator show the window background.
   * Pages paint their own background below them, so the window gets the app's
   * background color: otherwise a page ends in a strip of another color.
   */
  private matchWindowBackground(windowStage: window.WindowStage): void {
    try {
      const color: number = this.context.resourceManager.getColorSync($r('app.color.background'));
      windowStage.getMainWindowSync().setWindowBackgroundColor('#' + color.toString(16).padStart(6, '0'));
    } catch (e) {
      // Cosmetic only; the system default stays.
      hilog.warn(DOMAIN, TAG, 'Cannot set the window background: %{public}s', (e as Error).message);
    }
  }

  onForeground(): void {
    AppRuntime.setForeground(true);
  }

  onBackground(): void {
    AppRuntime.setForeground(false);
  }
}
