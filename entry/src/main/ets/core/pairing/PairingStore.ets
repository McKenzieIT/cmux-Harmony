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
const KEY_READ_ONLY: string = 'read_only';
const ASSET_ALIAS: string = 'cmux-harmony.gateway-token';

/** Asset Store error codes: NOT_FOUND and DUPLICATE are expected outcomes here. */
const ASSET_NOT_FOUND: number = 24000002;
const ASSET_DUPLICATE: number = 24000003;

function describe(e: Object): string {
  const err = e as BusinessError;
  return err.code.toString() + ' ' + err.message;
}

/**
 * Keeps the pairing between launches: address and Mac name in Preferences, the
 * token in Asset Store (encrypted at rest by the system).
 */
export class PairingStore {
  static async load(context: common.Context): Promise<PairingInfo | null> {
    let host = '';
    let port = 0;
    let name = '';
    let readOnly = false;
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      host = prefs.getSync(KEY_HOST, '') as string;
      port = prefs.getSync(KEY_PORT, 0) as number;
      name = prefs.getSync(KEY_NAME, '') as string;
      readOnly = (prefs.getSync(KEY_READ_ONLY, 0) as number) === 1;
    } catch (e) {
      Log.warn('cannot load the saved address: ' + describe(e));
    }
    const token = PairingStore.readToken();
    if (host === '' || !(port > 0) || token === '') {
      return null;
    }
    const info: PairingInfo = { host: host, port: port, token: token, name: name, readOnly: readOnly };
    return info;
  }

  static async save(context: common.Context, info: PairingInfo): Promise<void> {
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      prefs.putSync(KEY_HOST, info.host);
      prefs.putSync(KEY_PORT, info.port);
      prefs.putSync(KEY_NAME, info.name);
      prefs.putSync(KEY_READ_ONLY, info.readOnly ? 1 : 0);
      await prefs.flush();
    } catch (e) {
      // The address is a convenience; losing it only means typing it again.
      Log.warn('cannot save the address: ' + describe(e));
    }
    PairingStore.writeToken(info.token);
  }

  static async clear(context: common.Context): Promise<void> {
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(context, options);
      prefs.deleteSync(KEY_HOST);
      prefs.deleteSync(KEY_PORT);
      prefs.deleteSync(KEY_NAME);
      prefs.deleteSync(KEY_READ_ONLY);
      await prefs.flush();
    } catch (e) {
      Log.warn('cannot clear preferences: ' + describe(e));
    }
    PairingStore.removeToken();
  }

  private static aliasBytes(): Uint8Array {
    return new util.TextEncoder().encodeInto(ASSET_ALIAS);
  }

  private static aliasQuery(): asset.AssetMap {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, PairingStore.aliasBytes());
    return query;
  }

  private static tokenBytes(token: string): Uint8Array {
    return new util.TextEncoder().encodeInto(token);
  }

  private static readToken(): string {
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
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
      return util.TextDecoder.create('utf-8').decodeToString(secret as Uint8Array);
    } catch (e) {
      const err = e as BusinessError;
      // NOT_FOUND is the normal case before the first pairing.
      if (err.code !== ASSET_NOT_FOUND) {
        Log.warn('cannot read the token: ' + describe(e));
      }
      return '';
    }
  }

  private static writeToken(token: string): void {
    const attrs: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    attrs.set(asset.Tag.SECRET, PairingStore.tokenBytes(token));
    attrs.set(asset.Tag.ALIAS, PairingStore.aliasBytes());
    attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      asset.addSync(attrs);
      return;
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== ASSET_DUPLICATE) {
        throw new Error('cannot save the pairing token: ' + describe(e));
      }
    }
    // The alias already exists: replace the secret instead.
    const update: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    update.set(asset.Tag.SECRET, PairingStore.tokenBytes(token));
    try {
      asset.updateSync(PairingStore.aliasQuery(), update);
    } catch (e) {
      throw new Error('cannot replace the pairing token: ' + describe(e));
    }
  }

  private static removeToken(): void {
    try {
      asset.removeSync(PairingStore.aliasQuery());
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== ASSET_NOT_FOUND) {
        Log.warn('cannot remove the token: ' + describe(e));
      }
    }
  }
}
