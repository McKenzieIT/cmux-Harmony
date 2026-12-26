import { resourceManager } from '@kit.LocalizationKit';

const PLACEHOLDERS: string[] = ['%d', '%s'];

/**
 * Access to string resources from non-UI code. UI code uses $r() directly;
 * this is for messages assembled in stores and services.
 *
 * getStringByNameSync takes no format arguments, so %d / %s placeholders are
 * filled in here, in order.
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
      return RES.fill(RES.manager.getStringByNameSync(name), args);
    } catch (e) {
      return name;
    }
  }

  /** Replaces each %d / %s in template with the next argument. */
  static fill(template: string, args: Object[]): string {
    let out = '';
    let rest = template;
    for (const arg of args) {
      let at = -1;
      for (const mark of PLACEHOLDERS) {
        const found = rest.indexOf(mark);
        if (found >= 0 && (at < 0 || found < at)) {
          at = found;
        }
      }
      if (at < 0) {
        break;
      }
      out += rest.substring(0, at) + arg.toString();
      rest = rest.substring(at + 2);
    }
    return out + rest;
  }
}
