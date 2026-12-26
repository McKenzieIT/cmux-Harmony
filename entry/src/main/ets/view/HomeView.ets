import { ConnState } from '../core/cmux/CmuxConnection';
import { Workspace } from '../model/CmuxProtocol';
import { RES } from '../common/Res';
import { AppRuntime } from '../common/AppRuntime';
import { AppStore } from '../store/AppStore';
import { WorkspaceRow } from '../component/WorkspaceRow';

/**
 * The workspace list, shown once a Mac is paired. Tapping a workspace opens
 * its terminal; the header carries connection state and the approvals entry.
 */
@ComponentV2
export struct HomeView {
  private store: AppStore = AppStore.instance;
  @Param stack: NavPathStack = new NavPathStack();
  @Local refreshing: boolean = false;

  private statusLabel(): Resource {
    if (this.store.connState === ConnState.Connected) {
      return this.store.upstream.rpcConnected ? $r('app.string.state_connected') : $r('app.string.state_connecting');
    }
    if (this.store.connState === ConnState.Connecting) {
      return $r('app.string.state_connecting');
    }
    return $r('app.string.state_disconnected');
  }

  private statusColor(): Resource {
    if (this.store.connState === ConnState.Connected && this.store.upstream.rpcConnected) {
      return $r('app.color.status_ok');
    }
    if (this.store.connState !== ConnState.Disconnected) {
      return $r('app.color.status_warn');
    }
    return $r('app.color.status_bad');
  }

  private openWorkspace(ws: Workspace): void {
    if (ws.terminals.length === 0) {
      this.store.showToast(RES.string('home_no_terminal'));
      return;
    }
    this.store.openWorkspace(ws);
    this.stack.pushPath({ name: 'terminal' });
  }

  private async refresh(): Promise<void> {
    await this.store.refreshAll();
    this.refreshing = false;
  }

  private confirmUnpair(): void {
    this.getUIContext().showAlertDialog({
      title: RES.string('home_unpair_title'),
      message: RES.string('home_unpair_message'),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: RES.string('home_cancel'),
        action: () => {
        }
      },
      secondaryButton: {
        value: RES.string('home_confirm'),
        fontColor: $r('app.color.danger'),
        action: () => {
          this.store.unpair(AppRuntime.context());
        }
      }
    });
  }

  @Builder
  header() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text($r('app.string.home_title'))
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Row({ space: 6 }) {
          Circle()
            .width(8)
            .height(8)
            .fill(this.statusColor())
          Text(this.statusLabel())
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Stack({ alignContent: Alignment.TopEnd }) {
        Button($r('app.string.feed_title'))
          .fontSize(13)
          .height(34)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.background'))
          .onClick(() => {
            this.stack.pushPath({ name: 'feed' });
          })
        if (this.store.feed.length > 0) {
          Text(this.store.feed.length > 99 ? '99+' : this.store.feed.length.toString())
            .fontSize(10)
            .fontColor($r('app.color.on_accent'))
            .backgroundColor($r('app.color.badge'))
            .borderRadius(8)
            .height(16)
            .constraintSize({ minWidth: 16 })
            .padding({ left: 4, right: 4 })
            .textAlign(TextAlign.Center)
            .margin({ top: -4, right: -4 })
        }
      }
      Button($r('app.string.home_unpair'))
        .fontSize(13)
        .height(34)
        .fontColor($r('app.color.text_secondary'))
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.confirmUnpair();
        })
    }
    .width('100%')
    .padding({ left: 16, right: 12, top: 12, bottom: 10 })
    .backgroundColor($r('app.color.surface'))
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      this.header()
      if (this.store.connState === ConnState.Connected && !this.store.upstream.rpcConnected) {
        Text(this.store.upstream.refused ? $r('app.string.state_refused') : $r('app.string.state_upstream_down'))
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.surface'))
          .borderRadius(8)
          .margin({ left: 12, right: 12, top: 8 })
          .padding(12)
          .alignSelf(ItemAlign.Stretch)
      }
      Refresh({ refreshing: this.refreshing!! }) {
        if (this.store.workspaces.length === 0) {
          Column() {
            Text($r('app.string.home_empty'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .padding(32)
        } else {
          List() {
            ForEach(this.store.workspaces, (ws: Workspace) => {
              ListItem() {
                WorkspaceRow({
                  ws: ws,
                  onTap: (): void => this.openWorkspace(ws)
                })
              }
            }, (ws: Workspace): string => ws.id)
          }
          .width('100%')
          .scrollBar(BarState.Off)
          .divider({ strokeWidth: 0.5, color: $r('app.color.border') })
        }
      }
      .layoutWeight(1)
      .onRefreshing(() => {
        this.refresh();
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
  }
}
