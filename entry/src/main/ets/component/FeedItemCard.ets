import {
  FeedItem,
  FeedOption,
  FeedQuestion,
  FEED_KIND_EXIT_PLAN,
  FEED_KIND_PERMISSION,
  FEED_KIND_QUESTION
} from '../model/CmuxProtocol';
import { truncate } from '../common/Format';
import { AppStore } from '../store/AppStore';

const EMPTY_ITEM: FeedItem = {
  id: '',
  kind: '',
  status: '',
  title: '',
  requestId: '',
  toolName: '',
  toolInput: '',
  workspaceId: '',
  surfaceId: '',
  workspaceTitle: '',
  surfaceTitle: '',
  questions: [],
  questionPrompt: '',
  questionMultiSelect: false,
  defaultMode: '',
  planSummary: '',
  createdAt: ''
};

/** One pending agent request: a permission prompt, a question or a plan-mode exit. */
@ComponentV2
export struct FeedItemCard {
  @Param item: FeedItem = EMPTY_ITEM;
  @Event onOpenTerminal: () => void = (): void => {
  };
  private store: AppStore = AppStore.instance;
  @Local selected: string[] = [];
  @Local expanded: boolean = false;
  @Local sending: boolean = false;

  private isPermission(): boolean {
    return this.item.kind === FEED_KIND_PERMISSION;
  }

  private isQuestion(): boolean {
    return this.item.kind === FEED_KIND_QUESTION;
  }

  private isExitPlan(): boolean {
    return this.item.kind === FEED_KIND_EXIT_PLAN;
  }

  private kindLabel(): Resource {
    if (this.isPermission()) {
      return $r('app.string.feed_permission');
    }
    if (this.isQuestion()) {
      return $r('app.string.feed_question');
    }
    return $r('app.string.feed_exit_plan');
  }

  /** mode: once | always | all | bypass | deny for permissions; a plan mode for exitPlan. */
  private async reply(mode: string): Promise<void> {
    if (this.sending) {
      return;
    }
    this.sending = true;
    try {
      if (this.isExitPlan()) {
        await this.store.replyExitPlan(this.item, mode);
      } else {
        await this.store.replyPermission(this.item, mode);
      }
    } finally {
      this.sending = false;
    }
  }

  private toggle(optionId: string): void {
    const at = this.selected.indexOf(optionId);
    const next: string[] = this.selected.slice();
    if (at >= 0) {
      next.splice(at, 1);
    } else {
      next.push(optionId);
    }
    this.selected = next;
  }

  private isSelected(optionId: string): boolean {
    return this.selected.indexOf(optionId) >= 0;
  }

  private async submit(): Promise<void> {
    if (this.sending || this.selected.length === 0) {
      return;
    }
    this.sending = true;
    try {
      await this.store.replyQuestion(this.item, this.selected);
    } finally {
      this.sending = false;
    }
  }

  @Builder
  modeButton(label: Resource, mode: string, danger: boolean) {
    Button(label, { type: ButtonType.Capsule })
      .height(34)
      .fontSize(13)
      .fontColor(danger ? $r('app.color.danger') : $r('app.color.text_primary'))
      .backgroundColor($r('app.color.background'))
      .margin({ right: 8, bottom: 4 })
      .enabled(!this.sending && !this.store.readOnly)
      .onClick(() => {
        this.reply(mode);
      })
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(this.kindLabel())
          .fontSize(11)
          .fontColor($r('app.color.accent'))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
          .backgroundColor($r('app.color.background'))
        if (this.item.workspaceTitle !== '') {
          Text(truncate(this.item.workspaceTitle, 24))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        Blank()
        if (this.store.readOnly) {
          Text($r('app.string.ro_badge'))
            .fontSize(11)
            .fontColor($r('app.color.on_accent'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(4)
            .backgroundColor($r('app.color.accent'))
        }
        if (this.item.surfaceId !== '') {
          Text($r('app.string.feed_open_terminal'))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .padding(4)
            .onClick(() => {
              this.onOpenTerminal();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.item.title !== '') {
        Text(this.item.title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
      }

      if (this.isPermission()) {
        if (this.item.toolName !== '') {
          Text(this.item.toolName)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
            .fontFamily('monospace')
            .width('100%')
        }
        if (this.item.toolInput !== '') {
          Text(this.item.toolInput)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .fontFamily('monospace')
            .maxLines(this.expanded ? 60 : 6)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .copyOption(CopyOptions.LocalDevice)
            .width('100%')
          Text(this.expanded ? $r('app.string.feed_collapse') : $r('app.string.feed_expand'))
            .fontSize(12)
            .fontColor($r('app.color.accent'))
            .onClick(() => {
              this.expanded = !this.expanded;
            })
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          this.modeButton($r('app.string.feed_allow_once'), 'once', false)
          this.modeButton($r('app.string.feed_allow_always'), 'always', false)
          this.modeButton($r('app.string.feed_allow_all'), 'all', false)
          this.modeButton($r('app.string.feed_deny'), 'deny', true)
        }
        .width('100%')
      }

      if (this.isQuestion()) {
        if (this.item.questions.length === 0 && this.item.questionPrompt !== '') {
          Text(this.item.questionPrompt)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
        }
        ForEach(this.item.questions, (q: FeedQuestion) => {
          Column({ space: 6 }) {
            if (q.header !== '') {
              Text(q.header)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            if (q.prompt !== '') {
              Text(q.prompt)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
            }
            ForEach(q.options, (o: FeedOption) => {
              Row({ space: 8 }) {
                Text(this.isSelected(o.id) ? '☑' : '☐')
                  .fontSize(16)
                  .fontColor($r('app.color.accent'))
                Column({ space: 2 }) {
                  Text(o.label)
                    .fontSize(13)
                    .fontColor($r('app.color.text_primary'))
                  if (o.description !== '') {
                    Text(o.description)
                      .fontSize(11)
                      .fontColor($r('app.color.text_secondary'))
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .padding(10)
              .borderRadius(8)
              .backgroundColor($r('app.color.background'))
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.toggle(o.id);
              })
            }, (o: FeedOption): string => o.id)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }, (q: FeedQuestion, index: number): string => index.toString())
        Button($r('app.string.feed_submit'), { type: ButtonType.Capsule })
          .height(36)
          .fontSize(13)
          .enabled(!this.sending && !this.store.readOnly && this.selected.length > 0)
          .onClick(() => {
            this.submit();
          })
      }

      if (this.isExitPlan()) {
        if (this.item.planSummary !== '') {
          Text(this.item.planSummary)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          this.modeButton($r('app.string.feed_mode_ultraplan'), 'ultraplan', false)
          this.modeButton($r('app.string.feed_mode_bypass'), 'bypassPermissions', false)
          this.modeButton($r('app.string.feed_mode_auto_accept'), 'autoAccept', false)
          this.modeButton($r('app.string.feed_mode_manual'), 'manual', false)
          this.modeButton($r('app.string.feed_deny'), 'deny', true)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(10)
    .backgroundColor($r('app.color.surface'))
    .alignItems(HorizontalAlign.Start)
  }
}
