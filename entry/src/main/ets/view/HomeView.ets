import { ConnState } from '../core/cmux/CmuxConnection';
import { Workspace } from '../model/CmuxProtocol';
import { SECTION_GROUP, WorkspaceSection } from '../model/WorkspaceSections';
import { RES } from '../common/Res';
import { AppRuntime } from '../common/AppRuntime';
import { AppStore } from '../store/AppStore';
import { GroupHeader } from '../component/GroupHeader';
import { WorkspaceRow } from '../component/WorkspaceRow';

/**
 * The workspace list, shown once a Mac is paired, grouped the way the Mac
 * sidebar is: a header per group that stands for the group's anchor workspace,
 * the other members under it, ungrouped rows in between, all in the Mac's
 * order. Tapping a line opens its workspace's terminal; the ⋯ menu of a row
 * and the create button manage workspaces (what is offered follows the Mac's
 * capabilities).
 */
@ComponentV2
export struct HomeView {
  private store: AppStore = AppStore.instance;
  @Param stack: NavPathStack = new NavPathStack();
  @Local refreshing: boolean = false;
  /** The workspace whose action sheet is open, or null. */
  @Local menuWs: Workspace | null = null;
  /** '' | 'create' | 'rename': which name editor is open. */
  @Local editorMode: string = '';
  @Local editorWsId: string = '';
  @Local editorText: string = '';
  @Local editorError: string = '';
  @Local editorSending: boolean = false;

  /**
   * Same-key lines are not re-rendered, so every mutable field a line shows
   * has to be part of its key: a header's collapse state, badge, pin and the
   * anchor's selection, preview and time; a row's selection, pin, unread,
   * time, title, preview and directory hint.
   */
  private sectionKey(item: WorkspaceSection): string {
    const ws = item.ws;
    if (item.kind === SECTION_GROUP) {
      const g = item.group;
      return 'g:' + (g === null ? '' : g.id + ':' + g.name + ':' + (g.isPinned ? 'p' : '')) + ':' +
        (item.collapsed ? 'c' : 'e') + ':' + item.unreadCount + ':' +
        (ws.isSelected ? 's' : '') + ':' + ws.lastActivityAt + ':' + ws.preview;
    }
    return ws.id + ':' + (item.group !== null ? 'm:' : '') + (ws.isSelected ? 's' : '') + (ws.isPinned ? 'p' : '') + ':' +
      ws.unreadCount + ':' + ws.lastActivityAt + ':' + ws.title + ':' + ws.preview + ':' +
      (item.showDirectory ? ws.currentDirectory : '');
  }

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

  private toggleReadOnly(): void {
    const readOnly = !this.store.readOnly;
    this.store.setReadOnly(readOnly).then(() => {
      this.store.showToast(readOnly ? RES.string('ro_on') : RES.string('ro_off'));
    });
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

  private confirmClose(ws: Workspace): void {
    this.getUIContext().showAlertDialog({
      title: ws.title !== '' ? ws.title : ws.currentDirectory,
      message: RES.string('ws_close_confirm'),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: RES.string('home_cancel'),
        action: () => {
        }
      },
      secondaryButton: {
        value: RES.string('ws_close'),
        fontColor: $r('app.color.danger'),
        action: () => {
          this.store.closeWorkspace(ws.id);
        }
      }
    });
  }

  private openEditor(mode: string, ws: Workspace | null): void {
    this.editorMode = mode;
    this.editorWsId = ws !== null ? ws.id : '';
    this.editorText = mode === 'rename' && ws !== null ? ws.title : '';
    this.editorError = '';
  }

  private async confirmEditor(): Promise<void> {
    const title = this.editorText.trim();
    if (title === '') {
      this.editorError = RES.string('ws_name_required');
      return;
    }
    this.editorSending = true;
    try {
      if (this.editorMode === 'create') {
        if (await this.store.createWorkspace(title)) {
          this.editorMode = '';
        }
      } else if (this.editorMode === 'rename') {
        if (await this.store.renameWorkspace(this.editorWsId, title)) {
          this.editorMode = '';
        }
      }
    } finally {
      this.editorSending = false;
    }
  }

