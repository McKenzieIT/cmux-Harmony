import { RES } from '../common/Res';
import { AppStore } from '../store/AppStore';
import { TodoItem, TodoSnapshot, Workspace, WorkspaceSurface } from '../model/CmuxProtocol';

const TODO_STATES: string[] = ['pending', 'in_progress', 'completed'];
const TODO_GLYPHS: string[] = ['○', '◐', '●'];
const TODO_LANES: string[] = ['todo', 'working', 'needs-attention', 'review', 'done'];

/**
 * A todo surface drawn as the checklist it is, like the official app's
 * TodoSurfaceView: the status lane with its menu, the progress, the items —
 * tap the state glyph to cycle it, the text to edit it, the ✕ to remove it —
 * and the add field. The snapshot rides on the workspace list (surfaces[]
 * todo payload), so every mutation is followed by the store's fresh list;
 * a rejected mutation is the store's toast.
 */
@ComponentV2
export struct TodoSurfaceView {
  private store: AppStore = AppStore.instance;
  /** The item being edited inline; '' when none. */
  @Local editingId: string = '';
  @Local draft: string = '';
  /** What the add field holds. */
  @Local adding: string = '';

  private surface(): WorkspaceSurface | null {
    const ws = this.store.workspaces.find((w: Workspace): boolean => w.id === this.store.openedWorkspaceId);
    if (ws === undefined) {
      return null;
    }
    for (const s of ws.macSurfaces) {
      if (s.surfaceId === this.store.openedMacSurfaceId) {
        return s;
      }
    }
    return null;
  }

  private snapshot(): TodoSnapshot {
    const s = this.surface();
    return s !== null && s.todo !== null ? s.todo : NO_SNAPSHOT;
  }

  /** The workspace's status lane as words. */
  private laneLabel(lane: string): string {
    switch (lane) {
      case 'todo':
        return RES.string('todo_status_todo');
      case 'working':
        return RES.string('todo_status_working');
      case 'needs-attention':
        return RES.string('todo_status_attention');
      case 'review':
        return RES.string('todo_status_review');
      case 'done':
        return RES.string('todo_status_done');
      default:
        return lane;
    }
  }

  private cycle(it: TodoItem): void {
    const next = TODO_STATES[(TODO_STATES.indexOf(it.state) + 1) % TODO_STATES.length];
    this.store.todoSetState(this.store.openedWorkspaceId, it.id, next);
  }

  private beginEdit(it: TodoItem): void {
    this.editingId = it.id;
    this.draft = it.text;
  }

  private commitEdit(it: TodoItem): void {
    const text = this.draft.trim();
    this.editingId = '';
    if (text !== '' && text !== it.text) {
      this.store.todoEdit(this.store.openedWorkspaceId, it.id, text);
    }
  }

  private add(): void {
    const text = this.adding.trim();
    if (text === '') {
      return;
    }
    this.adding = '';
    this.store.todoAdd(this.store.openedWorkspaceId, text);
  }

