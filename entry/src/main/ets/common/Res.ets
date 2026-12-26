import { resourceManager } from '@kit.LocalizationKit';

/**
 * Access to string resources from non-UI code. UI code uses $r() directly;
 * this is for messages assembled in stores and services.
 */
export class RES {
  private static manager: resourceManager.ResourceManager | null = null;

  static attach(manager: resourceManager.ResourceManager): void {
    RES.manager = manager;
  }

  static string(name: string, ...args: Object[]): string {
    if (RES.manager === null) {
      return name;
    }
    try {
      return RES.manager.getStringByNameSync(name, ...args);
    } catch (e) {
      return name;
    }
  }
}
