import { display, MeasureOptions } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { PeriodicPoller } from '../core/Poller';
import { ApplyResult, GridModel } from '../core/terminal/GridModel';
import { HISTORY_MAX_ROWS, nextHistoryRows, ScrollbackModel } from '../core/terminal/ScrollbackModel';
import { encodeKey, isModifier, KeyDef, KeyLayoutEntry, KeyModifier, keyName, ModifierState, resolveLayout, shownKeys } from '../core/terminal/KeyBar';
import { PlacedCluster, layoutSpan } from '../core/terminal/Cluster';
import { DEFAULT_FIT, DEFAULT_FONT } from '../core/terminal/DisplayStore';
import { PhoneGrid, ViewportReport, phoneGrid, supportsSharedSizing, viewportReport } from '../core/terminal/SharedSizing';
import { GridStyle, Workspace, WorkspaceSurface, WorkspaceTerminal, decodeReplay } from '../model/CmuxProtocol';
import { badgeCount, unreadWorkspaceCount } from '../model/WorkspaceSections';
import { RES } from '../common/Res';
import { AppStore, describeError } from '../store/AppStore';
import { TodoSurfaceView } from '../component/TodoSurfaceView';

/** Pixel size of one terminal cell, in vp. */
interface CellSize {
  width: number;
  height: number;
}

const FALLBACK_BG: string = '#1E1E1E';
const FALLBACK_FG: string = '#D4D4D4';
const FONT_FAMILY: string = 'monospace';
const MIN_FONT: number = 8;
const MAX_FONT: number = 30;
/** Terminal cells are about twice as tall as they are wide. */
const CELL_ASPECT: number = 2.1;
/** Below this cell width the text is too small to read on a phone. */
const MIN_FIT_CELL: number = 5;
/** Space between the grid and the screen edges, so the first and last column are not clipped. */
const EDGE_PAD: number = 6;
/**
 * Cap on the cached span layouts. Most spans repeat frame after frame and
 * only a few lines change per poll, so the cache pays for itself; when a
 * busy terminal has grown it past the cap, it is cheapest to start over.
 */
const LAYOUT_CACHE_MAX: number = 8192;

/**
 * The terminal page. It polls mobile.terminal.replay for the open surface and
 * paints the returned character grid on a Canvas: every grapheme cluster is
 * drawn at its own cell column, so alignment never depends on the font.
 */
@ComponentV2
export struct TerminalView {
  private store: AppStore = AppStore.instance;
  /** The stack this page was pushed on; the title bar's back button pops it. */
  @Param stack: NavPathStack = new NavPathStack();
  private model: GridModel = new GridModel();
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  /**
   * Physical pixels per vp of the display. The canvas draws and measures in
   * vp, but the size in its `font` is physical px, so fonts are scaled by it.
   */
  private density: number = 1;
  private anchorScreen: boolean = false;
  private unchanged: number = 0;
  private pinchScale: number = 1;
  /** Layouts (grapheme clusters per cell column) of spans seen before, by column+text. */
  private layoutCache: Map<string, PlacedCluster[]> = new Map();
  /** The font string the canvas is currently set to; setting it again is not free. */
  private currentFont: string = '';
  /** Result of measuring "M", kept per font size and density (see fixedCells). */
  private measuredAt: number = -1;
  private measuredDensity: number = -1;
  private measuredM: number = 0;
  private scroller: Scroller = new Scroller();
  private hudTimer: number = -1;
  private poller: PeriodicPoller = new PeriodicPoller((): Promise<number> => this.poll());
  private kick: () => void = (): void => {
    this.poller.kick();
  };

  @Local draft: string = '';
  @Local cellW: number = 8;
  @Local cellH: number = 17;
  /**
   * The picture's size: the grid's width by all its rows (history included).
   * The canvas is this large and the scroll view scrolls through it; only the
   * rows in view are ever drawn (see draw), however far back the picture goes.
   */
  @Local canvasW: number = 1;
  @Local canvasH: number = 1;
  /** Size of the terminal view; 0 until the Scroll has been laid out. */
  @Local viewW: number = 0;
  @Local viewH: number = 0;
  @Local status: string = '';
  @Local loading: boolean = true;
  /** The font-size HUD shown while pinching, with a reset button (like the official app). */
  @Local fontHud: boolean = false;
  /** The terminal menu (every terminal, new terminal, view as text), as a bottom sheet. */
  @Local pickerOpen: boolean = false;
  /** "View as text": the terminal as selectable text, read from the Mac on demand. */
  @Local textOpen: boolean = false;
  @Local textLoading: boolean = false;
  @Local terminalText: string = '';
  /** The key bar's settings sheet: which keys show, in what order. */
  @Local keysOpen: boolean = false;
  /** The latest frame was the alternate screen: a full-screen app is running (Claude Code, codex…). */
  @Local onAltScreen: boolean = false;
  /**
   * Looking back through the history: the frozen picture of the rows above
   * the screen and the screen itself, fetched with max_scrollback_rows. While
   * it is shown the live polls are held, so the text under the finger does
   * not move; it is let go when the user is back at the bottom. Never on the
   * alternate screen, which has no scrollback (a scroll there is wheel input
   * for the TUI, not history).
   */
  private history: ScrollbackModel = new ScrollbackModel();
  /** How many history rows the current picture holds (the next fetch asks for more). */
  private historyRows: number = 0;
  /** Shown while a history fetch is in flight, and while the frozen picture is on screen. */
  @Local historyLoading: boolean = false;
  @Local inHistory: boolean = false;
  /** Whether the picture's end (the live screen's last row) is in view; the way back shows when it is not. */
  @Local historyAtEnd: boolean = true;
  /** Scroll events right after the picture changed are the view settling, not the user: ignored until then. */
  private historySettleUntil: number = 0;
  /** Whether the view was on the top edge at the last scroll event, so reaching it is a transition. */
  private historyAtTop: boolean = false;
  private historyEndShown: boolean = false;
  /** The sticky modifiers (⌃ ⌥ ⌘ ⇧); armed and sticky states light their key. */
  private modifiers: ModifierState = new ModifierState();
  /** The armed modifier as the bar sees it: '' none, else 'id' armed, 'id*' sticky. */
  @Local modifierShown: string = '';
  /** Identifies this device's size reports to cmux. */
  private clientId: string = 'harmony-' + Math.floor(Math.random() * 0xFFFFFFFF).toString(16) +
    '-' + Date.now().toString(16);

  aboutToAppear(): void {
    try {
      this.density = display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      this.density = 1;
    }
    this.anchorScreen = this.store.screenAnchor;
    this.store.addTerminalKicker(this.kick);
    this.poller.start(500);
    this.poller.kick();
  }

  aboutToDisappear(): void {
    this.poller.stop();
    this.store.removeTerminalKicker(this.kick);
    if (this.hudTimer !== -1) {
      clearTimeout(this.hudTimer);
      this.hudTimer = -1;
    }
  }

  private surfaceId(): string {
    return this.store.openedSurfaceId;
  }

  /** True when the terminal is being laid out at this screen's size. */
  private phoneWidthActive(): boolean {
    const host = this.store.host;
    // Phone-width reports a viewport, which re-lays the terminal out on the Mac.
    return !this.store.readOnly && this.store.phoneWidth && host !== null && supportsSharedSizing(host.capabilities);
  }

  /**
   * The report sent with every replay in phone-width mode: a grid that fills
   * the view at the current font. The grid is drawn at that same font (see
   * relayout), so the canvas comes out exactly the view's size.
   */
  private viewportReport(): ViewportReport | null {
    if (!this.phoneWidthActive()) {
      return null;
    }
    const cells: CellSize = this.fixedCells();
    const grid: PhoneGrid = phoneGrid(this.gridWidth(), this.viewH, cells.width, cells.height);
    return viewportReport(this.clientId, grid, 'cmux Harmony');
  }

