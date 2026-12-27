import { PeriodicPoller } from '../core/Poller';
import { ApplyResult, GridModel } from '../core/terminal/GridModel';
import { PlacedCluster, layoutSpan } from '../core/terminal/Cluster';
import { GridStyle, Workspace, decodeReplay } from '../model/CmuxProtocol';
import { RES } from '../common/Res';
import { AppStore, describeError } from '../store/AppStore';

interface KeyDef {
  label: string;
  seq: string;
}

/** Soft keyboards cannot produce these, so they live on a key bar. */
/** Most used first: they are the ones visible without scrolling on a phone. */
const KEYS: KeyDef[] = [
  { label: '↑', seq: '\u001b[A' },
  { label: '↓', seq: '\u001b[B' },
  { label: '←', seq: '\u001b[D' },
  { label: '→', seq: '\u001b[C' },
  { label: '⌫', seq: '\u007f' },
  { label: 'Enter', seq: '\r' },
  { label: 'Esc', seq: '\u001b' },
  { label: 'Ctrl-C', seq: '\u0003' },
  { label: 'Tab', seq: '\t' },
  { label: 'Del', seq: '\u001b[3~' }
];

const FALLBACK_BG: string = '#1E1E1E';
const FALLBACK_FG: string = '#D4D4D4';
const FONT_FAMILY: string = 'monospace';
const MIN_FONT: number = 8;
const MAX_FONT: number = 30;
/** Terminal cells are about twice as tall as they are wide. */
const CELL_ASPECT: number = 2.1;
/** Below this cell width the text is too small to read on a phone. */
const MIN_FIT_CELL: number = 5;

/**
 * The terminal page. It polls mobile.terminal.replay for the open surface and
 * paints the returned character grid on a Canvas: every grapheme cluster is
 * drawn at its own cell column, so alignment never depends on the font.
 */
@ComponentV2
export struct TerminalView {
  private store: AppStore = AppStore.instance;
  private model: GridModel = new GridModel();
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private anchorScreen: boolean = false;
  private unchanged: number = 0;
  private pinchScale: number = 1;
  private poller: PeriodicPoller = new PeriodicPoller((): Promise<number> => this.poll());
  private kick: () => void = (): void => {
    this.poller.kick();
  };

  @Local fontSize: number = 13;
  @Local fitWidth: boolean = true;
  @Local draft: string = '';
  @Local cellW: number = 8;
  @Local cellH: number = 17;
  @Local canvasW: number = 1;
  @Local canvasH: number = 1;
  @Local viewW: number = 360;
  @Local status: string = '';
  @Local loading: boolean = true;
  private fitHintShown: boolean = false;

  aboutToAppear(): void {
    this.anchorScreen = this.store.screenAnchor;
    this.store.addTerminalKicker(this.kick);
    this.poller.start(500);
    this.poller.kick();
  }

  aboutToDisappear(): void {
    this.poller.stop();
    this.store.removeTerminalKicker(this.kick);
  }

  private surfaceId(): string {
    return this.store.openedSurfaceId;
  }

  /** One poll: fetch the grid, apply it, repaint, and report the next delay. */
  private async poll(): Promise<number> {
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
    const started = Date.now();
    const res = await this.store.apiRef.replay(surfaceId, this.anchorScreen);
    if (!res.ok) {
      this.status = describeError(res);
      this.loading = false;
      return 2000;
    }
    const grid = decodeReplay(res.result);
    if (grid === null) {
      this.status = 'unexpected replay payload';
      this.loading = false;
      return 2000;
    }
    const result = this.model.apply(grid);
    let delay = 600;
    if (result === ApplyResult.Changed) {
      this.unchanged = 0;
      delay = 350;
    } else {
      // Nothing new: ease off, but never slower than ~2.5 s so input still feels live.
      this.unchanged++;
      delay = this.unchanged < 4 ? 700 : (this.unchanged < 12 ? 1500 : 2500);
    }
    if (this.loading) {
      this.loading = false;
      // A terminal too wide for the screen starts at a readable fixed size.
      // This only decides the starting mode: "适应宽度" stays a manual choice.
      if (this.fitWidth && Math.floor(this.viewW / grid.columns) < MIN_FIT_CELL) {
        this.fitWidth = false;
        if (!this.fitHintShown) {
          this.fitHintShown = true;
          this.store.showToast(RES.string('terminal_too_wide', grid.columns));
        }
      }
      this.relayout();
    }
    this.status = '';
    this.draw();
    return Math.max(50, delay - (Date.now() - started));
  }

