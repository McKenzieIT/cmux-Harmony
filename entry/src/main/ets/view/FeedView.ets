import { ConnState } from '../core/cmux/CmuxConnection';
import { FeedItem } from '../model/CmuxProtocol';
import { AppStore } from '../store/AppStore';
import { FeedItemCard } from '../component/FeedItemCard';
import { FeedSettledRow } from '../component/FeedSettledRow';

/**
 * The approvals, as a timeline like the official app's feed: every request
 * newest first — the pending ones as cards that can be answered, the settled
 * ones as dimmed rows that say what they were decided (an hourglass when
 * they expired). While the Mac cannot be reached the rows last synced stay,
 * under an "offline" banner so they are not mistaken for live. cmux does not
 * push feed changes over the local socket, so the store polls feed.list.
 */
@ComponentV2
export struct FeedView {
  private store: AppStore = AppStore.instance;
  @Param stack: NavPathStack = new NavPathStack();
  /** Whether only the rows that still wait for an answer are shown. */
  @Local pendingOnly: boolean = false;

  aboutToAppear(): void {
    this.store.showTimeline();
  }

  aboutToDisappear(): void {
    this.store.hideTimeline();
  }

  private openTerminal(item: FeedItem): void {
    if (item.surfaceId === '') {
      return;
    }
    for (const ws of this.store.workspaces) {
      if (ws.id === item.workspaceId) {
        this.store.openWorkspace(ws);
        this.store.openedSurfaceId = item.surfaceId;
        this.store.rememberSurface(item.workspaceId, item.surfaceId);
        this.stack.pushPath({ name: 'terminal' });
        return;
      }
    }
    // The workspace is not in the cached list (yet); open by id regardless.
    this.store.openedWorkspaceId = item.workspaceId;
    this.store.openedSurfaceId = item.surfaceId;
    this.store.rememberSurface(item.workspaceId, item.surfaceId);
    this.store.openedTitle = item.workspaceTitle;
    this.stack.pushPath({ name: 'terminal' });
  }

  /** The rows on screen: the pending list, or the whole timeline. */
  private rows(): FeedItem[] {
    return this.pendingOnly ? this.store.feed : this.store.timeline;
  }

  /** Rows last synced from the Mac are on screen, but it cannot be reached now. */
  private offline(): boolean {
    return this.store.timeline.length > 0 && !(this.store.connState === ConnState.Connected && this.store.upstream.rpcConnected);
  }

  @Builder
  filterBar() {
    Row({ space: 8 }) {
      Text($r('app.string.feed_timeline_hint'))
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .layoutWeight(1)
      Button($r('app.string.feed_pending_only'), { type: ButtonType.Capsule })
        .height(32)
        .fontSize(12)
        .fontColor(this.pendingOnly ? $r('app.color.on_accent') : $r('app.color.text_secondary'))
        .backgroundColor(this.pendingOnly ? $r('app.color.accent') : $r('app.color.background'))
        .onClick(() => {
          this.pendingOnly = !this.pendingOnly;
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  offlineBanner() {
    Row({ space: 10 }) {
      Text('⚠')
        .fontSize(16)
        .fontColor($r('app.color.status_warn'))
      Column({ space: 2 }) {
        Text($r('app.string.feed_offline_title'))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text($r('app.string.feed_offline_detail'))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.surface'))
    .borderRadius(10)
    .alignItems(VerticalAlign.Top)
  }

  build() {
    NavDestination() {
      Column() {
        this.filterBar()
        if (this.store.feedUnavailable) {
          // A cmux that predates the feed: say so rather than show an empty timeline.
          Column({ space: 12 }) {
            Text($r('app.string.feed_unavailable'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
            Button($r('app.string.feed_retry'), { type: ButtonType.Capsule })
              .height(36)
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.background'))
              .onClick(() => {
                this.store.showTimeline();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .padding(24)
          .justifyContent(FlexAlign.Center)
        } else if (!this.store.timelineLoaded) {
          Column({ space: 8 }) {
            LoadingProgress().width(24).height(24)
            Text($r('app.string.feed_loading'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 8 }) {
            if (this.offline()) {
              ListItem() {
                this.offlineBanner()
              }
            }
            if (this.rows().length === 0) {
              ListItem() {
                Column() {
                  Text(this.pendingOnly ? $r('app.string.feed_empty') : $r('app.string.feed_timeline_empty'))
                    .fontSize(14)
                    .fontColor($r('app.color.text_secondary'))
                    .padding(32)
                }
                .width('100%')
              }
            }
            ForEach(this.rows(), (item: FeedItem) => {
              ListItem() {
                if (item.status === 'pending') {
                  FeedItemCard({
                    item: item,
                    onOpenTerminal: (): void => this.openTerminal(item)
                  })
                } else {
                  // Answered or expired: it stays in place with its conclusion.
                  FeedSettledRow({
                    item: item,
                    onOpenTerminal: (): void => this.openTerminal(item)
                  })
                }
              }
            }, (item: FeedItem): string => item.id + ':' + item.status + ':' + item.decisionMode + ':' + item.decisionFeedback)
          }
          .width('100%')
          .layoutWeight(1)
          .padding(12)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.background'))
    }
    .backgroundColor($r('app.color.background'))
    .title($r('app.string.feed_title'))
  }
}
