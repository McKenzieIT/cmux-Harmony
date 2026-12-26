import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0xC7A7;
const TAG: string = 'cmux-harmony';

/**
 * Thin wrapper over hilog so call sites stay one-liners. Messages are public
 * because they never contain the pairing token.
 */
export class Log {
  static debug(message: string): void {
    hilog.debug(DOMAIN, TAG, '%{public}s', message);
  }

  static info(message: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', message);
  }

  static warn(message: string): void {
    hilog.warn(DOMAIN, TAG, '%{public}s', message);
  }

  static error(message: string): void {
    hilog.error(DOMAIN, TAG, '%{public}s', message);
  }
}