  /** Width the grid may fill: the view minus the padding on both sides. */
  private gridWidth(): number {
    return Math.max(100, this.viewW - 2 * EDGE_PAD);
  }

  /** The canvas font for a size given in vp (see density). */
  private font(px: number, bold: boolean, italic: boolean): string {
    let prefix = '';
    if (italic) {
      prefix += 'italic ';
    }
    if (bold) {
      prefix += 'bold ';
    }
    const physical = Math.round(px * this.density * 10) / 10;
    return `${prefix}${physical}px ${FONT_FAMILY}`;
  }

  /** Pixel size of one terminal cell, in vp, at the user's chosen font size. */
  private fixedCells(): CellSize {
    const size: CellSize = {
      width: Math.max(4, Math.ceil(this.measureM() / this.density)),
      height: Math.round(this.store.fontSize * 1.35)
    };
    return size;
  }

  /**
   * Advance of "M" at the current font, in physical px. Measured through the
   * UI context rather than the canvas: the canvas does not exist until its
   * size is known, and its context measures nothing before that. Kept per
   * font size and density: phone-width mode asks for it on every poll.
   */
  private measureM(): number {
    if (this.measuredAt === this.store.fontSize && this.measuredDensity === this.density) {
      return this.measuredM;
    }
    let width = 0;
    try {
      const options: MeasureOptions = {
        textContent: 'M',
        fontSize: '' + this.store.fontSize + 'vp',
        fontFamily: FONT_FAMILY
      };
      width = this.getUIContext().getMeasureUtils().measureText(options);
    } catch (e) {
      // Estimated below instead.
    }
    if (width <= 0) {
      width = this.store.fontSize * 0.6 * this.density;
    }
    this.measuredAt = this.store.fontSize;
    this.measuredDensity = this.density;
    this.measuredM = width;
    return width;
  }

  /** One poll: fetch the grid, apply it, repaint, and report the next delay. */
  private async poll(): Promise<number> {
    if (this.showingMacSurface()) {
      // A Mac surface is on screen instead of the terminal: nothing to fetch.
      // When it is gone from the list, the terminal comes back on its own.
      if (this.currentMacSurface() === null) {
        this.store.openedMacSurfaceId = '';
      } else {
        this.loading = false;
        this.status = '';
        return 1000;
      }
    }
    const surfaceId = this.surfaceId();
    if (surfaceId === '') {
      this.status = RES.string('terminal_no_surface');
      this.loading = false;
      return 1000;
    }
    if (!this.store.ready) {
      this.status = RES.string('terminal_offline');
      this.loading = false;
      return 1000;
    }
    if (this.viewW === 0 || this.viewH === 0) {
      // Not laid out yet. A size report or a layout for a guessed size would
      // only have to be undone (and cmux would reflow the terminal for it).
      // The size arrives within a frame or two.
      return 150;
    }
    if (!this.history.isEmpty) {
      if (!this.loading) {
        // Looking back through the history: the live polls wait, so the frozen
        // picture stays still under the finger. A pending re-layout (font size,
        // fit mode) drops the picture instead and fetches afresh below.
        return 1000;
      }
      this.history.clear();
      this.historyRows = 0;
      this.inHistory = false;
    }
    const started = Date.now();
    const res = await this.store.apiRef.replay(surfaceId, this.anchorScreen, this.viewportReport());
    if (!res.ok) {
      this.status = describeError(res);
      this.loading = false;
      return 2000;
    }
    const grid = decodeReplay(res.result);
    if (grid === null) {
      // cmux answers ok with no render_grid while a terminal has no live
      // surface yet (a workspace being restored): keep what is drawn and ask again.
      this.status = RES.string('terminal_not_ready');
      this.loading = false;
      return 1500;
    }
    // Ask before apply(): afterwards the model already has the frame's shape.
    const reshaped = this.model.reshapes(grid);
    const result = this.model.apply(grid);
    this.onAltScreen = this.model.activeScreen === 'alternate';
    let delay = 600;
    if (result === ApplyResult.Changed) {
      this.unchanged = 0;
      delay = 350;
    } else {
      // Nothing new: ease off, but never slower than ~2.5 s so input still feels live.
      this.unchanged++;
      delay = this.unchanged < 4 ? 700 : (this.unchanged < 12 ? 1500 : 2500);
    }
    const wasLoading = this.loading;
    this.loading = false;
    // The first frame, or a grid that changed shape (the Mac resized its
    // window, or phone-width mode was switched): lay the canvas out again.
    if (wasLoading || reshaped) {
      // A terminal too wide for the screen starts at a readable fixed size.
      // This only decides the starting mode: "适应宽度" stays a manual choice.
      if (wasLoading && !this.phoneWidthActive() && this.store.fitWidth &&
        Math.floor(this.gridWidth() / grid.columns) < MIN_FIT_CELL) {
        this.store.fitWidth = false;
        if (!this.store.fitHintShown) {
          this.store.fitHintShown = true;
          this.store.showToast(RES.string('terminal_too_wide', grid.columns));
        }
      }
      this.relayout();
    } else {
      this.draw();
    }
    this.status = '';
    return Math.max(50, delay - (Date.now() - started));
  }

  // ---------------------------------------------------------------------------
  // Layout and painting
  // ---------------------------------------------------------------------------

  private fontPx(): number {
    // In phone-width mode the grid is drawn at the chosen font size; in
    // fit-width mode the cells (and so the text) are sized by the view.
    if (this.phoneWidthActive()) {
      return Math.max(4, this.store.fontSize);
    }
    return Math.max(4, Math.round(this.store.fitWidth ? this.cellH * 0.72 : this.store.fontSize));
  }

  private relayout(): void {
    const m = this.model;
    if (m.columns <= 0 || m.rows <= 0) {
      return;
    }
    // Judged on the layout still on screen: once the canvas has its new size,
    // the same scroll offset may no longer show the end of the terminal.
    const stick = this.showsEnd(this.viewH);
    let cw = 8;
    let ch = 17;
    if (this.phoneWidthActive()) {
      // The grid was sized for this screen at this font: draw it at that font
      // so it fills the view exactly, whatever the fit-width switch says.
      const cells: CellSize = this.fixedCells();
      cw = cells.width;
      ch = cells.height;
    } else if (this.store.fitWidth) {
      cw = Math.max(2, Math.floor(this.gridWidth() / m.columns));
      ch = Math.max(5, Math.round(cw * CELL_ASPECT));
    } else {
      const cells: CellSize = this.fixedCells();
      cw = cells.width;
      ch = cells.height;
    }
    this.cellW = cw;
    this.cellH = ch;
    this.canvasW = cw * m.columns;
    // While looking back, the canvas also holds the history rows above the screen.
    this.canvasH = ch * (this.history.isEmpty ? m.rows : this.history.rowCount);
    this.draw();
    // The picture taking its size lands the view at the top for a moment (the page
    // opening, a switch to a taller terminal, a zoom): that is not the user
    // reaching it, so nothing is fetched for a moment.
    this.historySettleUntil = Date.now() + 400;
    if (stick) {
      this.scrollToEnd();
    }
  }

  // ---------------------------------------------------------------------------
  // Looking back through the history
  // ---------------------------------------------------------------------------

