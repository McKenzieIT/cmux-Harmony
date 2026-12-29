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

    it('parsesTheWebClientAddressFromTheQrCode', 0, () => {
      const token = 'demo-token-0123456789abcdef';
      const info = parsePairingText('http://192.168.1.5:9477/#v=1&t=' + token + '&n=Demo+Mac');
      expect(info === null).assertFalse();
      if (info === null) {
        return;
      }
      expect(info.host).assertEqual('192.168.1.5');
      expect(info.port).assertEqual(9477);
      expect(info.token).assertEqual(token);
      expect(info.name).assertEqual('Demo Mac');
      // A percent-encoded, non-ASCII name and an IPv6 host also round-trip.
      const v6 = parsePairingText('http://[fd00::1]:9477/#v=1&t=' + token + '&n=%E6%88%91%E7%9A%84+Mac');
      expect(v6 === null).assertFalse();
      if (v6 !== null) {
        expect(v6.host).assertEqual('fd00::1');
        expect(v6.name).assertEqual('我的 Mac');
      }
    });

    it('rejectsBrokenWebAddresses', 0, () => {
      const token = 'demo-token-0123456789abcdef';
      expect(parsePairingText('http://192.168.1.5/#v=1&t=' + token)).assertNull();
      expect(parsePairingText('http://192.168.1.5:9477/#v=2&t=' + token)).assertNull();
      expect(parsePairingText('http://192.168.1.5:9477/')).assertNull();
      expect(parsePairingText('ftp://192.168.1.5:9477/#v=1&t=' + token)).assertNull();
      expect(parsePairingText('http://192.168.1.5:9477/?t=' + token)).assertNull();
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

    it('readsTheReadOnlyFlag', 0, () => {
      const plain = parsePairingText('cmux-harmony://pair?v=1&h=192.168.1.5&p=9477&t=' + TOKEN);
      expect(plain !== null && plain.readOnly).assertFalse();
      const ro = parsePairingText('http://192.168.1.5:9477/#v=1&t=' + TOKEN + '&n=Mac&ro=1');
      expect(ro !== null).assertTrue();
      if (ro !== null) {
        expect(ro.readOnly).assertTrue();
      }
      const notOne = parsePairingText('cmux-harmony://pair?v=1&h=h&p=1&t=' + TOKEN + '&ro=0');
      expect(notOne !== null && notOne.readOnly).assertFalse();
    });
  });
}
