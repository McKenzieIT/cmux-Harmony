import { FeedItem } from '../model/CmuxProtocol';
import { AppStore } from '../store/AppStore';
import { FeedItemCard } from '../component/FeedItemCard';

/**
 * Pending agent requests. cmux does not push feed changes over the local
 * socket, so the store polls feed.list while this page is reachable.
 */
@ComponentV2
export struct FeedView {
  private store: AppStore = AppStore.instance;
  @Param stack: NavPathStack = new NavPathStack();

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

  build() {
    NavDestination() {
      Column() {
        if (this.store.feed.length === 0) {
          Column() {
            Text($r('app.string.feed_empty'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 8 }) {
            ForEach(this.store.feed, (item: FeedItem) => {
              ListItem() {
                FeedItemCard({
                  item: item,
                  onOpenTerminal: (): void => this.openTerminal(item)
                })
              }
            }, (item: FeedItem): string => item.id)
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
