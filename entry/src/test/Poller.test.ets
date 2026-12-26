import { describe, expect, it } from '@ohos/hypium';
import { PeriodicPoller } from '../main/ets/core/Poller';

export default function pollerTest() {
  describe('PeriodicPoller', () => {
    it('runsOnScheduleAndStops', 0, () => {
      return new Promise<void>((resolve) => {
        let calls: number = 0;
        const poller = new PeriodicPoller((): Promise<number> => {
          calls++;
          return Promise.resolve(15);
        });
        poller.start(15);
        setTimeout(() => {
          poller.stop();
          expect(calls >= 2).assertTrue();
          const atStop: number = calls;
          setTimeout(() => {
            expect(calls).assertEqual(atStop);
            resolve();
          }, 60);
        }, 100);
      });
    });

    it('kickRunsImmediately', 0, () => {
      return new Promise<void>((resolve) => {
        let calls: number = 0;
        const poller = new PeriodicPoller((): Promise<number> => {
          calls++;
          return Promise.resolve(10000);
        });
        poller.start(10000);
        poller.kick();
        setTimeout(() => {
          poller.stop();
          expect(calls).assertEqual(1);
          resolve();
        }, 60);
      });
    });

    it('survivesAThrowingTick', 0, () => {
      return new Promise<void>((resolve) => {
        let calls: number = 0;
        const poller = new PeriodicPoller((): Promise<number> => {
          calls++;
          if (calls === 1) {
            throw new Error('boom');
          }
          return Promise.resolve(15);
        });
        poller.start(15);
        setTimeout(() => {
          poller.stop();
          expect(calls >= 2).assertTrue();
          resolve();
        }, 120);
      });
    });
  });
}
