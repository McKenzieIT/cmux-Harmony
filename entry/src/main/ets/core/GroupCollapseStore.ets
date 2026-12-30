import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { asRecord } from '../common/Json';
import { Log } from '../common/Logger';

const PREFS_NAME: string = 'cmux_harmony';
const KEY_COLLAPSED: string = 'groups_collapsed';

/**
 * Which groups this phone keeps collapsed, by group id. Local state only: the
 * Mac's is_collapsed seeds a group the first time the phone sees it, after that
 * the phone decides, and nothing is ever written back. Like the display
 * settings these are preferences, not secrets, so Preferences will do.
 */
export class GroupCollapseStore {
  static load(context: common.Context): Map<string, boolean> {
    const out = new Map<string, boolean>();
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      const text = prefs.getSync(KEY_COLLAPSED, '') as string;
      if (typeof text === 'string' && text !== '') {
        const rec = asRecord(JSON.parse(text) as Object);
        if (rec !== null) {
          for (const id of Object.keys(rec)) {
            out.set(id, rec[id] === true);
          }
        }
      }
    } catch (e) {
      Log.warn('cannot load the collapsed groups: ' + (e as BusinessError).message);
    }
    return out;
  }

  /** Keeps the whole table; losing it only means the Mac's states seed it again. */
  static async save(context: common.Context, collapsed: Map<string, boolean>): Promise<void> {
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      const parts: string[] = [];
      collapsed.forEach((value: boolean, key: string) => {
        parts.push(JSON.stringify(key) + ':' + (value ? 'true' : 'false'));
      });
      prefs.putSync(KEY_COLLAPSED, '{' + parts.join(',') + '}');
      await prefs.flush();
    } catch (e) {
      Log.warn('cannot save the collapsed groups: ' + (e as BusinessError).message);
    }
  }

  /** Forgets every decision; unpairing calls it, since the ids belong to that Mac. */
  static async clear(context: common.Context): Promise<void> {
    await GroupCollapseStore.save(context, new Map<string, boolean>());
  }
}
