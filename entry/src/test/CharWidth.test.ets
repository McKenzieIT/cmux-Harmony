import { describe, expect, it } from '@ohos/hypium';
import { charWidth, rangesAreSorted } from '../main/ets/core/terminal/CharWidth';

export default function charWidthTest() {
  describe('CharWidth', () => {
    it('rangeTablesAreSorted', 0, () => {
      expect(rangesAreSorted()).assertTrue();
    });

    it('asciiTakesOneCell', 0, () => {
      expect(charWidth(0x61)).assertEqual(1);
      expect(charWidth(0x20)).assertEqual(1);
      expect(charWidth(0x7E)).assertEqual(1);
    });

    it('controlCharactersAreNotDrawn', 0, () => {
      expect(charWidth(0x00)).assertEqual(0);
      expect(charWidth(0x1B)).assertEqual(0);
      expect(charWidth(0x7F)).assertEqual(0);
    });

    it('cjkTakesTwoCells', 0, () => {
      expect(charWidth(0x4E2D)).assertEqual(2);
      expect(charWidth(0x3000)).assertEqual(2);
      expect(charWidth(0xFF21)).assertEqual(2);
    });

    it('emojiTakesTwoCells', 0, () => {
      expect(charWidth(0x1F600)).assertEqual(2);
      expect(charWidth(0x2764)).assertEqual(1);
    });

    it('combiningMarksAreZeroWidth', 0, () => {
      expect(charWidth(0x0301)).assertEqual(0);
      expect(charWidth(0xFE0F)).assertEqual(0);
      expect(charWidth(0x200D)).assertEqual(0);
    });

    it('hangulJamoMedialsAttachToTheSyllable', 0, () => {
      expect(charWidth(0x1160)).assertEqual(0);
      expect(charWidth(0x11A8)).assertEqual(0);
      expect(charWidth(0xAC00)).assertEqual(2);
    });

    it('lastCodePointOfEachRangeIsCovered', 0, () => {
      // Guards against off-by-one mistakes in the range tables.
      expect(charWidth(0x115F)).assertEqual(2);
      expect(charWidth(0x1160)).assertEqual(0);
      expect(charWidth(0x303E)).assertEqual(2);
      expect(charWidth(0x303F)).assertEqual(1);
    });
  });
}
