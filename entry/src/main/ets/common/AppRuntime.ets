import { common, Want } from '@kit.AbilityKit';
import { AppStore } from '../store/AppStore';
import { parsePairingText } from '../core/pairing/PairingLink';
import { RES } from './Res';

/**
 * Process-wide glue between the UIAbility and the app state: holds the ability
 * context for storage and scanning, and turns incoming wants (pairing links)
 * into store actions.
 */
export class AppRuntime {
  private static contextValue: common.Context | null = null;

  static setContext(context: common.Context): void {
    AppRuntime.contextValue = context;
    RES.attach(context.resourceManager);
  }

  static context(): common.Context {
    if (AppRuntime.contextValue === null) {
      throw new Error('application context is not available yet');
    }
    return AppRuntime.contextValue;
  }

  static async bootstrap(): Promise<void> {
    await AppStore.instance.init(AppRuntime.context());
  }

  /** Handles cmux-harmony://pair links that launched or resumed the app. */
  static handleWant(want: Want): void {
    const uri: string | undefined = want.uri;
    if (uri === undefined || uri === '') {
      return;
    }
    const info = parsePairingText(uri);
    if (info === null) {
      AppStore.instance.showToast(RES.string('pairing_invalid'));
      return;
    }
    AppStore.instance.applyPairing(AppRuntime.context(), info).catch((e: Error) => {
      AppStore.instance.showToast(e.message);
    });
  }

  static setForeground(foreground: boolean): void {
    AppStore.instance.setForeground(foreground);
  }
}
