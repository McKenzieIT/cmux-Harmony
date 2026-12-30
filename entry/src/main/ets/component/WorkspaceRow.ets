import { Workspace } from '../model/CmuxProtocol';
import { relativeTime, truncate } from '../common/Format';
import { lastPathSegment } from '../model/WorkspaceSections';

const EMPTY_WORKSPACE: Workspace = {
  id: '',
  title: '',
  isSelected: false,
  isPinned: false,
  hasUnread: false,
  unreadCount: 0,
  lastActivityAt: 0,
  preview: '',
  currentDirectory: '',
  groupId: '',
  terminals: [],
  macSurfaces: []
};

/** Member rows indent by this much, so they line up under their group header's name. */
const MEMBER_INDENT: number = 40;

/**
 * One workspace in the list: title, preview, activity time and unread badge.
 * A member of a group is indented under the group's header; a row whose name
 * repeats in the list shows its directory too, to tell it from the others.
 */
@ComponentV2
export struct WorkspaceRow {
  @Param ws: Workspace = EMPTY_WORKSPACE;
  /** Whether the row belongs to a group (and is indented under its header). */
  @Param member: boolean = false;
  /** Whether the directory is shown under the title, because the name repeats. */
  @Param showDirectory: boolean = false;
  /** Whether the ⋯ menu is offered; the parent decides from the capabilities. */
  @Param menuEnabled: boolean = false;
  @Event onTap: () => void = (): void => {
  };
  @Event onMenu: () => void = (): void => {
  };

  build() {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          if (this.ws.isPinned) {
            Text($r('app.string.home_pinned'))
              .fontSize(10)
              .fontColor($r('app.color.accent'))
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(4)
              .backgroundColor($r('app.color.background'))
          }
          Text(this.ws.title !== '' ? truncate(this.ws.title, 48) : truncate(this.ws.currentDirectory, 48))
            .fontSize(15)
            .fontWeight(this.ws.isSelected ? FontWeight.Bold : FontWeight.Normal)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(VerticalAlign.Center)
        if (this.showDirectory && this.ws.currentDirectory !== '') {
          Text(lastPathSegment(this.ws.currentDirectory))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.ws.preview !== '') {
          Text(this.ws.preview)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Text(relativeTime(this.ws.lastActivityAt))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.ws.unreadCount > 0) {
        Text(this.ws.unreadCount > 99 ? '99+' : this.ws.unreadCount.toString())
          .fontSize(11)
          .fontColor($r('app.color.on_accent'))
          .backgroundColor($r('app.color.badge'))
          .borderRadius(9)
          .height(18)
          .constraintSize({ minWidth: 18 })
          .padding({ left: 5, right: 5 })
          .textAlign(TextAlign.Center)
      }
      if (this.menuEnabled) {
        Text('⋯')
          .fontSize(18)
          .fontColor($r('app.color.text_secondary'))
          .width(32)
          .height(32)
          .textAlign(TextAlign.Center)
          .borderRadius(8)
          .onClick(() => {
            this.onMenu();
          })
      }
      Text('›')
        .fontSize(22)
        .fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
    .padding({ left: this.member ? MEMBER_INDENT : 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor($r('app.color.surface'))
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onTap();
    })
  }
}