  private menuTitle(): string {
    if (this.menuWs === null) {
      return '';
    }
    return this.menuWs.title !== '' ? this.menuWs.title : this.menuWs.currentDirectory;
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
            .layoutWeight(1)
          if (this.store.pairing !== null) {
            // Tapping switches between watching and acting; the connection layer enforces it.
            Text(this.store.readOnly ? $r('app.string.ro_badge') : $r('app.string.rw_badge'))
              .fontSize(11)
              .fontColor(this.store.readOnly ? $r('app.color.on_accent') : $r('app.color.text_secondary'))
              .backgroundColor(this.store.readOnly ? $r('app.color.accent') : $r('app.color.background'))
              .borderRadius(10)
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
              .onClick(() => {
                this.toggleReadOnly();
              })
          }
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

  /**
   * Search and filter over the list, as the official app's search bar and
   * filter menu: a query, and "unread" only. While either narrows the list
   * it goes flat — matching rows, pinned first — without group headers.
   */
  @Builder
  searchBar() {
    Row({ space: 8 }) {
      TextInput({ text: '', placeholder: $r('app.string.home_search_hint') })
        .layoutWeight(1)
        .height(36)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.background'))
        .borderRadius(10)
        .enterKeyType(EnterKeyType.Search)
        .onChange((value: string) => {
          this.store.setQuery(value);
        })
      Button($r('app.string.home_unread_only'), { type: ButtonType.Capsule })
        .height(32)
        .fontSize(12)
        .fontColor(this.store.unreadOnly ? $r('app.color.on_accent') : $r('app.color.text_secondary'))
        .backgroundColor(this.store.unreadOnly ? $r('app.color.accent') : $r('app.color.background'))
        .onClick(() => {
          this.store.setUnreadOnly(!this.store.unreadOnly);
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 2, bottom: 8 })
    .backgroundColor($r('app.color.surface'))
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  sheetButton(label: Resource, danger: boolean, action: () => void) {
    Button(label, { type: ButtonType.Capsule })
      .height(44)
      .fontSize(15)
      .fontColor(danger ? $r('app.color.danger') : $r('app.color.text_primary'))
      .backgroundColor(danger ? Color.Transparent : $r('app.color.background'))
      .width('100%')
      .onClick(() => {
        action();
      })
  }

  /** The bottom action sheet: pin, rename, close — what the Mac allows. */
  @Builder
  sheetOverlay() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.menuWs = null;
        })
      Column({ space: 10 }) {
        Text(this.menuTitle())
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        if (this.menuWs !== null && this.store.canWorkspaceAction) {
          this.sheetButton(
            this.menuWs.unreadCount > 0 ? $r('app.string.ws_mark_read') : $r('app.string.ws_mark_unread'), false,
            (): void => {
              const ws = this.menuWs;
              this.menuWs = null;
              if (ws !== null) {
                this.store.workspaceAction(ws.id, ws.unreadCount > 0 ? 'mark_read' : 'mark_unread');
              }
            })
        }
        if (this.menuWs !== null && this.store.canWorkspaceAction) {
          this.sheetButton(this.menuWs.isPinned ? $r('app.string.ws_unpin') : $r('app.string.ws_pin'), false,
            (): void => {
              const ws = this.menuWs;
              this.menuWs = null;
              if (ws !== null) {
                this.store.workspaceAction(ws.id, ws.isPinned ? 'unpin' : 'pin');
              }
            })
        }
        if (this.store.canRenameWorkspace) {
          this.sheetButton($r('app.string.ws_rename'), false, (): void => {
            const ws = this.menuWs;
            this.menuWs = null;
            this.openEditor('rename', ws);
          })
        }
        if (this.store.canCloseWorkspace) {
          this.sheetButton($r('app.string.ws_close'), true, (): void => {
            const ws = this.menuWs;
            this.menuWs = null;
            if (ws !== null) {
              this.confirmClose(ws);
            }
          })
        }
        this.sheetButton($r('app.string.home_cancel'), false, (): void => {
          this.menuWs = null;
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

  /** The name editor: create and rename share it. */
  @Builder
  editorOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .onClick(() => {
          this.editorMode = '';
        })
      Column({ space: 12 }) {
        Text(this.editorMode === 'create' ? $r('app.string.ws_new') : $r('app.string.ws_rename'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .textAlign(TextAlign.Center)
        TextInput({ text: this.editorText, placeholder: $r('app.string.ws_name_hint') })
          .height(44)
          .fontSize(15)
          .defaultFocus(true)
          .onChange((value: string) => {
            this.editorText = value;
          })
          .onSubmit(() => {
            this.confirmEditor();
          })
        if (this.editorError !== '') {
          Text(this.editorError)
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .width('100%')
        }
        Row({ space: 10 }) {
          Button($r('app.string.home_cancel'), { type: ButtonType.Capsule })
            .height(40)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.background'))
            .layoutWeight(1)
            .onClick(() => {
              this.editorMode = '';
            })
          Button(this.editorMode === 'create' ? $r('app.string.ws_create') : $r('app.string.ws_ok'),
          { type: ButtonType.Capsule })
            .height(40)
            .fontSize(14)
            .fontColor($r('app.color.on_accent'))
            .backgroundColor($r('app.color.accent'))
            .layoutWeight(1)
            .enabled(!this.editorSending)
            .onClick(() => {
              this.confirmEditor();
            })
        }
        .width('100%')
      }
      .padding(16)
      .margin({ left: 24, right: 24 })
      .backgroundColor($r('app.color.surface'))
      .borderRadius(16)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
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
        this.searchBar()
        Refresh({ refreshing: this.refreshing!! }) {
          if (!this.store.workspacesLoaded) {
            // First answer has not arrived yet; this is not the same as an empty Mac.
            Column({ space: 8 }) {
              LoadingProgress().width(24).height(24)
              Text($r('app.string.home_loading'))
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding(32)
            .justifyContent(FlexAlign.Center)
          } else if (this.store.workspaces.length === 0) {
            Column() {
              Text($r('app.string.home_empty'))
                .fontSize(14)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding(32)
          } else if (this.store.filterActive && this.store.sections.length === 0) {
            // The query or the unread filter hid every row. A filter that
            // hides everything offers the way back; a query that matches
            // nothing only says so, as "show all" would not help it.
            Column({ space: 10 }) {
              Text(this.store.query.trim() !== '' ? $r('app.string.home_search_empty') : $r('app.string.home_unread_empty'))
                .fontSize(14)
                .fontColor($r('app.color.text_secondary'))
              if (this.store.query.trim() === '') {
                Button($r('app.string.home_show_all'), { type: ButtonType.Capsule })
                  .height(36)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.background'))
                  .onClick(() => {
                    this.store.setUnreadOnly(false);
                  })
              }
            }
            .width('100%')
            .padding({ left: 24, right: 24, top: 32, bottom: 32 })
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.store.sections, (item: WorkspaceSection) => {
                ListItem() {
                  if (item.kind === SECTION_GROUP) {
                    // The header stands for the anchor: tapping it opens that
                    // workspace, the arrow collapses the group on this phone.
                    GroupHeader({
                      section: item,
                      onOpen: (): void => this.openWorkspace(item.ws),
                      onToggle: (): void => {
                        this.store.toggleGroup(item.group === null ? '' : item.group.id);
                      }
                    })
                  } else {
                    // A flat row while a filter narrows the list, else a member
                    // row under its header or an ungrouped one.
                    WorkspaceRow({
                      ws: item.ws,
                      member: item.group !== null,
                      showDirectory: item.showDirectory,
                      onTap: (): void => this.openWorkspace(item.ws),
                      menuEnabled: this.store.canManageWorkspaces,
                      onMenu: (): void => {
                        this.menuWs = item.ws;
                      }
                    })
                  }
                }
              }, (item: WorkspaceSection): string => this.sectionKey(item))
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
        if (this.store.ready && !this.store.readOnly) {
          Button($r('app.string.ws_new'), { type: ButtonType.Capsule })
            .height(42)
            .fontSize(15)
            .fontColor($r('app.color.on_accent'))
            .backgroundColor($r('app.color.accent'))
            .margin({ top: 8, bottom: 16 })
            .onClick(() => {
              this.openEditor('create', null);
            })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.background'))
      if (this.editorMode !== '') {
        this.editorOverlay()
      }
      if (this.menuWs !== null) {
        this.sheetOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
