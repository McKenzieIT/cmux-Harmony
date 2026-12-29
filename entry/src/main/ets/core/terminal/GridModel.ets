import { GridCursor, GridSpan, GridStyle, RenderGrid } from '../../model/CmuxProtocol';

export enum ApplyResult {
  /** The frame carried nothing new. */
  Unchanged = 0,
  /** The visible grid changed. */
  Changed = 1,
  /** A delta arrived that cannot be placed; the caller must request a full frame. */
  NeedsFull = 2
}

/**
 * The phone-side copy of one terminal's rendered grid. Full frames replace
 * everything; deltas replace the rows they list. The model holds no UI state,
 * so it is plain ArkTS and unit-testable.
 */
export class GridModel {
  columns: number = 0;
  rows: number = 0;
  styles: GridStyle[] = [];
  cursor: GridCursor | null = null;
  foreground: string | null = null;
  background: string | null = null;
  activeScreen: string = 'primary';
  renderEpoch: string = '';
  renderRevision: number = -1;
  stateSeq: number = 0;
  historyRows: number = 0;
  scrollbackRows: number = 0;
  /** Wall-clock time of the last frame that changed anything. */
  lastChangedAt: number = 0;
  /** What the current frame shows; an equal signature means the screen has not moved. */
  private signature: string = '';

  private rowSpans: Array<GridSpan[] | null> = [];
  private styleCache: Map<number, GridStyle> = new Map<number, GridStyle>();

  /** True before the first frame arrives. */
  isEmpty(): boolean {
    return this.rows === 0;
  }

  /**
   * Whether applying this frame changes the grid's dimensions, so the canvas
   * has to be laid out again. Ask before apply(): afterwards the model already
   * has the frame's dimensions and the answer is always false.
   */
  reshapes(grid: RenderGrid): boolean {
    return grid.columns !== this.columns || grid.rows !== this.rows;
  }

  spansForRow(row: number): GridSpan[] {
    if (row < 0 || row >= this.rowSpans.length) {
      return [];
    }
    return this.rowSpans[row] ?? [];
  }

  /** Returns the style with the given id, or the default style when unknown. */
  styleFor(id: number): GridStyle {
    const cached = this.styleCache.get(id);
    if (cached !== undefined) {
      return cached;
    }
    for (const s of this.styles) {
      if (s.id === id) {
        this.styleCache.set(id, s);
        return s;
      }
    }
    return DEFAULT_STYLE;
  }

  /** Plain text of a row, handy for previews and tests. */
  textForRow(row: number): string {
    const spans = this.spansForRow(row);
    if (spans.length === 0) {
      return '';
    }
    let out = '';
    for (const s of spans) {
      out += s.text;
    }
    return out;
  }

  apply(grid: RenderGrid): ApplyResult {
    const epochChanged = this.renderEpoch !== '' && grid.renderEpoch !== '' && grid.renderEpoch !== this.renderEpoch;
    if (!grid.full) {
      if (epochChanged || grid.columns !== this.columns || grid.rows !== this.rows) {
        // A delta we cannot anchor: dimensions moved or cmux restarted while a
        // frame was in flight. Ask for a full frame instead of guessing.
        return ApplyResult.NeedsFull;
      }
      return this.applyDelta(grid);
    }
    return this.applyFull(grid);
  }

