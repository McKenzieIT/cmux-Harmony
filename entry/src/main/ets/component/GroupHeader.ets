import { relativeTime, truncate } from '../common/Format';
import { RES } from '../common/Res';
import { WorkspaceGroup } from '../model/CmuxProtocol';
import { NO_WORKSPACE, WorkspaceSection } from '../model/WorkspaceSections';

const EMPTY_GROUP: WorkspaceGroup = {
  id: '',
  name: '',
  isCollapsed: false,
  isPinned: false,
  isEmpty: false,
  anchorWorkspaceId: '',
  memberWorkspaceIds: []
};

const EMPTY_SECTION: WorkspaceSection = {
  kind: 'group',
  group: EMPTY_GROUP,
  ws: NO_WORKSPACE,
  collapsed: false,
  unreadCount: 0,
  showDirectory: false
};

/** The arrow's width; member rows indent by the same amount so they line up under the name. */
const TOGGLE_WIDTH: number = 20;

/**
 * The line of a group. It stands for the group's anchor workspace, which gets
 * no row of its own: tapping the line opens that workspace (the parent shows
 * the usual hint when it has no terminal), tapping the arrow collapses the
 * group on this phone. The name is bold while the anchor is the Mac's
 * selection; the badge is the anchor's own unread when expanded and the whole
 * group's when collapsed. The ⋯ opens the group's menu (pin, rename, new
 * workspace in it, ungroup, delete) and the anchor workspace's own actions.
 */
@ComponentV2
export struct GroupHeader {
  @Param section: WorkspaceSection = EMPTY_SECTION;
  /** Whether the ⋯ menu is offered (the group can be managed on the Mac); the parent decides. */
  @Param menuEnabled: boolean = false;
  @Event onOpen: () => void = (): void => {
  };
  @Event onToggle: () => void = (): void => {
  };
  @Event onMenu: () => void = (): void => {
  };

  private name(): string {
    const g = this.section.group;
    return g === null ? '' : g.name;
  }

  private anchorSelected(): boolean {
    return this.section.ws.isSelected;
  }

  private groupPinned(): boolean {
    const g = this.section.group;
    return g !== null && g.isPinned;
  }

  build() {
    Row({ space: 4 }) {
      Text(this.section.collapsed ? '▸' : '▾')
        .fontSize(14)
        .fontColor($r('app.color.text_secondary'))
        .width(TOGGLE_WIDTH)
        .height(44)
        .textAlign(TextAlign.Center)
        .borderRadius(8)
        .accessibilityText(RES.string(this.section.collapsed ? 'home_group_expand' : 'home_group_collapse'))
        .onClick(() => {
          this.onToggle();
        })
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          if (this.groupPinned()) {
            Text($r('app.string.home_pinned'))
              .fontSize(10)
              .fontColor($r('app.color.accent'))
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(4)
              .backgroundColor($r('app.color.background'))
          }
          Text(truncate(this.name(), 48))
            .fontSize(15)
            .fontWeight(this.anchorSelected() ? FontWeight.Bold : FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(VerticalAlign.Center)
        if (this.section.ws.preview !== '') {
          Text(this.section.ws.preview)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.section.ws.lastActivityAt > 0) {
          Text(relativeTime(this.section.ws.lastActivityAt))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.section.unreadCount > 0) {
        Text(this.section.unreadCount > 99 ? '99+' : this.section.unreadCount.toString())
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
          .accessibilityText(RES.string('group_menu'))
          .onClick(() => {
            this.onMenu();
          })
      }
      Text('›')
        .fontSize(22)
        .fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor($r('app.color.surface'))
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onOpen();
    })
  }
}
