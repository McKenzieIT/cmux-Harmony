import { describe, expect, it } from '@ohos/hypium';
import { parsePairingText } from '../main/ets/core/pairing/PairingLink';

const TOKEN: string = 'abcdefghijklmnopqrstuvwxyz0123456789AB';

export default function pairingLinkTest() {
  describe('PairingLink', () => {
    it('parsesAGatewayLink', 0, () => {
      const info = parsePairingText('cmux-harmony://pair?v=1&h=192.168.1.5&p=9477&t=' + TOKEN + '&n=My+Mac');
      expect(info === null).assertFalse();
      if (info === null) {
        return;
      }
      expect(info.host).assertEqual('192.168.1.5');
      expect(info.port).assertEqual(9477);
      expect(info.token).assertEqual(TOKEN);
      expect(info.name).assertEqual('My Mac');
    });

    it('toleratesSurroundingWhitespace', 0, () => {
      expect(parsePairingText('  cmux-harmony://pair?v=1&h=h&p=1&t=' + TOKEN + ' \n') !== null).assertTrue();
    });

    it('rejectsEverythingElse', 0, () => {
      expect(parsePairingText('https://example.com/pair?v=1&h=h&p=1&t=' + TOKEN)).assertNull();
      expect(parsePairingText('cmux-harmony://pair?v=2&h=h&p=1&t=' + TOKEN)).assertNull();
      expect(parsePairingText('cmux-harmony://pair?v=1&p=1&t=' + TOKEN)).assertNull();
      expect(parsePairingText('cmux-harmony://pair?v=1&h=h&p=0&t=' + TOKEN)).assertNull();
      expect(parsePairingText('cmux-harmony://pair?v=1&h=h&p=70000&t=' + TOKEN)).assertNull();
      expect(parsePairingText('cmux-harmony://pair?v=1&h=h&p=1&t=short')).assertNull();
      expect(parsePairingText('hello')).assertNull();
      expect(parsePairingText('')).assertNull();
    });
  });
}
