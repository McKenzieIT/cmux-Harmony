import { preferences } from '@kit.ArkData';
import { asset } from '@kit.AssetStoreKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { Log } from '../../common/Logger';
import { PairingInfo } from './PairingLink';

const PREFS_NAME: string = 'cmux_harmony';
const KEY_HOST: string = 'host';
const KEY_PORT: string = 'port';
const KEY_NAME: string = 'name';
const ASSET_ALIAS: string = 'cmux-harmony.gateway-token';

/** Asset Store error codes: NOT_FOUND and DUPLICATE are expected outcomes here. */
const ASSET_NOT_FOUND: number = 24000002;
const ASSET_DUPLICATE: number = 24000003;

/**
 * Keeps the pairing between launches: address and Mac name in Preferences, the
 * token in Asset Store (encrypted at rest by the system).
 */
export class PairingStore {
  static async load(context: common.Context): Promise<PairingInfo | null> {
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      const host = prefs.getSync(KEY_HOST, '') as string;
      const port = prefs.getSync(KEY_PORT, 0) as number;
      const name = prefs.getSync(KEY_NAME, '') as string;
      const token = PairingStore.readToken();
      if (host === '' || !(port > 0) || token === '') {
        return null;
      }
      const info: PairingInfo = { host: host, port: port, token: token, name: name };
      return info;
    } catch (e) {
      const err = e as BusinessError;
      Log.warn('cannot load pairing: ' + err.message);
      return null;
    }
  }

  static async save(context: common.Context, info: PairingInfo): Promise<void> {
    const options: preferences.Options = { name: PREFS_NAME };
    const prefs = preferences.getPreferencesSync(context, options);
    prefs.putSync(KEY_HOST, info.host);
    prefs.putSync(KEY_PORT, info.port);
    prefs.putSync(KEY_NAME, info.name);
    await prefs.flush();
    PairingStore.writeToken(info.token);
  }

  static async clear(context: common.Context): Promise<void> {
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      prefs.deleteSync(KEY_HOST);
      prefs.deleteSync(KEY_PORT);
      prefs.deleteSync(KEY_NAME);
      await prefs.flush();
    } catch (e) {
      Log.warn('cannot clear preferences');
    }
    PairingStore.removeToken();
  }

  private static aliasBytes(): Uint8Array {
    return new util.TextEncoder().encodeInto(ASSET_ALIAS);
  }

  private static aliasQuery(): asset.AssetMap {
    const query: asset.AssetMap = new Map<string, asset.Value>();
    query.set(asset.Tag.ALIAS, PairingStore.aliasBytes());
    return query;
  }

  private static readToken(): string {
    try {
      const query: asset.AssetMap = new Map<string, asset.Value>();
      query.set(asset.Tag.ALIAS, PairingStore.aliasBytes());
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const found: Array<asset.AssetMap> = asset.querySync(query);
      if (found.length === 0) {
        return '';
      }
      const secret: asset.Value | undefined = found[0].get(asset.Tag.SECRET);
      if (secret === undefined || !(secret instanceof Uint8Array)) {
        return '';
      }
      return util.TextDecoder.create("utf-8").decodeToString(secret as Uint8Array);
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== ASSET_NOT_FOUND) {
        Log.warn('cannot read the token: ' + err.code.toString() + ' ' + err.message);
      }
      return '';
    }
  }

  private static writeToken(token: string): void {
    const attrs: asset.AssetMap = new Map<string, asset.Value>();
    attrs.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(token));
    attrs.set(asset.Tag.ALIAS, PairingStore.aliasBytes());
    attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      asset.addSync(attrs);
      return;
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== ASSET_DUPLICATE) {
        throw err;
      }
    }
    const update: asset.AssetMap = new Map<string, asset.Value>();
    update.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(token));
    asset.updateSync(PairingStore.aliasQuery(), update);
  }

  private static removeToken(): void {
    try {
      asset.removeSync(PairingStore.aliasQuery());
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== ASSET_NOT_FOUND) {
        Log.warn('cannot remove the token: ' + err.code.toString());
      }
    }
  }
}
