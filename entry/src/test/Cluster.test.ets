import { describe, expect, it } from '@ohos/hypium';
import { layoutSpan, spanWidth } from '../main/ets/core/terminal/Cluster';

export default function clusterTest() {
  describe('Cluster', () => {
    it('placesEachCharacterOnConsecutiveColumns', 0, () => {
      const clusters = layoutSpan('ab', 3);
      expect(clusters.length).assertEqual(2);
      expect(clusters[0].column).assertEqual(3);
      expect(clusters[0].text).assertEqual('a');
      expect(clusters[1].column).assertEqual(4);
    });

    it('wideCharactersTakeTwoColumns', 0, () => {
      const clusters = layoutSpan('中文', 0);
      expect(clusters.length).assertEqual(2);
      expect(clusters[0].width).assertEqual(2);
      expect(clusters[1].column).assertEqual(2);
      expect(spanWidth('中文')).assertEqual(4);
      expect(spanWidth('a中')).assertEqual(3);
    });

    it('combiningMarksAttachToTheBase', 0, () => {
      const clusters = layoutSpan('e\u0301x', 0);
      expect(clusters.length).assertEqual(2);
      expect(clusters[0].text).assertEqual('e\u0301');
      expect(clusters[0].width).assertEqual(1);
      expect(clusters[1].column).assertEqual(1);
    });

    it('zeroWidthJoinerKeepsASequenceTogether', 0, () => {
      const family: string = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}';
      const clusters = layoutSpan(family, 5);
      expect(clusters.length).assertEqual(1);
      expect(clusters[0].text).assertEqual(family);
      expect(clusters[0].column).assertEqual(5);
      expect(clusters[0].width).assertEqual(2);
    });

    it('leadingCombiningMarksAreDropped', 0, () => {
      const clusters = layoutSpan('\u0301a', 0);
      expect(clusters.length).assertEqual(1);
      expect(clusters[0].text).assertEqual('a');
      expect(clusters[0].column).assertEqual(0);
    });

    it('emptyTextYieldsNothing', 0, () => {
      expect(layoutSpan('', 7).length).assertEqual(0);
      expect(spanWidth('')).assertEqual(0);
    });
  });
}