  private applyFull(grid: RenderGrid): ApplyResult {
    const signature = frameSignature(grid);
    const unchanged = !this.isEmpty() && this.renderEpoch === grid.renderEpoch && signature === this.signature;
    if (unchanged) {
      return ApplyResult.Unchanged;
    }
    this.signature = signature;
    this.columns = grid.columns;
    this.rows = grid.rows;
    this.styles = grid.styles;
    this.styleCache.clear();
    this.cursor = grid.cursor;
    this.foreground = grid.foreground;
    this.background = grid.background;
    this.activeScreen = grid.activeScreen;
    this.renderEpoch = grid.renderEpoch;
    this.renderRevision = grid.renderRevision;
    this.stateSeq = grid.stateSeq;
    this.historyRows = grid.historyRows;
    this.scrollbackRows = grid.scrollbackRows;
    this.rowSpans = [];
    for (let i = 0; i < grid.rows; i++) {
      this.rowSpans.push(null);
    }
    this.place(grid.rowSpans);
    for (const row of grid.clearedRows) {
      if (row >= 0 && row < this.rows) {
        this.rowSpans[row] = null;
      }
    }
    this.lastChangedAt = Date.now();
    return ApplyResult.Changed;
  }

  private applyDelta(grid: RenderGrid): ApplyResult {
    const hasContent = grid.rowSpans.length > 0 || grid.clearedRows.length > 0;
    this.cursor = grid.cursor;
    this.stateSeq = grid.stateSeq;
    if (!hasContent) {
      return ApplyResult.Unchanged;
    }
    if (grid.styles.length > 0) {
      this.styles = grid.styles;
      this.styleCache.clear();
    }
    if (grid.foreground !== null) {
      this.foreground = grid.foreground;
    }
    if (grid.background !== null) {
      this.background = grid.background;
    }
    this.place(grid.rowSpans);
    for (const row of grid.clearedRows) {
      if (row >= 0 && row < this.rows) {
        this.rowSpans[row] = null;
      }
    }
    this.renderRevision = grid.renderRevision;
    this.historyRows = grid.historyRows;
    this.scrollbackRows = grid.scrollbackRows;
    this.lastChangedAt = Date.now();
    return ApplyResult.Changed;
  }

  /** Groups spans by row and replaces each touched row wholesale. */
  private place(spans: GridSpan[]): void {
    if (spans.length === 0) {
      return;
    }
    const byRow: Map<number, GridSpan[]> = new Map<number, GridSpan[]>();
    for (const s of spans) {
      if (s.row < 0 || s.row >= this.rows) {
        continue;
      }
      let list: GridSpan[] | undefined = byRow.get(s.row);
      if (list === undefined) {
        list = [];
        byRow.set(s.row, list);
      }
      list.push(s);
    }
    byRow.forEach((list: GridSpan[], row: number) => {
      this.rowSpans[row] = list;
    });
  }
}

/**
 * Everything a full frame shows, as one string. On the local socket
 * render_revision counts captures, not changes: two fetches of an idle
 * terminal answer 1 and then 2 (seen on a real cmux), so "unchanged" has
 * to be decided from the content.
 */
function frameSignature(g: RenderGrid): string {
  const parts: string[] = [
    g.columns.toString(), g.rows.toString(), g.activeScreen, g.foreground ?? '', g.background ?? '',
    g.clearedRows.join(',')
  ];
  const c = g.cursor;
  parts.push(c === null ? '-' : c.row.toString() + ':' + c.column.toString() + ':' + (c.visible ? '1' : '0'));
  for (const s of g.styles) {
    parts.push(s.id.toString() + ':' + (s.foreground ?? '') + ':' + (s.background ?? '') + ':' + styleFlags(s).toString());
  }
  for (const s of g.rowSpans) {
    parts.push(s.row.toString() + ':' + s.column.toString() + ':' + s.styleId.toString() + ':' + s.text);
  }
  return parts.join('\u0001');
}

function styleFlags(s: GridStyle): number {
  let flags = 0;
  if (s.bold) { flags |= 1; }
  if (s.faint) { flags |= 2; }
  if (s.italic) { flags |= 4; }
  if (s.underline) { flags |= 8; }
  if (s.blink) { flags |= 16; }
  if (s.inverse) { flags |= 32; }
  if (s.invisible) { flags |= 64; }
  if (s.strikethrough) { flags |= 128; }
  if (s.overline) { flags |= 256; }
  return flags;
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