  /** The status lane menu: the five lanes plus Automatic, which clears the override. */
  private statusMenu(): void {
    const sheets: SheetInfo[] = [];
    for (const lane of TODO_LANES) {
      sheets.push({
        title: this.laneLabel(lane),
        action: (): void => {
          this.store.statusSet(this.store.openedWorkspaceId, lane);
        }
      });
    }
    sheets.push({
      title: RES.string('todo_status_auto'),
      action: (): void => {
        this.store.statusSet(this.store.openedWorkspaceId, 'auto');
      }
    });
    this.getUIContext().showActionSheet({
      title: RES.string('todo_status_auto'),
      message: '',
      sheets: sheets,
      confirm: {
        value: $r('app.string.home_cancel'),
        action: (): void => {
        }
      }
    });
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Button(`${this.laneLabel(this.snapshot().status)} ▾`, { type: ButtonType.Capsule })
          .height(30)
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.surface'))
          .visibility(this.snapshot().statusHidden || this.store.readOnly ? Visibility.None : Visibility.Visible)
          .onClick(() => {
            this.statusMenu();
          })
        Text(`${this.snapshot().items.filter((it: TodoItem): boolean => it.state === 'completed').length}/${this.snapshot().items.length}`)
          .fontSize(13)
          .fontColor(FALLBACK_FG)
          .opacity(0.65)
        Blank()
        Button($r('app.string.terminal_back_to_terminal'), { type: ButtonType.Capsule })
          .height(30)
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.surface'))
          .onClick(() => {
            this.store.openedMacSurfaceId = '';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.snapshot().items.length === 0) {
        Text($r('app.string.todo_empty'))
          .fontSize(13)
          .fontColor(FALLBACK_FG)
          .opacity(0.65)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding(16)
      }
      List({ space: 0 }) {
        ForEach(this.snapshot().items, (it: TodoItem) => {
          ListItem() {
            Row({ space: 10 }) {
              Button(TODO_GLYPHS[TODO_STATES.indexOf(it.state) < 0 ? 0 : TODO_STATES.indexOf(it.state)], { type: ButtonType.Circle })
                .width(30)
                .height(30)
                .fontSize(16)
                .fontColor(FALLBACK_FG)
                .backgroundColor(Color.Transparent)
                .enabled(!this.store.readOnly)
                .onClick(() => {
                  this.cycle(it);
                })
              if (this.editingId === it.id) {
                TextInput({ text: this.draft })
                  .layoutWeight(1)
                  .height(36)
                  .fontSize(14)
                  .backgroundColor(Color.Transparent)
                  .onChange((value: string) => {
                    this.draft = value;
                  })
                  .onSubmit(() => {
                    this.commitEdit(it);
                  })
                  .onBlur(() => {
                    this.commitEdit(it);
                  })
              } else {
                Text(it.text)
                  .fontSize(14)
                  .fontColor(FALLBACK_FG)
                  .decoration({ type: it.state === 'completed' ? TextDecorationType.LineThrough : TextDecorationType.None })
                  .opacity(it.state === 'completed' ? 0.6 : 1)
                  .layoutWeight(1)
                  .onClick(() => {
                    if (!this.store.readOnly) {
                      this.beginEdit(it);
                    }
                  })
              }
              if (!this.store.readOnly) {
                Button('✕', { type: ButtonType.Circle })
                  .width(30)
                  .height(30)
                  .fontSize(14)
                  .fontColor(FALLBACK_FG)
                  .opacity(0.55)
                  .backgroundColor(Color.Transparent)
                  .onClick(() => {
                    this.store.todoRemove(this.store.openedWorkspaceId, it.id);
                  })
              }
            }
            .width('100%')
            .padding({ top: 6, bottom: 6 })
            .alignItems(VerticalAlign.Center)
          }
        }, (it: TodoItem): string => it.id + ':' + it.state + ':' + (this.editingId === it.id ? 'e' : ''))
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      if (!this.store.readOnly) {
        Row({ space: 8 }) {
          TextInput({ placeholder: RES.string('todo_add_hint'), text: this.adding })
            .layoutWeight(1)
            .height(38)
            .fontSize(14)
            .backgroundColor($r('app.color.surface'))
            .maxLength(500)
            .onChange((value: string) => {
              this.adding = value;
            })
            .onSubmit(() => {
              this.add();
            })
          Button($r('app.string.todo_add'), { type: ButtonType.Capsule })
            .height(38)
            .fontSize(14)
            .fontColor($r('app.color.on_accent'))
            .backgroundColor($r('app.color.accent'))
            .onClick(() => {
              this.add();
            })
        }
        .width('100%')
      }
      if (this.store.canFocusSurface) {
        Button($r('app.string.terminal_open_on_mac'), { type: ButtonType.Capsule })
          .height(38)
          .fontSize(14)
          .fontColor($r('app.color.on_accent'))
          .backgroundColor($r('app.color.accent'))
          .onClick(() => {
            const s = this.surface();
            if (s !== null) {
              this.store.focusSurface(this.store.openedWorkspaceId, s.surfaceId);
            }
          })
      }
    }
    .width('100%')
    .height('100%')
    .padding(16)
  }
}

/** What a surface without a todo payload shows: an empty checklist. */
const NO_SNAPSHOT: TodoSnapshot = { status: '', statusHidden: false, items: [] };

// On the terminal's dark ground, so in the terminal's own colours: the theme's
// text colours are dark in light mode and vanish here.
const FALLBACK_FG: string = '#E8E8E8';
