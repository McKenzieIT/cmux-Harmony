import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Log } from '../../common/Logger';
import { KeyLayoutEntry, resolveLayout } from './KeyBar';

const PREFS_NAME: string = 'cmux_harmony';
const KEY_FONT: string = 'display_font';
const KEY_FIT: string = 'display_fit';
const KEY_PHONE: string = 'display_phone';
const KEY_ALT_NOTICE: string = 'display_alt_notice_dismissed';
const KEY_LAYOUT: string = 'terminal_key_layout';

/** How the terminal is drawn: the user's choices, shared by every terminal page. */
export interface DisplaySettings {
  fontSize: number;
  fitWidth: boolean;
  phoneWidth: boolean;
  /** "Don't show again" for the full-screen-app notice, as the official app keeps it. */
  altNoticeDismissed: boolean;
  /**
   * The key bar's layout: every key in the user's order, each shown or hidden.
   * Empty means the default bar.
   */
  keyLayout: KeyLayoutEntry[];
}

export const DEFAULT_FONT: number = 13;
export const DEFAULT_FIT: boolean = true;
export const DEFAULT_PHONE: boolean = false;

function defaults(): DisplaySettings {
  const settings: DisplaySettings = {
    fontSize: DEFAULT_FONT, fitWidth: DEFAULT_FIT, phoneWidth: DEFAULT_PHONE, altNoticeDismissed: false,
    keyLayout: []
  };
  return settings;
}

/**
 * Terminal display choices in Preferences. These are preferences rather than
 * secrets, so unlike the pairing token they need no encrypted storage.
 */
export class DisplayStore {
  static load(context: common.Context): DisplaySettings {
    const settings: DisplaySettings = defaults();
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      const font = prefs.getSync(KEY_FONT, DEFAULT_FONT) as number;
      if (font > 0) {
        settings.fontSize = font;
      }
      settings.fitWidth = (prefs.getSync(KEY_FIT, DEFAULT_FIT ? 1 : 0) as number) === 1;
      settings.phoneWidth = (prefs.getSync(KEY_PHONE, DEFAULT_PHONE ? 1 : 0) as number) === 1;
      settings.altNoticeDismissed = (prefs.getSync(KEY_ALT_NOTICE, 0) as number) === 1;
      // The key layout is a list of {id, shown}; anything else (an older
      // format, a corrupt entry) falls back to the default bar.
      const saved = prefs.getSync(KEY_LAYOUT, '') as string;
      if (saved !== '') {
        try {
          const parsed: Object = JSON.parse(saved) as Object;
          if (Array.isArray(parsed)) {
            const entries: KeyLayoutEntry[] = [];
            for (const raw of parsed as KeyLayoutEntry[]) {
              if (typeof raw.id === 'string') {
                entries.push({ id: raw.id, shown: raw.shown === true });
              }
            }
            settings.keyLayout = entries;
          }
        } catch (e) {
          Log.warn('the saved key layout is not readable: ' + (e as BusinessError).message);
        }
      }
    } catch (e) {
      Log.warn('cannot load the display settings: ' + (e as BusinessError).message);
    }
    return settings;
  }

  static async save(context: common.Context, settings: DisplaySettings): Promise<void> {
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      prefs.putSync(KEY_FONT, settings.fontSize);
      prefs.putSync(KEY_FIT, settings.fitWidth ? 1 : 0);
      prefs.putSync(KEY_PHONE, settings.phoneWidth ? 1 : 0);
      prefs.putSync(KEY_ALT_NOTICE, settings.altNoticeDismissed ? 1 : 0);
      prefs.putSync(KEY_LAYOUT, JSON.stringify(settings.keyLayout));
      await prefs.flush();
    } catch (e) {
      // Losing them only means the terminal starts at the default size again.
      Log.warn('cannot save the display settings: ' + (e as BusinessError).message);
    }
  }
}