  // ---------------------------------------------------------------------------
  // Layout and painting
  // ---------------------------------------------------------------------------

  private fontPx(): number {
    return Math.max(4, Math.round(this.fitWidth ? this.cellH * 0.72 : this.fontSize));
  }

  private relayout(): void {
    const m = this.model;
    if (m.columns <= 0 || m.rows <= 0) {
      return;
    }
    let cw = 8;
    let ch = 17;
    if (this.fitWidth) {
      cw = Math.max(2, Math.floor(this.viewW / m.columns));
      ch = Math.max(5, Math.round(cw * CELL_ASPECT));
    } else {
      this.ctx.font = `${this.fontSize}px ${FONT_FAMILY}`;
      cw = Math.max(4, Math.ceil(this.ctx.measureText('M').width));
      ch = Math.round(this.fontSize * 1.35);
    }
    this.cellW = cw;
    this.cellH = ch;
    this.canvasW = cw * m.columns;
    this.canvasH = ch * m.rows;
    this.draw();
  }

  private fontFor(style: GridStyle, px: number): string {
    let prefix = '';
    if (style.italic) {
      prefix += 'italic ';
    }
    if (style.bold) {
      prefix += 'bold ';
    }
    return `${prefix}${px}px ${FONT_FAMILY}`;
  }

  private draw(): void {
    const ctx = this.ctx;
    const m = this.model;
    const cw = this.cellW;
    const ch = this.cellH;
    const bg = m.background ?? FALLBACK_BG;
    const fgDefault = m.foreground ?? FALLBACK_FG;
    const px = this.fontPx();

    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, this.canvasW, this.canvasH);
    if (m.columns <= 0 || m.rows <= 0) {
      return;
    }
    ctx.textBaseline = 'middle';
    ctx.textAlign = 'start';
    ctx.globalAlpha = 1;

