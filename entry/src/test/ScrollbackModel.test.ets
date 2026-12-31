import { describe, expect, it } from '@ohos/hypium';
import { GridSpan, RenderGrid } from '../main/ets/model/CmuxProtocol';
import { HISTORY_FIRST_ROWS, HISTORY_MAX_ROWS, nextHistoryRows, ScrollbackModel } from '../main/ets/core/terminal/ScrollbackModel';

function span(row: number, text: string): GridSpan {
  const s: GridSpan = { row: row, column: 0, styleId: 1, text: text };
  return s;
}

/** A frame as mobile.terminal.replay returns it with max_scrollback_rows > 0: history rows 0..<scrollbackRows, then the screen's rows. */
function frame(scrollback: GridSpan[], scrollbackRows: number, screen: GridSpan[], rows: number, columns: number = 10): RenderGrid {
  const g: RenderGrid = {
    surfaceId: 's1',
    columns: columns,
    rows: rows,
    full: true,
    styles: [{ id: 1, foreground: '#ff0000', background: null, bold: false, faint: false, italic: false, underline: false, blink: false, inverse: false, invisible: false, strikethrough: false, overline: false }],
    rowSpans: screen,
    clearedRows: [],
    cursor: null,
    renderEpoch: 'e1',
    renderRevision: 1,
    stateSeq: 0,
    foreground: null,
    background: null,
    activeScreen: 'primary',
    anchor: 'screen',
    historyRows: 3321,
    scrollbackRows: scrollbackRows,
    scrollbackSpans: scrollback
  };
  return g;
}

export default function scrollbackModelTest() {
  describe('ScrollbackModel', () => {
    it('asksForALittleHistoryFirstThenTwiceAsFarUpToTheCap', 0, () => {
      expect(HISTORY_FIRST_ROWS).assertEqual(500);
      expect(HISTORY_MAX_ROWS).assertEqual(4000);
      expect(nextHistoryRows(0)).assertEqual(500);
      expect(nextHistoryRows(500)).assertEqual(1000);
      expect(nextHistoryRows(1000)).assertEqual(2000);
      expect(nextHistoryRows(2000)).assertEqual(4000);
      // At the cap there is nothing left to ask for.
      expect(nextHistoryRows(4000)).assertEqual(0);
      expect(nextHistoryRows(HISTORY_MAX_ROWS)).assertEqual(0);
    });

    it('stacksTheHistoryRowsAboveTheScreenOldestFirst', 0, () => {
      const m = new ScrollbackModel();
      expect(m.isEmpty).assertTrue();
      // History: three rows, oldest first, indexed 0..<3; the screen: two rows indexed 0..<2.
      const g = frame([span(0, 'old'), span(2, 'newer'), span(1, 'middle')], 3, [span(0, 'screen 0'), span(1, 'screen 1')], 2);
      m.attach(g);
      expect(m.isEmpty).assertFalse();
      expect(m.rowCount).assertEqual(5);
      expect(m.historyCount).assertEqual(3);
      expect(m.columnCount).assertEqual(10);
      expect(m.rowAt(0).spans[0].text).assertEqual('old');
      expect(m.rowAt(1).spans[0].text).assertEqual('middle');
      expect(m.rowAt(2).spans[0].text).assertEqual('newer');
      // The screen follows the history, in its own order.
      expect(m.rowAt(3).spans[0].text).assertEqual('screen 0');
      expect(m.rowAt(4).spans[0].text).assertEqual('screen 1');
      // Outside the picture: nothing, not a crash.
      expect(m.rowAt(5).spans.length).assertEqual(0);
      expect(m.rowAt(-1).spans.length).assertEqual(0);
      // The frame's styles are kept for drawing.
      expect(m.styleFor(1).foreground).assertEqual('#ff0000');
      expect(m.styleFor(99).id).assertEqual(0);
    });

    it('dropsSpansOutsideTheirPartAndKeepsEmptyRows', 0, () => {
      const m = new ScrollbackModel();
      // A history span past scrollback_rows and a screen span past rows have no place.
      const g = frame([span(0, 'h'), span(5, 'lost')], 2, [span(0, 's0'), span(3, 'lost too')], 2);
      m.attach(g);
      expect(m.rowCount).assertEqual(4);
      expect(m.rowAt(1).spans.length).assertEqual(0);
      expect(m.rowAt(2).spans[0].text).assertEqual('s0');
      expect(m.rowAt(3).spans.length).assertEqual(0);
    });

    it('fitsOnlyTheGridThatIsOnScreen', 0, () => {
      const m = new ScrollbackModel();
      const g = frame([span(0, 'h')], 1, [span(0, 's')], 2, 10);
      expect(m.fits(g, 10, 2)).assertTrue();
      // Another width (the terminal was re-laid out) or another height does not fit.
      expect(m.fits(g, 20, 2)).assertFalse();
      expect(m.fits(g, 10, 3)).assertFalse();
      // Nor does a delta, whose rows are not the whole screen.
      const delta: RenderGrid = frame([], 0, [span(0, 's')], 2, 10);
      delta.full = false;
      expect(m.fits(delta, 10, 2)).assertFalse();
    });

    it('clearsBackToNothing', 0, () => {
      const m = new ScrollbackModel();
      m.attach(frame([span(0, 'h')], 1, [span(0, 's')], 1));
      expect(m.rowCount).assertEqual(2);
      m.clear();
      expect(m.isEmpty).assertTrue();
      expect(m.rowCount).assertEqual(0);
      expect(m.historyCount).assertEqual(0);
      expect(m.columnCount).assertEqual(0);
    });
  });
}
