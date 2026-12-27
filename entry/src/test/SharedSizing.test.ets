import { describe, expect, it } from '@ohos/hypium';
import {
  MAX_REPORT_COLUMNS,
  MAX_REPORT_ROWS,
  MIN_REPORT_COLUMNS,
  MIN_REPORT_ROWS,
  phoneGrid,
  supportsSharedSizing,
  viewportReport
} from '../main/ets/core/terminal/SharedSizing';

export default function sharedSizingTest() {
  describe('SharedSizing', () => {
    it('sizesAGridThatFillsTheView', 0, () => {
      // 390 px wide with 8 px cells is 48 columns; 640 px tall with 18 px rows is 35 rows.
      const g = phoneGrid(390, 640, 8, 18);
      expect(g.columns).assertEqual(48);
      expect(g.rows).assertEqual(35);
      const landscape = phoneGrid(844, 390, 8, 18);
      expect(landscape.columns).assertEqual(105);
      expect(landscape.rows).assertEqual(21);
    });

    it('staysInsideTheLimitsCmuxAccepts', 0, () => {
      const tiny = phoneGrid(50, 20, 20, 40);
      expect(tiny.columns).assertEqual(MIN_REPORT_COLUMNS);
      expect(tiny.rows).assertEqual(MIN_REPORT_ROWS);
      const huge = phoneGrid(100000, 100000, 4, 5);
      expect(huge.columns).assertEqual(MAX_REPORT_COLUMNS);
      expect(huge.rows).assertEqual(MAX_REPORT_ROWS);
    });

    it('neverDividesByZero', 0, () => {
      const g = phoneGrid(390, 640, 0, 0);
      expect(g.columns).assertEqual(MAX_REPORT_COLUMNS);
      expect(g.rows).assertEqual(MAX_REPORT_ROWS);
    });

    it('detectsTheCapability', 0, () => {
      expect(supportsSharedSizing(['terminal.render_grid.v1', 'terminal.shared_sizing.v1'])).assertTrue();
      expect(supportsSharedSizing(['terminal.render_grid.v1'])).assertFalse();
      expect(supportsSharedSizing([])).assertFalse();
    });

    it('buildsTheReport', 0, () => {
      const r = viewportReport('phone-abc', { columns: 48, rows: 35 }, 'cmux Harmony');
      expect(r.client_id).assertEqual('phone-abc');
      expect(r.viewport_columns).assertEqual(48);
      expect(r.viewport_rows).assertEqual(35);
      expect(r.device_kind).assertEqual('phone');
      expect(r.device_name).assertEqual('cmux Harmony');
    });
  });
}
