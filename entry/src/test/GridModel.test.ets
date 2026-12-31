import { describe, expect, it } from '@ohos/hypium';
import { ApplyResult, GridModel } from '../main/ets/core/terminal/GridModel';
import { GridSpan, RenderGrid } from '../main/ets/model/CmuxProtocol';

const COLS: number = 4;
const ROWS: number = 3;

function span(row: number, column: number, text: string): GridSpan {
  const s: GridSpan = { row: row, column: column, styleId: 0, text: text };
  return s;
}

function grid(full: boolean, epoch: string, revision: number, spans: GridSpan[], cleared: number[] = []): RenderGrid {
  const g: RenderGrid = {
    surfaceId: 'surface-1',
    columns: COLS,
    rows: ROWS,
    full: full,
    styles: [],
    rowSpans: spans,
    clearedRows: cleared,
    cursor: null,
    renderEpoch: epoch,
    renderRevision: revision,
    stateSeq: revision,
    foreground: null,
    background: null,
    activeScreen: 'primary',
    anchor: 'screen',
    historyRows: 0,
    scrollbackRows: 0,
    scrollbackSpans: []
  };
  return g;
}

function fullGrid(epoch: string, revision: number, spans: GridSpan[]): RenderGrid {
  return grid(true, epoch, revision, spans);
}

export default function gridModelTest() {
  describe('GridModel', () => {
    it('isEmptyBeforeTheFirstFrame', 0, () => {
      const m = new GridModel();
      expect(m.isEmpty()).assertTrue();
      expect(m.textForRow(0)).assertEqual('');
    });

    it('fullFrameReplacesEverything', 0, () => {
      const m = new GridModel();
      expect(m.apply(fullGrid('e1', 1, [span(0, 0, 'abc'), span(2, 1, 'z')]))).assertEqual(ApplyResult.Changed);
      expect(m.columns).assertEqual(COLS);
      expect(m.rows).assertEqual(ROWS);
      expect(m.textForRow(0)).assertEqual('abc');
      expect(m.textForRow(1)).assertEqual('');
      expect(m.textForRow(2)).assertEqual('z');
      expect(m.isEmpty()).assertFalse();
    });

    it('identicalFullFrameIsUnchanged', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'hello')]));
      expect(m.apply(fullGrid('e1', 1, [span(0, 0, 'hello')]))).assertEqual(ApplyResult.Unchanged);
    });

    it('fullFrameWithNewRevisionIsChanged', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'hello')]));
      expect(m.apply(fullGrid('e1', 2, [span(0, 0, 'world')]))).assertEqual(ApplyResult.Changed);
      expect(m.textForRow(0)).assertEqual('world');
    });

    it('unchangedIsDecidedFromTheContentNotTheRevision', 0, () => {
      // On a real cmux every capture bumps render_revision, idle terminal or not.
      const m = new GridModel();
      const base = fullGrid('e1', 1, [span(0, 0, 'idle')]);
      m.apply(base);
      expect(m.apply(fullGrid('e1', 2, [span(0, 0, 'idle')]))).assertEqual(ApplyResult.Unchanged);
      const moved = fullGrid('e1', 3, [span(0, 0, 'idle')]);
      moved.cursor = { row: 1, column: 0, visible: true };
      expect(m.apply(moved)).assertEqual(ApplyResult.Changed);
      expect(m.apply(moved)).assertEqual(ApplyResult.Unchanged);
      const themed = fullGrid('e1', 4, [span(0, 0, 'idle')]);
      themed.cursor = moved.cursor;
      themed.background = '#000000';
      expect(m.apply(themed)).assertEqual(ApplyResult.Changed);
      const restarted = fullGrid('e2', 5, [span(0, 0, 'idle')]);
      restarted.cursor = moved.cursor;
      restarted.background = '#000000';
      expect(m.apply(restarted)).assertEqual(ApplyResult.Changed);
    });

    it('deltaReplacesOnlyTheListedRows', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'aaa'), span(1, 0, 'bbb'), span(2, 0, 'ccc')]));
      expect(m.apply(grid(false, 'e1', 2, [span(1, 0, 'XY')]))).assertEqual(ApplyResult.Changed);
      expect(m.textForRow(0)).assertEqual('aaa');
      expect(m.textForRow(1)).assertEqual('XY');
      expect(m.textForRow(2)).assertEqual('ccc');
    });

    it('deltaCanClearRows', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'aaa'), span(1, 0, 'bbb')]));
      expect(m.apply(grid(false, 'e1', 2, [], [0]))).assertEqual(ApplyResult.Changed);
      expect(m.textForRow(0)).assertEqual('');
      expect(m.textForRow(1)).assertEqual('bbb');
    });

    it('deltaWithoutContentIsUnchanged', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'aaa')]));
      expect(m.apply(grid(false, 'e1', 1, []))).assertEqual(ApplyResult.Unchanged);
    });

    it('deltaFromAnotherEpochNeedsAFullFrame', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'aaa')]));
      expect(m.apply(grid(false, 'e2', 2, [span(1, 0, 'b')]))).assertEqual(ApplyResult.NeedsFull);
      expect(m.textForRow(0)).assertEqual('aaa');
    });

    it('deltaWithOtherDimensionsNeedsAFullFrame', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'aaa')]));
      const resized = grid(false, 'e1', 2, [span(1, 0, 'b')]);
      resized.columns = COLS + 10;
      expect(m.apply(resized)).assertEqual(ApplyResult.NeedsFull);
    });

    it('reshapesMustBeAskedBeforeTheFrameIsApplied', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(0, 0, 'aaa')]));
      // Same shape again: the canvas can stay.
      expect(m.reshapes(fullGrid('e1', 2, [span(0, 0, 'bbb')]))).assertFalse();
      // The Mac resized its window: the canvas has to follow.
      const resized = fullGrid('e1', 3, [span(0, 0, 'ccc')]);
      resized.columns = COLS + 10;
      expect(m.reshapes(resized)).assertTrue();
      m.apply(resized);
      // Too late now: the model already has the new shape.
      expect(m.reshapes(resized)).assertFalse();
    });

    it('outOfRangeSpansAreIgnored', 0, () => {
      const m = new GridModel();
      m.apply(fullGrid('e1', 1, [span(ROWS + 5, 0, 'nope'), span(-1, 0, 'nope'), span(1, 0, 'yes')]));
      expect(m.textForRow(1)).assertEqual('yes');
    });

    it('unknownStyleFallsBackToDefault', 0, () => {
      const m = new GridModel();
      const st = m.styleFor(42);
      expect(st.id).assertEqual(0);
      expect(st.bold).assertFalse();
      expect(st.foreground).assertNull();
    });
  });
}