  /**
   * Fetches the rows above the screen and freezes them with the screen as the
   * picture to show (anchor "screen" with max_scrollback_rows: a pure read,
   * the Mac's own view is untouched). The first fetch reaches back a little,
   * each further one twice as far, up to the cap; the picture takes the live
   * grid's place with the screen where it was, so the rows under the finger
   * do not jump. Reaching the top of the picture asks for the next fetch.
   */
  private async fetchHistory(): Promise<void> {
    if (this.historyLoading || this.onAltScreen || this.model.isEmpty() || !this.store.ready) {
      return;
    }
    if (Date.now() < this.historySettleUntil) {
      // Right after the picture changed the view settles, possibly at the top
      // edge (a grid shorter than the view): that is not the user reaching it.
      return;
    }
    const rows = nextHistoryRows(this.historyRows);
    if (rows === 0) {
      // The cap was reached: say so once, then stay quiet until the picture is let go.
      if (!this.historyEndShown) {
        this.historyEndShown = true;
        this.store.showToast(RES.string('terminal_history_end'));
      }
      return;
    }
    const surfaceId = this.surfaceId();
    if (surfaceId === '') {
      return;
    }
    this.historyLoading = true;
    try {
      // The same size report as the live polls, so in phone-width mode the
      // history comes laid out at this screen's width too.
      const res = await this.store.apiRef.replay(surfaceId, this.anchorScreen, this.viewportReport(), rows);
      if (!res.ok) {
        this.store.showToast(describeError(res));
        return;
      }
      const grid = decodeReplay(res.result);
      if (grid === null || !this.history.fits(grid, this.model.columns, this.model.rows)) {
        // Not the terminal as it is on screen (it was re-laid out meanwhile): nothing to show.
        return;
      }
      if (grid.scrollbackRows === 0) {
        // The terminal has no history: do not ask again for this one.
        this.historyRows = HISTORY_MAX_ROWS;
        this.store.showToast(RES.string('terminal_history_end'));
        return;
      }
      // Fewer rows than asked for means the whole history is in hand.
      const complete = grid.scrollbackRows < rows;
      const before = this.history.historyCount;
      let keepAt = 0;
      try {
        keepAt = this.scroller.currentOffset().yOffset;
      } catch (e) {
        keepAt = 0;
      }
      this.history.attach(grid);
      this.historyRows = complete ? HISTORY_MAX_ROWS : rows;
      this.historyEndShown = false;
      this.inHistory = true;
      this.historyAtEnd = false;
      this.canvasH = this.cellH * this.history.rowCount;
      // No rows yet: the view has not moved to where the screen is in the
      // larger picture. But the canvas grew, and its new rows hold whatever the
      // canvas had there: fill them with the background, and let the scroll
      // callbacks draw the rows once the view is where it should be.
      this.draw(0, true);
      // The screen's first row was at `before` rows from the top of the picture
      // and is now at historyCount: move the view by the difference so it stays put.
      const grown = (this.history.historyCount - before) * this.cellH;
      const target = keepAt + grown;
      this.historySettleUntil = Date.now() + 1100;
      // The canvas takes its new size only on a later frame (drawing the picture
      // takes the UI thread first): scrolling before that is clamped to the old
      // content, which would land the view on the oldest history instead of
      // the screen. So keep scrolling until the view is where it should be.
      this.scrollToOffsetSoon(target, 8);
      setTimeout((): void => {
        if (!this.history.isEmpty) {
          this.historyAtEnd = this.showsEnd(this.viewH);
        }
      }, 1050);
    } finally {
      this.historyLoading = false;
    }
  }

  /** Scrolls to an offset the canvas may not have room for yet, trying again until it does. */
  private scrollToOffsetSoon(target: number, tries: number): void {
    setTimeout((): void => {
      try {
        this.scroller.scrollTo({ xOffset: 0, yOffset: target });
        const at = this.scroller.currentOffset().yOffset;
        // The picture's end may be nearer than the target (a screen that was
        // not at the bottom of a view taller than it): the view stops there.
        const goal = Math.min(target, Math.max(0, this.canvasH - this.viewH));
        if (Math.abs(at - goal) > 1 && tries > 0) {
          this.scrollToOffsetSoon(target, tries - 1);
        }
        // Only the rows in view are drawn, and a scroll callback reports the
        // offset from before its frame moved: once the view has settled, draw
        // for where it really is, or the band it stops on stays as it was.
        setTimeout((): void => {
          this.draw();
        }, 30);
      } catch (e) {
        // The page is gone; nothing to scroll.
      }
    }, 80);
  }

  /** Lets the frozen picture go: the live grid is on screen again and catches up at once. */
  private leaveHistory(): void {
    if (this.history.isEmpty) {
      return;
    }
    this.history.clear();
    this.historyRows = 0;
    this.historyEndShown = false;
    this.inHistory = false;
    this.historyAtEnd = true;
    this.relayout();
    this.scrollToEnd();
    this.historySettleUntil = Date.now() + 400;
    this.poller.kick();
  }

  /**
   * What the scroll view reports while the picture is shown. Scrolling down
   * back to the end of the screen lets the picture go, as on the official app;
   * the rows that arrive with the picture and while it settles are not the user.
   */
  private onHistoryScroll(deltaY: number): void {
    // The canvas follows the scroll view: what is in view changed. The offset
    // read here is the one before this frame moved, so draw for after it.
    this.draw(deltaY);
    if (Date.now() < this.historySettleUntil) {
      return;
    }
    let at = 0;
    try {
      at = this.scroller.currentOffset().yOffset;
    } catch (e) {
      return;
    }
    // The top edge of scrollable content (a grid shorter than the view has none):
    // arriving there continues into the history, whether the screen's or the picture's.
    // During the callback the offset is still the one before this frame moved
    // (and the frame that lands on the edge is the last one reported), so judge
    // where the frame lands: at the top edge, or about to hit it.
    const landing = at + deltaY;
    const atTop = (at <= 1 || landing <= 1) && this.canvasH > this.viewH + this.cellH;
    if (atTop && !this.historyAtTop) {
      this.historyAtTop = true;
      this.fetchHistory();
      return;
    }
    this.historyAtTop = atTop;
    if (this.history.isEmpty) {
      return;
    }
    const atEnd = this.showsEnd(this.viewH);
    this.historyAtEnd = atEnd;
    if (atEnd && deltaY > 0) {
      this.leaveHistory();
    }
  }

  /**
   * True when the end of the terminal is on screen in a view of the given
   * height (or nothing is laid out yet). The height is passed in because the
   * question is usually asked right after the view changed, and the answer
   * must describe the view as it was before.
   */
  private showsEnd(viewH: number): boolean {
    try {
      const offset = this.scroller.currentOffset();
      return this.canvasH - offset.yOffset <= viewH + this.cellH;
    } catch (e) {
      return true;
    }
  }

  /** Keeps the end of the terminal in view after the canvas changed size. */
  private scrollToEnd(): void {
    try {
      this.scroller.scrollEdge(Edge.Bottom);
    } catch (e) {
      return;
    }
    // The canvas may still be taking its new size; repeat once it has.
    setTimeout((): void => {
      try {
        this.scroller.scrollEdge(Edge.Bottom);
      } catch (e) {
        // The page is gone; nothing to scroll.
      }
    }, 80);
  }

  private fontFor(style: GridStyle, px: number): string {
    return this.font(px, style.bold, style.italic);
  }

  /**
   * Clusters of a span, from the cache when the span was drawn before.
   * layoutSpan is a pure function of column and text, so a hit is exact; on a
   * mostly static grid each poll then re-lays out only the lines that moved.
   */
  private clustersFor(text: string, column: number): PlacedCluster[] {
    const key = column.toString() + '\u0002' + text;
    const hit = this.layoutCache.get(key);
    if (hit !== undefined) {
      return hit;
    }
    const clusters = layoutSpan(text, column);
    if (this.layoutCache.size >= LAYOUT_CACHE_MAX) {
      this.layoutCache.clear();
    }
    this.layoutCache.set(key, clusters);
    return clusters;
  }

