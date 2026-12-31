import {
  composeQuestionSelections,
  CUSTOM_ANSWER_ID,
  FeedItem,
  FeedOption,
  FeedQuestion,
  FEED_KIND_EXIT_PLAN,
  FEED_KIND_PERMISSION,
  FEED_KIND_QUESTION,
  QuestionDraft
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
  createdAt: '',
  resolvedAt: '',
  decisionKind: '',
  decisionMode: '',
  decisionFeedback: '',
  decisionSelections: []
};

/** The plan modes the overflow offers besides the primary one; deny is appended as the danger action. */
const PLAN_MODES: string[] = ['ultraplan', 'bypassPermissions', 'autoAccept', 'manual'];

/**
 * One pending agent request: a permission prompt, a question or a plan-mode
 * exit. Buttons follow the official iOS client's hierarchy: one primary
 * action, the rest in an overflow sheet; questions are answered per question
 * (single-select questions are exclusive) and submit wants every question
 * answered.
 */
@ComponentV2
export struct FeedItemCard {
  @Param item: FeedItem = EMPTY_ITEM;
  @Event onOpenTerminal: () => void = (): void => {
  };
  private store: AppStore = AppStore.instance;
  /**
   * One draft per question (parallel to item.questions): picked option ids,
   * and the free text of the custom answer. Choosing an option clears the
   * custom answer; typing one clears the options, as on the Mac's own card.
   */
  @Local drafts: QuestionDraft[] = [];
  @Local expanded: boolean = false;
  @Local sending: boolean = false;
  /** The plan-mode exit's inline feedback ("revise") box. */
  @Local reviseOpen: boolean = false;
  @Local reviseText: string = '';

  aboutToAppear(): void {
    this.syncAnswers();
  }

  @Monitor('item')
  onItemChange(): void {
    this.syncAnswers();
  }

