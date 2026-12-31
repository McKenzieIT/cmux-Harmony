import { GridSpan, GridStyle, RenderGrid } from '../../model/CmuxProtocol';

/** How far back a history fetch reaches, in rows; the next fetch doubles it, up to the cap. */
export const HISTORY_FIRST_ROWS: number = 500;
/** The most history one terminal keeps for scrolling, like the official app's default depth. */
export const HISTORY_MAX_ROWS: number = 4000;

/** One row of a frame, wherever it came from: the screen's row_spans or the history's scrollback_spans. */
export interface HistoryRow {
  spans: GridSpan[];
}

/**
 * The frozen picture a history fetch returned: the rows above the screen,
 * oldest first, then the screen itself. While the user is reading back, the
 * live frames that keep arriving are not applied to it, so the text under
 * their finger does not move; the first screen row is remembered so "back to
 * the bottom" knows where the live part starts again. Pure logic, no kit
 * imports, so it is unit-tested; proto.js mirrors it (ScrollbackModel).
 */
export class ScrollbackModel {
  /** History rows then screen rows; empty until a history fetch arrives. */
  private rows: HistoryRow[] = [];
  private columns: number = 0;
  private styles: GridStyle[] = [];
  /** Index in rows of the first screen row (= the number of history rows). */
  private screenAt: number = 0;

  get isEmpty(): boolean {
    return this.rows.length === 0;
  }

  get columnCount(): number {
    return this.columns;
  }

  get rowCount(): number {
    return this.rows.length;
  }

  /** How many history rows the picture holds above the screen. */
  get historyCount(): number {
    return this.screenAt;
  }

  get styleList(): GridStyle[] {
    return this.styles;
  }

  rowAt(index: number): HistoryRow {
    if (index < 0 || index >= this.rows.length) {
      return { spans: [] };
    }
    return this.rows[index];
  }

  /**
   * Whether this history frame is usable for the grid already on screen: the
   * same terminal, the same width, and the same number of screen rows, so
   * its rows can take the place of the live ones without a re-layout.
   */
  fits(grid: RenderGrid, liveColumns: number, liveRows: number): boolean {
    return grid.columns === liveColumns && grid.rows === liveRows && grid.full;
  }

  /** Takes a history frame (anchor "screen" with max_scrollback_rows) as the picture to show. */
  attach(grid: RenderGrid): void {
    const rows: HistoryRow[] = [];
    const byRow: Array<GridSpan[] | null> = [];
    for (let i = 0; i < grid.scrollbackRows; i++) {
      byRow.push(null);
    }
    for (let i = 0; i < grid.rows; i++) {
      byRow.push(null);
    }
    // scrollback_spans are indexed 0..<scrollback_rows, oldest first; row_spans are the screen's own rows.
    for (const s of grid.scrollbackSpans) {
      if (s.row >= 0 && s.row < grid.scrollbackRows) {
        this.put(byRow, s.row, s);
      }
    }
    for (const s of grid.rowSpans) {
      if (s.row >= 0 && s.row < grid.rows) {
        this.put(byRow, s.row + grid.scrollbackRows, s);
      }
    }
    for (const list of byRow) {
      rows.push({ spans: list ?? [] });
    }
    this.rows = rows;
    this.columns = grid.columns;
    this.styles = grid.styles;
    this.screenAt = grid.scrollbackRows;
  }

  private put(byRow: Array<GridSpan[] | null>, row: number, s: GridSpan): void {
    let list = byRow[row];
    if (list === null) {
      list = [];
      byRow[row] = list;
    }
    list.push(s);
  }

  /** Lets the picture go: the live grid is on screen again. */
  clear(): void {
    this.rows = [];
    this.columns = 0;
    this.styles = [];
    this.screenAt = 0;
  }

  /** The style with the given id, or the default style when unknown. */
  styleFor(id: number): GridStyle {
    for (const s of this.styles) {
      if (s.id === id) {
        return s;
      }
    }
    return DEFAULT_STYLE;
  }
}

/**
 * How many history rows to ask for next: the first depth, then double, up to
 * the cap. 0 once the cap was reached, so the caller knows not to fetch again.
 */
export function nextHistoryRows(current: number): number {
  if (current <= 0) {
    return HISTORY_FIRST_ROWS;
  }
  if (current >= HISTORY_MAX_ROWS) {
    return 0;
  }
  return Math.min(HISTORY_MAX_ROWS, current * 2);
}

const DEFAULT_STYLE: GridStyle = {
  id: 0,
  foreground: null,
  background: null,
  bold: false,
  faint: false,
  italic: false,
  underline: false,
  blink: false,
  inverse: false,
  invisible: false,
  strikethrough: false,
  overline: false
};