  private draw(movedBy: number = 0, resized: boolean = false): void {
    const ctx = this.ctx;
    const m = this.model;
    // While looking back, the rows come from the frozen picture (history above
    // the screen, the screen below) instead of the live grid; colours and
    // cursor still belong to the live model, which is the same terminal.
    const h = this.history.isEmpty ? null : this.history;
    const columns = h === null ? m.columns : h.columnCount;
    const rowCount = h === null ? m.rows : h.rowCount;
    const cw = this.cellW;
    const ch = this.cellH;
    const bg = m.background ?? FALLBACK_BG;
    const fgDefault = m.foreground ?? FALLBACK_FG;
    const px = this.fontPx();

    // Right after the canvas was given another size, before the view has moved
    // to where the picture's screen now is: no row is in view yet, so nothing
    // is drawn but the background over the whole canvas. The rows it gained
    // hold whatever the canvas had there before; the scroll callbacks draw the
    // rows once the view is where it should be.
    if (resized) {
      ctx.fillStyle = bg;
      ctx.clearRect(0, 0, this.canvasW, this.canvasH);
      ctx.fillRect(0, 0, this.canvasW, this.canvasH);
      return;
    }

    // The canvas is the whole picture, but only the rows the scroll view has in
    // view are drawn: a picture of thousands of rows costs one screen of work
    // however far back it reaches. The rows outside stay as they were last drawn.
    let scrollY = 0;
    try {
      // movedBy is this frame's scroll: the callback runs before the offset updates.
      scrollY = this.scroller.currentOffset().yOffset + movedBy;
    } catch (e) {
      // Not bound to a scroll view yet: nothing is in view.
      return;
    }
    const viewW = this.viewW;
    const viewH = this.viewH;
    if (columns <= 0 || rowCount <= 0 || viewW <= 0 || viewH <= 0) {
      ctx.clearRect(0, 0, this.canvasW, this.canvasH);
      return;
    }
    ctx.textBaseline = 'middle';
    ctx.textAlign = 'start';
    ctx.globalAlpha = 1;
    this.currentFont = '';

    // The rows in view, one more at each edge so a half row never shows a gap.
    const first = Math.max(0, Math.floor(scrollY / ch) - 1);
    const last = Math.min(rowCount, Math.ceil((scrollY + viewH) / ch) + 1);
    // Only that band is cleared and refilled; the rest of the canvas keeps its pixels.
    ctx.fillStyle = bg;
    ctx.clearRect(0, first * ch, this.canvasW, (last - first) * ch);
    ctx.fillRect(0, first * ch, this.canvasW, (last - first) * ch);
    for (let row = first; row < last; row++) {
      const spans = h === null ? m.spansForRow(row) : h.rowAt(row).spans;
      if (spans.length === 0) {
        continue;
      }
      const top = row * ch;
      const mid = top + ch / 2;
      for (const span of spans) {
        if (span.text.length === 0) {
          continue;
        }
        const clusters = this.clustersFor(span.text, span.column);
        if (clusters.length === 0) {
          continue;
        }
        let endCol = span.column;
        for (const c of clusters) {
          endCol = Math.max(endCol, c.column + c.width);
        }
        const x0 = span.column * cw;
        const wSpan = (endCol - span.column) * cw;

        const style = h === null ? m.styleFor(span.styleId) : h.styleFor(span.styleId);
        let fg = style.foreground ?? fgDefault;
        let bgSpan = style.background ?? bg;
        if (style.inverse) {
          const swap = fg;
          fg = bgSpan;
          bgSpan = swap;
        }
        if (bgSpan !== bg) {
          ctx.fillStyle = bgSpan;
          ctx.fillRect(x0, top, wSpan, ch);
        }
        if (!style.invisible) {
          const f = this.fontFor(style, px);
          if (f !== this.currentFont) {
            ctx.font = f;
            this.currentFont = f;
          }
          ctx.fillStyle = fg;
          ctx.globalAlpha = style.faint ? 0.55 : 1;
          this.drawClusters(clusters, cw, mid);
          ctx.globalAlpha = 1;
        }
        if (style.underline || style.strikethrough) {
          ctx.strokeStyle = fg;
          ctx.lineWidth = 1;
          ctx.beginPath();
          if (style.underline) {
            ctx.moveTo(x0, top + ch - 1);
            ctx.lineTo(x0 + wSpan, top + ch - 1);
          }
          if (style.strikethrough) {
            ctx.moveTo(x0, mid);
            ctx.lineTo(x0 + wSpan, mid);
          }
          ctx.stroke();
        }
      }
    }

    const cur = m.cursor;
    if (cur !== null && cur.visible) {
      // In the picture the screen starts below the history rows.
      const screenAt = h === null ? 0 : h.historyCount;
      ctx.fillStyle = fgDefault;
      ctx.globalAlpha = 0.45;
      ctx.fillRect(cur.column * cw, (screenAt + cur.row) * ch, cw, ch);
      ctx.globalAlpha = 1;
    }
  }

  private drawClusters(clusters: PlacedCluster[], cw: number, y: number): void {
    const ctx = this.ctx;
    for (const c of clusters) {
      // maxWidth squeezes wide glyphs into their cells instead of letting them drift.
      ctx.fillText(c.text, c.column * cw, y, c.width * cw);
    }
  }

  // ---------------------------------------------------------------------------
  // Input
  // ---------------------------------------------------------------------------

  private async send(submit: boolean): Promise<void> {
    const text = this.draft;
    if (text.length === 0) {
      return;
    }
    this.draft = '';
    this.leaveHistory();
    // A single character takes the armed modifier along, as a key would:
    // Alt+b is ESC b, ⌘a goes to the start of the line. Longer text is a
    // paste and spends the modifier untouched.
    if (text.length === 1 && this.modifiers.current !== KeyModifier.None) {
      const key = encodeKey(this.modifiers.current, text);
      this.modifiers.consume();
      this.refreshModifier();
      if (key !== '') {
        await this.sendKey(key);
        return;
      }
    } else if (this.modifiers.current !== KeyModifier.None) {
      this.modifiers.consume();
      this.refreshModifier();
    }
    const ok = await this.store.sendText(this.surfaceId(), text, submit);
    if (ok) {
      this.poller.kick();
    }
  }

  /** A key on the bar: a modifier is armed rather than sent, anything else goes out with it. */
  private async tapKey(k: KeyDef): Promise<void> {
    if (isModifier(k.id)) {
      this.modifiers.tap(k.id, Date.now());
      this.refreshModifier();
      return;
    }
    const mod = this.modifiers.current;
    if (mod !== KeyModifier.None) {
      const encoded = encodeKey(mod, k.seq);
      this.modifiers.consume();
      this.refreshModifier();
      // The combination has no encoding: the plain key goes instead.
      await this.sendKey(encoded === '' ? k.seq : encoded);
      return;
    }
    await this.sendKey(k.seq);
  }

  /** Lets the bar show which modifier is armed, and whether it is sticky. */
  private refreshModifier(): void {
    const mod = this.modifiers.current;
    this.modifierShown = mod === KeyModifier.None ? '' : (this.modifiers.isSticky() ? mod + '*' : mod);
  }

  /** A modifier key: highlighted while armed, more so while sticky. */
  @Builder
  modifierKey(k: KeyDef) {
    Button(k.label)
      .fontSize(15)
      .height(34)
      .width(44)
      .padding(0)
      .fontColor(this.modifierColor(k.id))
      .backgroundColor(this.modifierOn(k.id) ? $r('app.color.accent') : $r('app.color.background'))
      .borderWidth(this.modifierOn(k.id) ? 0 : 1)
      .borderColor($r('app.color.border'))
      .onClick(() => {
        this.tapKey(k);
      })
  }

