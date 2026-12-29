import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppRuntime } from '../common/AppRuntime';

const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  private windowStage: window.WindowStage | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppRuntime.setContext(this.context);
    AppRuntime.handleWant(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppRuntime.handleWant(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.windowStage = windowStage;
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
      this.matchWindowBackground(windowStage);
    });
  }

  /** A dark/light switch or a language change resolves the resources anew. */
  onConfigurationUpdate(_config: Configuration): void {
    if (this.windowStage !== null) {
      this.matchWindowBackground(this.windowStage);
    }
  }

  /**
   * The status bar and the navigation indicator show the window background.
   * Pages paint their own background below them, so the window gets the app's
   * background color: otherwise a page ends in a strip of another color.
   * The color is resolved through the window's UI context, which follows the
   * system's color mode; the ability's own resource manager still answered
   * with the light value when the app started in dark mode on a real phone.
   */
  private matchWindowBackground(windowStage: window.WindowStage): void {
    try {
      const host = windowStage.getMainWindowSync().getUIContext().getHostContext();
      const manager = host === undefined ? this.context.resourceManager : host.resourceManager;
      // By id, not by the $r object: with the object the manager answered with
      // the light value even in dark mode (seen on a HarmonyOS 7.0 phone).
      const color: number = manager.getColorSync($r('app.color.background').id);
      hilog.info(DOMAIN, TAG, 'window background %{public}s, color mode %{public}s', color.toString(16).padStart(6, '0'),
        manager.getConfigurationSync().colorMode.toString());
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