    for (let row = 0; row < m.rows; row++) {
      const spans = m.spansForRow(row);
      if (spans.length === 0) {
        continue;
      }
      const top = row * ch;
      const mid = top + ch / 2;
      for (const span of spans) {
        if (span.text.length === 0) {
          continue;
        }
        const clusters = layoutSpan(span.text, span.column);
        if (clusters.length === 0) {
          continue;
        }
        let endCol = span.column;
        for (const c of clusters) {
          endCol = Math.max(endCol, c.column + c.width);
        }
        const x0 = span.column * cw;
        const wSpan = (endCol - span.column) * cw;

        const style = m.styleFor(span.styleId);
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
          ctx.font = this.fontFor(style, px);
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
      ctx.fillStyle = fgDefault;
      ctx.globalAlpha = 0.45;
      ctx.fillRect(cur.column * cw, cur.row * ch, cw, ch);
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
    const ok = await this.store.sendText(this.surfaceId(), text, submit);
    if (ok) {
      this.poller.kick();
    }
  }

  private async sendKey(seq: string): Promise<void> {
    const ok = await this.store.sendKey(this.surfaceId(), seq);
    if (ok) {
      this.poller.kick();
    }
  }

  private stepFont(delta: number): void {
    if (this.fitWidth) {
      // Leaving fit mode starts from the size that was on screen.
      this.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, this.fontPx()));
    }
    this.fitWidth = false;
    this.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, this.fontSize + delta));
    this.relayout();
  }

  private hasSeveralTerminals(): boolean {
    const ws = this.currentWorkspace();
    return ws !== null && ws.terminals.length > 1;
  }

  private currentWorkspace(): Workspace | null {
    for (const ws of this.store.workspaces) {
      if (ws.id === this.store.openedWorkspaceId) {
        return ws;
      }
    }
    return null;
  }

  private pickTerminal(): void {
    const ws = this.currentWorkspace();
    if (ws === null || ws.terminals.length < 2) {
      return;
    }
    const sheets: SheetInfo[] = [];
    for (const t of ws.terminals) {
      sheets.push({
        title: t.title !== '' ? t.title : t.surfaceId.substring(0, 8),
        action: (): void => this.switchSurface(t.surfaceId)
      });
    }
    this.getUIContext().showActionSheet({
      title: RES.string('home_terminal_picker'),
      message: RES.string('home_terminal_picker_message'),
      sheets: sheets,
      confirm: {
        value: RES.string('home_cancel'),
        action: (): void => {
        }
      }
    });
  }

  private switchSurface(surfaceId: string): void {
    if (surfaceId === this.store.openedSurfaceId) {
      return;
    }
    this.store.openedSurfaceId = surfaceId;
    this.model = new GridModel();
    this.loading = true;
    this.poller.kick();
  }

  build() {
    NavDestination() {
      Column() {
        Row({ space: 8 }) {
          Button($r('app.string.terminal_switch'))
            .fontSize(12)
            .height(32)
            .enabled(this.hasSeveralTerminals())
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.background'))
            .onClick(() => {
              this.pickTerminal();
            })
          Blank()
          Button('A−')
            .fontSize(14)
            .height(32)
            .width(36)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.background'))
            .onClick(() => {
              this.stepFont(-1);
            })
          Button('A+')
            .fontSize(14)
            .height(32)
            .width(36)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.background'))
            .onClick(() => {
              this.stepFont(1);
            })
          Row({ space: 4 }) {
            Text($r('app.string.terminal_fit_width'))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Toggle({ type: ToggleType.Switch, isOn: this.fitWidth })
              .selectedColor($r('app.color.accent'))
              .onChange((on: boolean) => {
                this.fitWidth = on;
                this.relayout();
              })
          }
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .alignItems(VerticalAlign.Center)

        Stack({ alignContent: Alignment.Center }) {
          Scroll() {
            Canvas(this.ctx)
              .width(this.canvasW)
              .height(this.canvasH)
              .onReady(() => {
                this.draw();
              })
          }
          .width('100%')
          .height('100%')
          .scrollable(ScrollDirection.FREE)
          .scrollBar(BarState.Auto)
          .onAreaChange((oldValue: Area, newValue: Area) => {
            const w = Number(newValue.width);
            if (w > 0 && w !== this.viewW) {
              this.viewW = w;
              if (this.fitWidth) {
                this.relayout();
              }
            }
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
        .width('100%')
        .layoutWeight(1)
        .backgroundColor(FALLBACK_BG)

        Scroll() {
          Row({ space: 6 }) {
            ForEach(KEYS, (k: KeyDef) => {
              Button(k.label)
                .fontSize(13)
                .height(34)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.background'))
                .onClick(() => {
                  this.sendKey(k.seq);
                })
            }, (k: KeyDef): string => k.label)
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
      .width('100%')
      .height('100%')
    }
    .backgroundColor($r('app.color.background'))
    .title(this.store.openedTitle)
  }

  private onPinch(scale: number): void {
    if (this.fitWidth) {
      // Pinching switches from fit-to-width to a free font size.
      this.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, this.fontPx()));
      this.fitWidth = false;
      this.pinchScale = scale;
      this.relayout();
      return;
    }
    if (scale > this.pinchScale * 1.12 && this.fontSize < MAX_FONT) {
      this.fontSize++;
      this.pinchScale = scale;
      this.relayout();
    } else if (scale < this.pinchScale * 0.88 && this.fontSize > MIN_FONT) {
      this.fontSize--;
      this.pinchScale = scale;
      this.relayout();
    }
  }
}