  private modifierOn(id: string): boolean {
    return this.modifierShown === id || this.modifierShown === id + '*';
  }

  private modifierColor(id: string): Resource {
    if (this.modifierShown === id + '*') {
      return $r('app.color.on_accent');
    }
    if (this.modifierShown === id) {
      return $r('app.color.on_accent');
    }
    return $r('app.color.text_primary');
  }

  /** The paste key: the clipboard's text goes into the terminal, without a return. */
  @Builder
  pasteKey() {
    Button($r('app.string.terminal_clip_paste'))
      .fontSize(13)
      .height(34)
      .fontColor($r('app.color.text_primary'))
      .backgroundColor($r('app.color.background'))
      .onClick(() => {
        this.pasteClipboard();
      })
  }

  /**
   * The key bar's settings: every key on its own row with a switch and arrows
   * to move it, and a way back to the default bar. Changes apply at once and
   * are kept for the next launch.
   */
  @Builder
  keysOverlay() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.keysOpen = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.terminal_keys_title'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .textAlign(TextAlign.Center)
        Text($r('app.string.terminal_keys_hint'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        Scroll() {
          Column({ space: 4 }) {
            ForEach(this.store.keyLayout, (e: KeyLayoutEntry) => {
              Row({ space: 8 }) {
                Text(RES.string(keyName(e.id)))
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Button('‹')
                  .fontSize(18)
                  .height(32)
                  .width(36)
                  .padding(0)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.background'))
                  .onClick(() => {
                    this.store.moveKey(e.id, -1);
                  })
                Button('›')
                  .fontSize(18)
                  .height(32)
                  .width(36)
                  .padding(0)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.background'))
                  .onClick(() => {
                    this.store.moveKey(e.id, 1);
                  })
                Toggle({ type: ToggleType.Switch, isOn: e.shown })
                  .selectedColor($r('app.color.accent'))
                  .hitTestBehavior(HitTestMode.None)
              }
              .width('100%')
              .height(48)
              .onClick(() => {
                // The whole row is the tap target, the switch lets taps through.
                this.store.setKeyShown(e.id, !e.shown);
              })
            }, (e: KeyLayoutEntry): string => e.id + ':' + (e.shown ? '1' : '0') + ':' + this.store.keyLayout.indexOf(e).toString())
          }
          .width('100%')
        }
        .width('100%')
        .height('55%')
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Auto)
        Button($r('app.string.terminal_keys_reset'), { type: ButtonType.Capsule })
          .height(38)
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.background'))
          .onClick(() => {
            this.store.resetKeyLayout();
          })
        Button($r('app.string.home_cancel'), { type: ButtonType.Capsule })
          .height(40)
          .fontSize(14)
          .fontColor($r('app.color.on_accent'))
          .backgroundColor($r('app.color.accent'))
          .onClick(() => {
            this.keysOpen = false;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 18, bottom: 20 })
      .backgroundColor($r('app.color.surface'))
      .borderRadius({ topLeft: 16, topRight: 16 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  private async sendKey(seq: string): Promise<void> {
    // Anything sent to the terminal brings the live screen back, so the result is seen.
    this.leaveHistory();
    const ok = await this.store.sendKey(this.surfaceId(), seq);
    if (ok) {
      this.poller.kick();
    }
  }

  /** Sends the clipboard text into the terminal as a paste, without a return key. */
  private async pasteClipboard(): Promise<void> {
    let text = '';
    try {
      // With nothing on the pasteboard getPrimaryText() answers undefined rather
      // than "" (the native side logs "Get GetPrimaryText failed"), so the value
      // is checked for being a string, not only for being empty.
      const primary = pasteboard.getSystemPasteboard().getDataSync().getPrimaryText();
      text = typeof primary === 'string' ? primary : '';
    } catch (e) {
      text = '';
    }
    if (text === '') {
      this.store.showToast(RES.string('terminal_clip_empty'));
      return;
    }
    const ok = await this.store.sendText(this.surfaceId(), text, false);
    if (ok) {
      this.poller.kick();
    }
  }

  /** Shows the font HUD and lets it fade out, like the official client's zoom readout. */
  private showFontHud(): void {
    this.fontHud = true;
    if (this.hudTimer !== -1) {
      clearTimeout(this.hudTimer);
    }
    this.hudTimer = setTimeout((): void => {
      this.fontHud = false;
      this.hudTimer = -1;
    }, 1600);
  }

  /** Back to the display the app ships with. */
  private resetFont(): void {
    this.store.fontSize = DEFAULT_FONT;
    this.store.fitWidth = DEFAULT_FIT;
    this.store.persistDisplay();
    if (this.phoneWidthActive()) {
      this.loading = true;
      this.poller.kick();
    } else {
      this.relayout();
    }
    this.showFontHud();
  }

  private stepFont(delta: number): void {
    if (this.phoneWidthActive()) {
      // The grid is re-laid out for the new size, so the terminal stays exactly
      // as wide as the screen: fewer columns for a bigger font.
      this.store.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, this.store.fontSize + delta));
      this.store.persistDisplay();
      this.loading = true;
      this.poller.kick();
      this.showFontHud();
      return;
    }
    if (this.store.fitWidth) {
      // Leaving fit mode starts from the size that was on screen.
      this.store.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, this.fontPx()));
    }
    this.store.fitWidth = false;
    this.store.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, this.store.fontSize + delta));
    this.store.persistDisplay();
    this.relayout();
    this.showFontHud();
  }

  /** Switches phone-width mode; the next replay carries or drops the size report. */
  private setPhoneWidth(on: boolean): void {
    this.store.phoneWidth = on;
    this.store.persistDisplay();
    if (on && !this.phoneWidthActive()) {
      this.store.showToast(RES.string('terminal_phone_width_unsupported'));
    }
    this.loading = true;
    this.poller.kick();
  }

  private currentWorkspace(): Workspace | null {
    for (const ws of this.store.workspaces) {
      if (ws.id === this.store.openedWorkspaceId) {
        return ws;
      }
    }
    return null;
  }

  /**
   * The name a terminal goes by in the menu. The official app shows the title
   * the Mac sends and nothing else, so an untitled one is just "Terminal"
   * rather than a fragment of its id.
   */
  private terminalLabel(t: WorkspaceTerminal): string {
    return t.title !== '' ? t.title : RES.string('terminal_untitled');
  }

  /** Splits the workspace's focused terminal and opens the new one. */
  private async newTerminal(): Promise<void> {
    const ws = this.currentWorkspace();
    if (ws === null) {
      return;
    }
    const surfaceId = await this.store.splitTerminal(ws.id);
    if (surfaceId !== '') {
      this.switchSurface(surfaceId);
    }
  }

  private async openTextSheet(): Promise<void> {
    const surfaceId = this.store.openedSurfaceId;
    if (surfaceId === '') {
      return;
    }
    this.terminalText = '';
    this.textLoading = true;
    this.textOpen = true;
    this.terminalText = await this.store.readSurfaceText(surfaceId);
    this.textLoading = false;
  }

  private copyAllText(): void {
    if (this.terminalText === '') {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.terminalText);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.store.showToast(RES.string('terminal_text_copied'));
    } catch (e) {
      this.store.showToast(RES.string('terminal_text_copy_failed'));
    }
  }

  /** One row of the terminal menu: the name, and a tick when it is the terminal on screen. */
  @Builder
  pickerRow(label: ResourceStr, current: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row() {
        Text(label)
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (current) {
          Text('✓')
            .fontSize(16)
            .fontColor($r('app.color.accent'))
        }
      }
      .width('100%')
      .padding({ left: 4, right: 8 })
    }
    .height(48)
    .width('100%')
    .borderRadius(12)
    .backgroundColor($r('app.color.background'))
    .onClick(() => {
      action();
    })
  }

  /**
   * The terminal menu, shaped like the official app's picker: the terminals
   * with the current one ticked, then "New Terminal" (a split of the
   * workspace's focused terminal) and "View as Text".
   */
  @Builder
  pickerOverlay() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.pickerOpen = false;
        })
      Column({ space: 8 }) {
        Text($r('app.string.terminal_switch'))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        ForEach(this.pickerTerminals(), (t: WorkspaceTerminal) => {
          this.pickerRow(this.terminalLabel(t), !this.showingMacSurface() && t.surfaceId === this.store.openedSurfaceId, (): void => {
            this.pickerOpen = false;
            this.store.openedMacSurfaceId = '';
            this.switchSurface(t.surfaceId);
          })
        }, (t: WorkspaceTerminal): string => t.surfaceId + '|' + t.title + '|' + (t.surfaceId === this.store.openedSurfaceId))
        if (this.pickerMacSurfaces().length > 0) {
          // Surfaces the phone cannot draw (the official app's "Mac Surfaces",
          // shown as rows when the Mac does not stream browsers): picking one
          // shows its card, with a way to have the Mac bring it forward.
          Text($r('app.string.terminal_mac_surfaces'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .margin({ top: 6 })
          ForEach(this.pickerMacSurfaces(), (s: WorkspaceSurface) => {
            this.pickerRow(this.surfaceKindLabel(s.kind) + ' · ' + s.title, s.surfaceId === this.store.openedMacSurfaceId, (): void => {
              this.pickerOpen = false;
              this.store.openedMacSurfaceId = s.surfaceId;
            })
          }, (s: WorkspaceSurface): string => s.surfaceId + '|' + s.title + '|' + (s.surfaceId === this.store.openedMacSurfaceId))
        }
        if (!this.store.readOnly) {
          this.pickerRow($r('app.string.terminal_new'), false, (): void => {
            this.pickerOpen = false;
            this.newTerminal();
          })
        }
        this.pickerRow($r('app.string.terminal_view_text'), false, (): void => {
          this.pickerOpen = false;
          this.openTextSheet();
        })
        if (!this.store.readOnly) {
          this.pickerRow($r('app.string.terminal_keys_settings'), false, (): void => {
            this.pickerOpen = false;
            this.keysOpen = true;
          })
        }
        this.pickerRow($r('app.string.home_cancel'), false, (): void => {
          this.pickerOpen = false;
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 18, bottom: 20 })
      .backgroundColor($r('app.color.surface'))
      .borderRadius({ topLeft: 16, topRight: 16 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  private pickerTerminals(): WorkspaceTerminal[] {
    const ws = this.currentWorkspace();
    return ws === null ? [] : ws.terminals;
  }

  /** True while a surface the phone cannot draw (a browser pane, …) stands in for the terminal. */
  private showingMacSurface(): boolean {
    return this.store.openedMacSurfaceId !== '';
  }

  /** True while a todo surface stands in for the terminal: it draws as its checklist. */
  private showingTodoSurface(): boolean {
    const s = this.currentMacSurface();
    return s !== null && s.kind === 'todo' && s.todo !== null;
  }

  private pickerMacSurfaces(): WorkspaceSurface[] {
    const ws = this.currentWorkspace();
    return ws === null ? [] : ws.macSurfaces;
  }

  private currentMacSurface(): WorkspaceSurface | null {
    for (const s of this.pickerMacSurfaces()) {
      if (s.surfaceId === this.store.openedMacSurfaceId) {
        return s;
      }
    }
    return null;
  }

  /** What a Mac surface is called on the phone; kinds the Mac may add fall back to "Mac surface". */
  private surfaceKindLabel(kind: string): string {
    switch (kind) {
      case 'browser':
      case 'extensionBrowser':
        return RES.string('terminal_surface_browser');
      case 'markdown':
        return RES.string('terminal_surface_markdown');
      case 'filePreview':
        return RES.string('terminal_surface_file');
      case 'todo':
        return RES.string('terminal_surface_todo');
      case 'agentSession':
        return RES.string('terminal_surface_agent');
      default:
        return RES.string('terminal_surface_other');
    }
  }

  /** "Open on Mac": the Mac selects the workspace and focuses the surface there. */
  private async openOnMac(s: WorkspaceSurface): Promise<void> {
    const ws = this.currentWorkspace();
    if (ws === null) {
      return;
    }
    if (await this.store.focusSurface(ws.id, s.surfaceId)) {
      this.store.showToast(RES.string('terminal_opened_on_mac'));
    }
  }

  /**
   * The card for a Mac surface the phone cannot draw: what it is, and a way
   * to have the Mac show it — the official app's fallback card.
   */
  @Builder
  macSurfaceCard() {
    // On the terminal's dark ground, so in the terminal's own colours: the
    // theme's text colours are dark in light mode and vanish here.
    Column({ space: 12 }) {
      Text(this.surfaceKindLabel(this.currentMacSurface()?.kind ?? ''))
        .fontSize(13)
        .fontColor(FALLBACK_FG)
        .opacity(0.65)
      Text(this.currentMacSurface()?.title ?? '')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(FALLBACK_FG)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
      Text(RES.string('terminal_surface_hint', this.surfaceKindLabel(this.currentMacSurface()?.kind ?? '')))
        .fontSize(13)
        .fontColor(FALLBACK_FG)
        .opacity(0.65)
        .textAlign(TextAlign.Center)
      Row({ space: 10 }) {
        Button($r('app.string.terminal_back_to_terminal'), { type: ButtonType.Capsule })
          .height(38)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.surface'))
          .onClick(() => {
            this.store.openedMacSurfaceId = '';
          })
        if (this.store.canFocusSurface) {
          Button($r('app.string.terminal_open_on_mac'), { type: ButtonType.Capsule })
            .height(38)
            .fontSize(14)
            .fontColor($r('app.color.on_accent'))
            .backgroundColor($r('app.color.accent'))
            .onClick(() => {
              const s = this.currentMacSurface();
              if (s !== null) {
                this.openOnMac(s);
              }
            })
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(FALLBACK_BG)
  }

  /** The terminal as plain text, selectable with a long press; "Copy All" takes the whole screen. */
  @Builder
  textOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.textOpen = false;
        })
      Column({ space: 12 }) {
        Text($r('app.string.terminal_text_title'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .textAlign(TextAlign.Center)
        if (this.textLoading) {
          Column({ space: 8 }) {
            LoadingProgress().width(28).height(28)
            Text($r('app.string.terminal_loading'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
          }
          .layoutWeight(1)
        } else if (this.terminalText === '') {
          Text($r('app.string.terminal_text_empty'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
        } else {
          Scroll() {
            Text(this.terminalText)
              .fontSize(12)
              .fontFamily(FONT_FAMILY)
              .fontColor($r('app.color.text_primary'))
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .scrollable(ScrollDirection.Vertical)
          .scrollBar(BarState.Auto)
          .backgroundColor($r('app.color.background'))
          .borderRadius(12)
        }
        Row({ space: 10 }) {
          Button($r('app.string.terminal_text_copy_all'), { type: ButtonType.Capsule })
            .height(40)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.background'))
            .layoutWeight(1)
            .enabled(this.terminalText !== '')
            .onClick(() => {
              this.copyAllText();
            })
          Button($r('app.string.terminal_text_done'), { type: ButtonType.Capsule })
            .height(40)
            .fontSize(14)
            .fontColor($r('app.color.on_accent'))
            .backgroundColor($r('app.color.accent'))
            .layoutWeight(1)
            .onClick(() => {
              this.textOpen = false;
            })
        }
        .width('100%')
      }
      .width('92%')
      .height('80%')
      .padding(16)
      .backgroundColor($r('app.color.surface'))
      .borderRadius(16)
    }
    .width('100%')
    .height('100%')
  }

  private switchSurface(surfaceId: string): void {
    if (surfaceId === this.store.openedSurfaceId) {
      return;
    }
    this.store.openedSurfaceId = surfaceId;
    this.store.rememberSurface(this.store.openedWorkspaceId, surfaceId);
    this.model = new GridModel();
    this.history.clear();
    this.historyRows = 0;
    this.inHistory = false;
    this.onAltScreen = false;
    // The old terminal's layouts will never be asked for again.
    this.layoutCache.clear();
    this.loading = true;
    this.poller.kick();
  }

  /**
   * The notice the official app shows while a full-screen app owns the
   * terminal (Claude Code, codex…: the alternate screen): its size mirrors the
   * Mac's exactly and scrolling is less smooth, with the way out for each app.
   */
  private showAltNotice(): void {
    this.getUIContext().showAlertDialog({
      title: RES.string('terminal_alt_title'),
      message: RES.string('terminal_alt_explanation'),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: RES.string('terminal_alt_ok'),
        action: () => {
        }
      },
      secondaryButton: {
        value: RES.string('terminal_alt_dismiss'),
        action: () => {
          this.store.altNoticeDismissed = true;
          this.store.persistDisplay();
        }
      }
    });
  }

  /** The key bar and the input row; shown unless the pairing is read-only. */
  @Builder
  inputBars() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(shownKeys(this.store.keyLayout), (k: KeyDef) => {
          if (k.id === 'paste') {
            this.pasteKey()
          } else if (isModifier(k.id)) {
            this.modifierKey(k)
          } else {
            Button(k.label)
              .fontSize(13)
              .height(34)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.background'))
              .onClick(() => {
                this.tapKey(k);
              })
          }
        }, (k: KeyDef): string => k.id)
      }
      .padding({ left: 8, right: 8, top: 6, bottom: 6 })
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .backgroundColor($r('app.color.surface'))

    Row({ space: 8 }) {
      TextInput({ text: this.draft!!, placeholder: $r('app.string.terminal_input_hint') })
        .layoutWeight(1)
        .height(40)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.background'))
        .borderRadius(8)
        .enterKeyType(EnterKeyType.Send)
        .onSubmit(() => {
          this.send(true);
        })
      Button($r('app.string.terminal_send'), { type: ButtonType.Capsule })
        .height(40)
        .fontSize(13)
        .onClick(() => {
          this.send(true);
        })
      Button($r('app.string.terminal_paste'), { type: ButtonType.Capsule })
        .height(40)
        .fontSize(13)
        .fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.background'))
        .onClick(() => {
          this.send(false);
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor($r('app.color.surface'))
  }

  /**
   * The title bar, drawn here rather than by the system so the back button
   * can fold in the count of other unread workspaces ("‹ 3"), as the official
   * app's WorkspaceBackButton does. The badge is a small mono circle: the
   * theme's text colour on the page colour, so it reads on either.
   */
  @Builder
  titleBar() {
    Row({ space: 6 }) {
      Row({ space: 4 }) {
        Text('‹')
          .fontSize(28)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        if (this.otherUnread() > 0) {
          Text(badgeCount(this.otherUnread()))
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.background'))
            .backgroundColor($r('app.color.text_primary'))
            .borderRadius(9)
            .height(18)
            .constraintSize({ minWidth: 18 })
            .padding({ left: 5, right: 5 })
            .textAlign(TextAlign.Center)
        }
      }
      .height(40)
      .padding({ left: 8, right: 8 })
      .alignItems(VerticalAlign.Center)
      .accessibilityText(this.otherUnread() > 0
        ? RES.string('terminal_back_unread', this.otherUnread()) : RES.string('terminal_back'))
      .onClick(() => {
        this.navigateBack();
      })
      Text(this.store.openedTitle)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 4, right: 16, top: 4, bottom: 4 })
    .backgroundColor($r('app.color.surface'))
    .alignItems(VerticalAlign.Center)
  }

  /** Workspaces other than the open one with unread activity. */
  private otherUnread(): number {
    return unreadWorkspaceCount(this.store.workspaces, this.store.openedWorkspaceId);
  }

  /** What the back button and the system back do, in the same order. */
  private navigateBack(): void {
    if (this.keysOpen) {
      this.keysOpen = false;
      return;
    }
    if (this.showingMacSurface()) {
      this.store.openedMacSurfaceId = '';
      return;
    }
    this.stack.pop();
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          this.titleBar()
          // Wraps onto a second line on a narrow phone instead of cutting the last switch off.
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            Button($r('app.string.terminal_switch'))
              .fontSize(12)
              .height(32)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.background'))
              .margin({ right: 8 })
              .onClick(() => {
                // Always on, like the official app's picker: it also holds
                // "New Terminal" and "View as Text" for a one-terminal workspace.
                this.pickerOpen = true;
              })
            if (this.onAltScreen && !this.store.altNoticeDismissed && !this.showingMacSurface()) {
              // A full-screen app owns the terminal: the official app's orange notice.
              Button('⚠')
                .fontSize(16)
                .height(32)
                .width(36)
                .padding(0)
                .fontColor($r('app.color.status_warn'))
                .backgroundColor(Color.Transparent)
                .margin({ right: 4 })
                .accessibilityText($r('app.string.terminal_alt_button'))
                .onClick(() => {
                  this.showAltNotice();
                })
            }
            if (!this.onAltScreen && !this.showingMacSurface() && !this.inHistory) {
              // Looking back through the history is a read, so a read-only pairing has it too;
              // the alternate screen has no scrollback.
              Button('↑')
                .fontSize(15)
                .height(32)
                .width(36)
                .padding(0)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.background'))
                .margin({ right: 8 })
                .accessibilityText($r('app.string.terminal_history'))
                .onClick(() => {
                  this.fetchHistory();
                })
            }
            if (!this.store.readOnly) {
              // The whole label is the tap target; the switch itself lets taps through.
              Row({ space: 4 }) {
                Text($r('app.string.terminal_phone_width'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                Toggle({ type: ToggleType.Switch, isOn: this.store.phoneWidth })
                  .selectedColor($r('app.color.accent'))
                  .hitTestBehavior(HitTestMode.None)
                  .onChange((on: boolean) => {
                    if (on !== this.store.phoneWidth) {
                      this.setPhoneWidth(on);
                    }
                  })
              }
              .alignItems(VerticalAlign.Center)
              .margin({ right: 8 })
              .onClick(() => {
                this.setPhoneWidth(!this.store.phoneWidth);
              })
            }
            Button('A−')
              .fontSize(14)
              .height(32)
              .width(44)
              .padding({ left: 6, right: 6 })
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.background'))
              .margin({ right: 8 })
              .onClick(() => {
                this.stepFont(-1);
              })
            Button('A+')
              .fontSize(14)
              .height(32)
              .width(44)
              .padding({ left: 6, right: 6 })
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.background'))
              .margin({ right: 8 })
              .onClick(() => {
                this.stepFont(1);
              })
            Row({ space: 4 }) {
              Text($r('app.string.terminal_fit_width'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
              Toggle({ type: ToggleType.Switch, isOn: this.store.fitWidth })
                .selectedColor($r('app.color.accent'))
                .hitTestBehavior(HitTestMode.None)
                .onChange((on: boolean) => {
                  // Fires when the switch follows a programmatic change; the Row handles taps.
                  if (on !== this.store.fitWidth) {
                    this.store.fitWidth = on;
                    this.store.persistDisplay();
                    this.relayout();
                  }
                })
            }
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.store.fitWidth = !this.store.fitWidth;
              this.store.persistDisplay();
              this.relayout();
            })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
  
        Stack({ alignContent: Alignment.Center }) {
          if (this.showingMacSurface()) {
            if (this.showingTodoSurface()) {
              // A todo surface is the checklist it carries, not a fallback card.
              TodoSurfaceView()
            } else {
              this.macSurfaceCard()
            }
          } else {
            Scroll(this.scroller) {
                // The canvas is the whole picture, as it always was: a canvas is what
                // a real phone's scroll view lets overflow, so a grid wider than the
                // view scrolls sideways. Only the rows in view are drawn to it (see
                // draw), so a picture of thousands of rows costs one screen of work.
                // Created once its size is known (1x1 is only the placeholder).
                if (this.canvasW > 1) {
                  Canvas(this.ctx)
                    .width(this.canvasW)
                    .height(this.canvasH)
                    .onReady(() => {
                      this.draw();
                    })
                }
              }
              .width('100%')
              .height('100%')
              .scrollable(ScrollDirection.FREE)
              .scrollBar(BarState.Auto)
              .padding({ left: EDGE_PAD, right: EDGE_PAD })
              // Reaching the top of the screen continues into its history. A grid
              // shorter than the view has no top to reach: the toolbar button is its way in.
              .onReachStart((): void => {
                if (this.canvasH > this.viewH + this.cellH) {
                  this.fetchHistory();
                }
              })
              .onDidScroll((_xOffset: number, yOffset: number) => {
                this.onHistoryScroll(yOffset);
              })
              .onScrollStop(() => {
                // A scroll callback reports the offset from before its frame
                // moved, so the band drawn for the last frame is one frame
                // behind: draw once more for where the view has stopped.
                this.draw();
              })
              .onAreaChange((oldValue: Area, newValue: Area) => {
                const w = Number(newValue.width);
                const h = Number(newValue.height);
                // Judged on the scroll offset and the height still on record: once
                // the view is shorter, the same offset no longer shows the end.
                const heightChanged = h > 0 && h !== this.viewH;
                const stick = heightChanged && this.showsEnd(this.viewH);
                const widthChanged = w > 0 && w !== this.viewW;
                if (w > 0) {
                  this.viewW = w;
                }
                if (h > 0) {
                  this.viewH = h;
                }
                if (stick) {
                  // The soft keyboard opened or closed: keep the end of the terminal in view.
                  this.scrollToEnd();
                }
                if (widthChanged && this.store.fitWidth) {
                  this.relayout();
                } else if ((widthChanged || heightChanged) && this.phoneWidthActive() && !this.model.isEmpty()) {
                  // The view changed shape, so the reported grid should follow it.
                  this.loading = true;
                  this.poller.kick();
                }
                // The canvas follows the scroll view: what is in view changed.
                this.draw();
              })
              .gesture(
                PinchGesture({ fingers: 2, distance: 1 })
                  .onActionStart(() => {
                    this.pinchScale = 1;
                  })
                  .onActionUpdate((event: GestureEvent) => {
                    this.onPinch(event.scale);
                  })
              )
              if (this.loading) {
                Column({ space: 8 }) {
                  LoadingProgress().width(28).height(28)
                  Text($r('app.string.terminal_loading'))
                    .fontSize(13)
                    .fontColor(FALLBACK_FG)
                }
            } else if (this.status !== '') {
              Text(this.status)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.surface'))
                .borderRadius(6)
                .padding(8)
                .maxLines(3)
          }
          }
          if (this.inHistory && !this.historyAtEnd) {
            // Looking back: the way back to the live screen.
            Column() {
              Button($r('app.string.terminal_back_to_bottom'), { type: ButtonType.Capsule })
                .height(34)
                .fontSize(13)
                .fontColor($r('app.color.on_accent'))
                .backgroundColor($r('app.color.accent'))
                .shadow({ radius: 8, color: $r('app.color.scrim'), offsetY: 2 })
                .onClick(() => {
                  this.leaveHistory();
                })
            }
            .width('100%')
            .height('100%')
            .padding({ right: 16, bottom: 16 })
            .justifyContent(FlexAlign.End)
            .alignItems(HorizontalAlign.End)
            // Only the button takes touches; the terminal behind it stays scrollable.
            .hitTestBehavior(HitTestMode.Transparent)
          }
          if (this.historyLoading) {
            Text($r('app.string.terminal_history_loading'))
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.surface'))
              .borderRadius(6)
              .padding(8)
          }
          if (this.fontHud) {
              // A centered readout while zooming, with a way back to the default.
              // Separate from the loading/status overlay: phone-width zoom goes
              // through a loading round, and the HUD should survive it.
              Column({ space: 8 }) {
                Text(RES.string('terminal_font_hud', this.store.fontSize))
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.surface'))
                  .borderRadius(8)
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                Button($r('app.string.terminal_font_reset'), { type: ButtonType.Capsule })
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.surface'))
                  .onClick(() => {
                    this.resetFont();
                  })
              }
            }
          }
          .width('100%')
          .layoutWeight(1)
          .backgroundColor(FALLBACK_BG)
  
          if (this.store.readOnly || this.showingMacSurface()) {
            if (!this.showingMacSurface()) {
              // A read-only pairing watches: no keys, no input, nothing leaves the phone.
              Text($r('app.string.terminal_read_only'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
                .padding({ left: 12, right: 12, top: 12, bottom: 12 })
                .backgroundColor($r('app.color.surface'))
            }
          } else {
            this.inputBars()
          }
        }
        .width('100%')
        .height('100%')
        if (this.pickerOpen) {
          this.pickerOverlay()
        }
        if (this.textOpen) {
          this.textOverlay()
        }
        if (this.keysOpen) {
          this.keysOverlay()
        }
      }
      .width('100%')
      .height('100%')
    }
    .backgroundColor($r('app.color.background'))
    .hideTitleBar(true)
    .onBackPressed((): boolean => {
      // Back from a Mac surface's card returns to the terminal that was being watched.
      if (this.keysOpen || this.showingMacSurface()) {
        this.navigateBack();
        return true;
      }
      return false;
    })
  }

  private onPinch(scale: number): void {
    if (this.phoneWidthActive()) {
      // Like the A+/A- buttons: a new grid size, not a new fit.
      if (scale > this.pinchScale * 1.12 && this.store.fontSize < MAX_FONT) {
        this.store.fontSize++;
        this.pinchScale = scale;
        this.loading = true;
        this.poller.kick();
        this.showFontHud();
      } else if (scale < this.pinchScale * 0.88 && this.store.fontSize > MIN_FONT) {
        this.store.fontSize--;
        this.pinchScale = scale;
        this.loading = true;
        this.poller.kick();
        this.showFontHud();
      }
      return;
    }
    if (this.store.fitWidth) {
      // Pinching switches from fit-to-width to a free font size.
      this.store.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, this.fontPx()));
      this.store.fitWidth = false;
      this.pinchScale = scale;
      this.relayout();
      return;
    }
    if (scale > this.pinchScale * 1.12 && this.store.fontSize < MAX_FONT) {
      this.store.fontSize++;
      this.pinchScale = scale;
      this.relayout();
      this.showFontHud();
    } else if (scale < this.pinchScale * 0.88 && this.store.fontSize > MIN_FONT) {
      this.store.fontSize--;
      this.pinchScale = scale;
      this.relayout();
      this.showFontHud();
    }
  }
}
