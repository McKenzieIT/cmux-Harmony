import { RES } from '../common/Res';
import { AppStore } from '../store/AppStore';
import { dayLabel, relativeTime, truncate } from '../common/Format';
import { NotificationItem, Workspace } from '../model/CmuxProtocol';

/** One line of the list: a day's label, or a notification's row. */
interface NotifLine {
  kind: string;
  label: string;
  n: NotificationItem;
}

/**
 * Mac 侧栏的通知，notification.list 的行：官方版通知标签页的形状——按天分
 * 组、最新在前，行的工作区是标题（agent 的通知共用一个通用标题，工作区才
 * 是一眼能分清的）、通知自己的标题退居次行，正文做预览；未读的行有点。
 * 点行打开对应工作区，行下是「标为已读」和「忽略」；页头有「全部已读」
 * （带确认）、「清除已读」和「未读」筛选。cmux 不推送通知变化，页面开着
 * 时由 store 轮询（其余时间慢轮询只养角标）。
 */
@ComponentV2
export struct NotificationsView {
  private store: AppStore = AppStore.instance;
  @Param stack: NavPathStack = new NavPathStack();
  /** Whether only the unread rows are shown. */
  @Local unreadOnly: boolean = false;

  aboutToAppear(): void {
    this.store.showNotifications();
  }

  aboutToDisappear(): void {
    this.store.hideNotifications();
  }

  /** The rows on screen: everything, or only the unread ones. */
  private rows(): NotificationItem[] {
    return this.unreadOnly ? this.store.notifications.filter((n: NotificationItem): boolean => !n.isRead) : this.store.notifications;
  }

  /** The list flattened: a label per day, then that day's rows. */
  private lines(): NotifLine[] {
    const out: NotifLine[] = [];
    let current = '';
    for (const n of this.rows()) {
      const label = dayLabel(n.createdAtMs);
      if (label !== current) {
        current = label;
        out.push({ kind: 'day', label: label, n: n });
      }
      out.push({ kind: 'row', label: '', n: n });
    }
    return out;
  }

  /** The row's headline: the workspace's title, or the notification's own. */
  private headline(n: NotificationItem): string {
    const ws: Workspace | undefined = this.byWorkspace(n);
    if (ws !== undefined && ws.title !== '') {
      return ws.title;
    }
    if (n.tabTitle !== '') {
      return n.tabTitle;
    }
    return n.title;
  }

  private byWorkspace(n: NotificationItem): Workspace | undefined {
    for (const ws of this.store.workspaces) {
      if (ws.id === n.workspaceId) {
        return ws;
      }
    }
    return undefined;
  }

  private preview(n: NotificationItem): string {
    return n.body !== '' ? n.body : n.subtitle;
  }

  private secondary(n: NotificationItem): string {
    const ws: Workspace | undefined = this.byWorkspace(n);
    const headline = ws !== undefined && ws.title !== '' ? ws.title : '';
    return headline !== '' && headline !== n.title ? n.title : '';
  }

  private open(n: NotificationItem): void {
    const ws: Workspace | undefined = this.byWorkspace(n);
    if (ws === undefined) {
      this.store.showToast(RES.string('notif_open_gone'));
      return;
    }
    if (ws.terminals.length === 0) {
      this.store.showToast(RES.string('home_no_terminal'));
      return;
    }
    this.store.openWorkspace(ws);
    this.stack.pushPath({ name: 'terminal' });
  }

  private confirmMarkAll(): void {
    this.getUIContext().showAlertDialog({
      title: RES.string('notif_mark_all_title'),
      message: RES.string('notif_mark_all_message'),
      primaryButton: {
        value: RES.string('home_cancel'),
        action: (): void => {
        }
      },
      secondaryButton: {
        value: RES.string('notif_mark_all'),
        fontColor: $r('app.color.accent'),
        action: (): void => {
          this.store.notificationMarkAllRead();
        }
      }
    });
  }

  @Builder
  filterBar() {
    Row({ space: 8 }) {
      Text($r('app.string.notif_hint'))
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .layoutWeight(1)
      if (!this.store.readOnly) {
        Button($r('app.string.notif_clear_read'), { type: ButtonType.Capsule })
          .height(32)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .backgroundColor($r('app.color.background'))
          .onClick(() => {
            this.store.notificationDismissAllRead();
          })
        Button($r('app.string.notif_mark_all'), { type: ButtonType.Capsule })
          .height(32)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .backgroundColor($r('app.color.background'))
          .onClick(() => {
            this.confirmMarkAll();
          })
      }
      Button($r('app.string.notif_unread_only'), { type: ButtonType.Capsule })
        .height(32)
        .fontSize(12)
        .fontColor(this.unreadOnly ? $r('app.color.on_accent') : $r('app.color.text_secondary'))
        .backgroundColor(this.unreadOnly ? $r('app.color.accent') : $r('app.color.background'))
        .onClick(() => {
          this.unreadOnly = !this.unreadOnly;
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  notifRow(n: NotificationItem) {
    Column({ space: 3 }) {
      Row({ space: 8 }) {
        Circle({ width: 8, height: 8 })
          .fill(n.isRead ? $r('app.color.border') : $r('app.color.accent'))
        Text(truncate(this.headline(n), 32))
          .fontSize(15)
          .fontWeight(n.isRead ? FontWeight.Regular : FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(relativeTime(n.createdAtMs / 1000))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.secondary(n) !== '') {
        Text(truncate(this.secondary(n), 40))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.preview(n) !== '') {
        Text(truncate(this.preview(n), 64))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (!this.store.readOnly) {
        Row({ space: 8 }) {
          if (!n.isRead) {
            Button($r('app.string.notif_mark_read'), { type: ButtonType.Capsule })
              .height(26)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.background'))
              .onClick(() => {
                this.store.notificationMarkRead(n.id);
              })
          }
          Button($r('app.string.notif_dismiss'), { type: ButtonType.Capsule })
            .height(26)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .backgroundColor($r('app.color.background'))
            .onClick(() => {
              this.store.notificationDismiss(n.id);
            })
        }
        .width('100%')
        .margin({ top: 4 })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor($r('app.color.surface'))
    .borderRadius(10)
    .onClick(() => {
      this.open(n);
    })
  }

  build() {
    NavDestination() {
      Column() {
        this.filterBar()
        if (!this.store.notificationsLoaded) {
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
            if (this.lines().length === 0) {
              ListItem() {
                Text($r('app.string.notif_empty'))
                  .fontSize(14)
                  .fontColor($r('app.color.text_secondary'))
                  .padding(32)
                  .width('100%')
                  .textAlign(TextAlign.Center)
              }
            }
            ForEach(this.lines(), (line: NotifLine) => {
              ListItem() {
                if (line.kind === 'day') {
                  Text(line.label)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_secondary'))
                    .padding({ left: 4, top: 6 })
                    .width('100%')
                } else {
                  this.notifRow(line.n)
                }
              }
            }, (line: NotifLine): string => line.kind + ':' + line.n.id + ':' + (line.n.isRead ? 'r' : 'u') + ':' + line.label)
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
    .title($r('app.string.notif_title'))
  }
}
