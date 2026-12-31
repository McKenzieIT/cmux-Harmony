import { relativeTime, truncate } from '../common/Format';
import { conclusionOf, CONCLUSION_ALL, CONCLUSION_ANSWERED, CONCLUSION_ALWAYS, CONCLUSION_APPROVED, CONCLUSION_BYPASS, CONCLUSION_DENIED, CONCLUSION_EXPIRED, CONCLUSION_ONCE, CONCLUSION_REVISED, FeedItem, FEED_KIND_EXIT_PLAN, FEED_KIND_PERMISSION, FEED_KIND_QUESTION } from '../model/CmuxProtocol';

/** ISO 8601 as cmux sends it (UTC, fractional seconds) to epoch seconds; 0 when it cannot be read. */
function epochSeconds(iso: string): number {
  const ms = Date.parse(iso);
  return isNaN(ms) ? 0 : Math.floor(ms / 1000);
}

/**
 * A row of the approvals timeline that no longer waits for anything: it was
 * answered, or it expired before it was. It keeps its place in the timeline
 * with its conclusion, as on the official app (an hourglass for an expired
 * one), instead of vanishing the moment it is settled.
 */
@ComponentV2
export struct FeedSettledRow {
  @Param item: FeedItem | null = null;
  @Event onOpenTerminal: () => void = (): void => {
  };

  private kindLabel(): Resource {
    const item = this.item;
    if (item === null) {
      return $r('app.string.feed_permission');
    }
    if (item.kind === FEED_KIND_QUESTION) {
      return $r('app.string.feed_question');
    }
    return item.kind === FEED_KIND_EXIT_PLAN ? $r('app.string.feed_exit_plan') : $r('app.string.feed_permission');
  }

  private titleText(): string {
    const item = this.item;
    if (item === null) {
      return '';
    }
    if (item.kind === FEED_KIND_QUESTION) {
      return item.questions.length > 0 && item.questions[0].header !== '' ? item.questions[0].header : item.questionPrompt;
    }
    if (item.kind === FEED_KIND_EXIT_PLAN) {
      return item.planSummary;
    }
    return item.toolName !== '' ? item.toolName : item.title;
  }

  /** The conclusion line: what it was decided, or that it expired. */
  private conclusion(): Resource {
    const item = this.item;
    const c = item === null ? '' : conclusionOf(item);
    switch (c) {
      case CONCLUSION_EXPIRED:
        return $r('app.string.feed_conclusion_expired');
      case CONCLUSION_ONCE:
        return $r('app.string.feed_conclusion_once');
      case CONCLUSION_ALWAYS:
        return $r('app.string.feed_conclusion_always');
      case CONCLUSION_ALL:
        return $r('app.string.feed_conclusion_all');
      case CONCLUSION_BYPASS:
        return $r('app.string.feed_conclusion_bypass');
      case CONCLUSION_DENIED:
        return $r('app.string.feed_conclusion_deny');
      case CONCLUSION_REVISED:
        return $r('app.string.feed_conclusion_revised');
      case CONCLUSION_ANSWERED:
        return $r('app.string.feed_conclusion_answered');
      case CONCLUSION_APPROVED:
        return $r('app.string.feed_conclusion_approved');
      default:
        return $r('app.string.feed_conclusion_approved');
    }
  }

  /** An expired request shows the hourglass; a denied one a cross; the rest a tick. */
  private mark(): string {
    const item = this.item;
    if (item === null) {
      return '✓';
    }
    const c = conclusionOf(item);
    if (c === CONCLUSION_EXPIRED) {
      return '⌛';
    }
    return c === CONCLUSION_DENIED ? '✕' : '✓';
  }

  build() {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(this.kindLabel())
            .fontSize(10)
            .fontColor($r('app.color.text_secondary'))
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(4)
            .backgroundColor($r('app.color.background'))
          if (this.item !== null && this.item.workspaceTitle !== '') {
            Text(truncate(this.item.workspaceTitle, 24))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          Blank()
          Text(relativeTime(epochSeconds(this.item === null ? '' : this.item.resolvedAt !== '' ? this.item.resolvedAt : this.item.createdAt)))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        if (this.titleText() !== '') {
          Text(truncate(this.titleText(), 160))
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Row({ space: 6 }) {
          Text(this.mark())
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
          Text(this.conclusion())
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
          if (this.item !== null && this.item.decisionFeedback !== '') {
            // A plan sent back says why, as the Mac's card shows the reason.
            Text(truncate(this.item.decisionFeedback, 120))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.item !== null && this.item.surfaceId !== '') {
        Button($r('app.string.feed_open_terminal'), { type: ButtonType.Capsule })
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.background'))
          .onClick(() => {
            this.onOpenTerminal();
          })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor($r('app.color.surface'))
    .borderRadius(10)
    .opacity(0.72)
    .alignItems(VerticalAlign.Center)
  }
}