  /** Realigned to the current questions: a replaced item may ask different ones. */
  private syncAnswers(): void {
    if (this.drafts.length !== this.item.questions.length) {
      const rows: QuestionDraft[] = [];
      for (const q of this.item.questions) {
        rows.push({ optionIds: [], customText: '' });
      }
      this.drafts = rows;
    }
  }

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
        await this.store.replyExitPlan(this.item, mode, '');
      } else {
        await this.store.replyPermission(this.item, mode);
      }
    } finally {
      this.sending = false;
    }
  }

  /** "Revise" on a plan exit: stay in plan mode and tell the agent what to change. */
  private async sendRevise(): Promise<void> {
    const text = this.reviseText.trim();
    if (this.sending || text === '') {
      return;
    }
    this.sending = true;
    try {
      await this.store.replyExitPlan(this.item, 'manual', text);
    } finally {
      this.sending = false;
    }
  }

  private pick(questionIndex: number, optionId: string): void {
    const q = this.item.questions[questionIndex];
    if (q === undefined) {
      return;
    }
    const prev = this.drafts[questionIndex] ?? { optionIds: [], customText: '' };
    let ids: string[];
    if (optionId === CUSTOM_ANSWER_ID) {
      // Typing my own answer: the options are let go; the text is kept.
      ids = [CUSTOM_ANSWER_ID];
    } else if (q.multiSelect) {
      ids = prev.optionIds.filter((id: string): boolean => id !== CUSTOM_ANSWER_ID);
      const at = ids.indexOf(optionId);
      if (at >= 0) {
        ids.splice(at, 1);
      } else {
        ids.push(optionId);
      }
    } else {
      // Single-select is exclusive; tapping the choice again takes it back.
      ids = prev.optionIds.length === 1 && prev.optionIds[0] === optionId ? [] : [optionId];
    }
    this.setDraft(questionIndex, { optionIds: ids, customText: prev.customText });
  }

  private setDraft(questionIndex: number, draft: QuestionDraft): void {
    const next = this.drafts.slice();
    next[questionIndex] = draft;
    this.drafts = next;
  }

  private draftFor(questionIndex: number): QuestionDraft {
    return this.drafts[questionIndex] ?? { optionIds: [], customText: '' };
  }

  private isPicked(questionIndex: number, optionId: string): boolean {
    return this.draftFor(questionIndex).optionIds.indexOf(optionId) >= 0;
  }

  /** Choosing to type an answer clears the options; typing keeps that choice. */
  private editCustom(questionIndex: number, text: string): void {
    const prev = this.draftFor(questionIndex);
    this.setDraft(questionIndex, { optionIds: [CUSTOM_ANSWER_ID], customText: text });
  }

  /** True when every question has an answer, so submit may fire. */
  private allAnswered(): boolean {
    return composeQuestionSelections(this.item.questions, this.drafts) !== null;
  }

  private async submit(): Promise<void> {
    const selections = composeQuestionSelections(this.item.questions, this.drafts);
    if (this.sending || selections === null) {
      return;
    }
    this.sending = true;
    try {
      await this.store.replyQuestion(this.item, selections);
    } finally {
      this.sending = false;
    }
  }

  /** The mode the plan-exit's primary button applies: the agent's own choice. */
  private primaryPlanMode(): string {
    return PLAN_MODES.indexOf(this.item.defaultMode) >= 0 ? this.item.defaultMode : 'ultraplan';
  }

  private planModeLabel(mode: string): Resource {
    if (mode === 'ultraplan') {
      return $r('app.string.feed_mode_ultraplan');
    }
    if (mode === 'bypassPermissions') {
      return $r('app.string.feed_mode_bypass');
    }
    if (mode === 'autoAccept') {
      return $r('app.string.feed_mode_auto_accept');
    }
    return $r('app.string.feed_mode_manual');
  }

  /** The overflow actions: permission modes or plan modes, deny kept last. */
  private overflowModes(): string[] {
    if (this.isPermission()) {
      return ['all', 'bypass', 'deny'];
    }
    const primary = this.primaryPlanMode();
    const rest: string[] = [];
    for (const m of PLAN_MODES) {
      if (m !== primary) {
        rest.push(m);
      }
    }
    rest.push('deny');
    return rest;
  }

  private overflowModeLabel(mode: string): Resource {
    if (mode === 'all') {
      return $r('app.string.feed_allow_all');
    }
    if (mode === 'bypass') {
      return $r('app.string.feed_mode_bypass');
    }
    return this.planModeLabel(mode);
  }

  private openOverflow(): void {
    const sheets: SheetInfo[] = [];
    for (const m of this.overflowModes()) {
      sheets.push({
        title: this.overflowModeLabel(m),
        action: (): void => {
          this.reply(m);
        }
      });
    }
    this.getUIContext().showActionSheet({
      title: this.kindLabel(),
      message: this.item.title,
      sheets: sheets,
      confirm: {
        value: $r('app.string.home_cancel'),
        action: (): void => {
        }
      }
    });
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

  /** The one main action of the card, in the accent color. */
  @Builder
  primaryButton(label: Resource, action: () => void) {
    Button(label, { type: ButtonType.Capsule })
      .height(34)
      .fontSize(13)
      .fontColor($r('app.color.on_accent'))
      .backgroundColor($r('app.color.accent'))
      .margin({ right: 8, bottom: 4 })
      .enabled(!this.sending && !this.store.readOnly)
      .onClick(() => {
        action();
      })
  }

  /** Toggles the plan-exit's inline feedback box. */
  @Builder
  reviseButton() {
    Button($r('app.string.feed_revise'), { type: ButtonType.Capsule })
      .height(34)
      .fontSize(13)
      .fontColor($r('app.color.text_primary'))
      .backgroundColor($r('app.color.background'))
      .margin({ right: 8, bottom: 4 })
      .enabled(!this.sending && !this.store.readOnly)
      .onClick(() => {
        this.reviseOpen = !this.reviseOpen;
      })
  }

  /** Opens the overflow sheet. */
  @Builder
  overflowButton() {
    Button($r('app.string.feed_more'), { type: ButtonType.Capsule })
      .height(34)
      .fontSize(13)
      .fontColor($r('app.color.text_primary'))
      .backgroundColor($r('app.color.background'))
      .margin({ bottom: 4 })
      .enabled(!this.sending && !this.store.readOnly)
      .onClick(() => {
        this.openOverflow();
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
        // The title takes the room that is left, so in English — where the kind
        // label, "Read-only" and "Open terminal" are longer than in Chinese —
        // it is the title that gives way, never the links on the right.
        if (this.item.workspaceTitle !== '') {
          Text(truncate(this.item.workspaceTitle, 24))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Blank()
        }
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
          this.primaryButton($r('app.string.feed_allow_once'), (): void => {
            this.reply('once');
          })
          this.modeButton($r('app.string.feed_allow_always'), 'always', false)
          this.modeButton($r('app.string.feed_deny'), 'deny', true)
          this.overflowButton()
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
        ForEach(this.item.questions, (q: FeedQuestion, qi: number) => {
          Column({ space: 6 }) {
            Row({ space: 6 }) {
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
                  .layoutWeight(1)
              }
              if (this.draftFor(qi).optionIds.length > 0) {
                Text('✓')
                  .fontSize(13)
                  .fontColor($r('app.color.status_ok'))
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            ForEach(q.options, (o: FeedOption) => {
              Row({ space: 8 }) {
                Text(optionGlyph(q, this.isPicked(qi, o.id)))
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
                this.pick(qi, o.id);
              })
            }, (o: FeedOption): string => o.id)
            // "Other": type the answer instead of picking one, like the official app's custom answer.
            Row({ space: 8 }) {
              Text(optionGlyph(q, this.isPicked(qi, CUSTOM_ANSWER_ID)))
                .fontSize(16)
                .fontColor($r('app.color.accent'))
              TextInput({ text: this.draftFor(qi).customText, placeholder: $r('app.string.feed_custom_answer') })
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.background'))
                .borderRadius(8)
                .enabled(!this.store.readOnly)
                .onChange((value: string) => {
                  this.editCustom(qi, value);
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }, (q: FeedQuestion, qi: number): string => qi.toString())
        Button($r('app.string.feed_submit'), { type: ButtonType.Capsule })
          .height(36)
          .fontSize(13)
          .enabled(!this.sending && !this.store.readOnly && this.allAnswered())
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
          this.primaryButton(this.planModeLabel(this.primaryPlanMode()), (): void => {
            this.reply(this.primaryPlanMode());
          })
          this.reviseButton()
          this.overflowButton()
        }
        .width('100%')
        if (this.reviseOpen) {
          TextInput({ text: this.reviseText, placeholder: $r('app.string.feed_revise_hint') })
            .width('100%')
            .height(40)
            .fontSize(14)
            .onChange((value: string) => {
              this.reviseText = value;
            })
          Button($r('app.string.feed_submit'), { type: ButtonType.Capsule })
            .height(34)
            .fontSize(13)
            .enabled(!this.sending && !this.store.readOnly && this.reviseText.trim() !== '')
            .onClick(() => {
              this.sendRevise();
            })
        }
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(10)
    .backgroundColor($r('app.color.surface'))
    .alignItems(HorizontalAlign.Start)
  }
}

/** ◉/○ for single-select questions, ☑/☐ for multi-select ones. */
function optionGlyph(q: FeedQuestion, picked: boolean): string {
  if (q.multiSelect) {
    return picked ? '☑' : '☐';
  }
  return picked ? '◉' : '○';
}
