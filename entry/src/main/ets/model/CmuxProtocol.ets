import {
  asBool,
  asNumber,
  asOptString,
  asRecord,
  asString,
  numberList,
  recordList,
  stringList,
  JsonRecord
} from '../common/Json';

// ---------------------------------------------------------------------------
// Terminal render grid (cmux.render-grid.v1), delivered by mobile.terminal.replay
// ---------------------------------------------------------------------------

export interface GridStyle {
  id: number;
  foreground: string | null;
  background: string | null;
  bold: boolean;
  faint: boolean;
  italic: boolean;
  underline: boolean;
  blink: boolean;
  inverse: boolean;
  invisible: boolean;
  strikethrough: boolean;
  overline: boolean;
}

export interface GridSpan {
  row: number;
  column: number;
  styleId: number;
  text: string;
}

export interface GridCursor {
  row: number;
  column: number;
  visible: boolean;
}

export interface RenderGrid {
  surfaceId: string;
  columns: number;
  rows: number;
  full: boolean;
  styles: GridStyle[];
  rowSpans: GridSpan[];
  clearedRows: number[];
  cursor: GridCursor | null;
  renderEpoch: string;
  renderRevision: number;
  stateSeq: number;
  foreground: string | null;
  background: string | null;
  activeScreen: string;
  anchor: string;
  historyRows: number;
  scrollbackRows: number;
  /**
   * The history rows above the screen, only in a frame fetched with
   * max_scrollback_rows > 0: row 0..<scrollbackRows, oldest first (a live
   * poll carries 0 and this is empty).
   */
  scrollbackSpans: GridSpan[];
}

function decodeStyle(rec: JsonRecord): GridStyle {
  const style: GridStyle = {
    id: asNumber(rec['id']),
    foreground: asOptString(rec['foreground']),
    background: asOptString(rec['background']),
    bold: asBool(rec['bold']),
    faint: asBool(rec['faint']),
    italic: asBool(rec['italic']),
    underline: asBool(rec['underline']),
    blink: asBool(rec['blink']),
    inverse: asBool(rec['inverse']),
    invisible: asBool(rec['invisible']),
    strikethrough: asBool(rec['strikethrough']),
    overline: asBool(rec['overline'])
  };
  return style;
}

function decodeSpans(value: Object | null | undefined): GridSpan[] {
  const out: GridSpan[] = [];
  for (const rec of recordList(value)) {
    const span: GridSpan = {
      row: asNumber(rec['row']),
      column: asNumber(rec['column']),
      styleId: asNumber(rec['style_id']),
      text: asString(rec['text'])
    };
    out.push(span);
  }
  return out;
}

/** Decodes a render grid; returns null when the payload is not usable. */
export function decodeRenderGrid(value: Object | null | undefined): RenderGrid | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const columns = asNumber(rec['columns']);
  const rows = asNumber(rec['rows']);
  if (columns <= 0 || rows <= 0) {
    return null;
  }
  const styles: GridStyle[] = [];
  for (const s of recordList(rec['styles'])) {
    styles.push(decodeStyle(s));
  }
  const cursorRec = asRecord(rec['cursor']);
  let cursor: GridCursor | null = null;
  if (cursorRec !== null) {
    const c: GridCursor = {
      row: asNumber(cursorRec['row']),
      column: asNumber(cursorRec['column']),
      visible: asBool(cursorRec['visible'])
    };
    cursor = c;
  }
  const grid: RenderGrid = {
    surfaceId: asString(rec['surface_id']),
    columns: columns,
    rows: rows,
    full: asBool(rec['full']),
    styles: styles,
    rowSpans: decodeSpans(rec['row_spans']),
    clearedRows: numberList(rec['cleared_rows']),
    cursor: cursor,
    renderEpoch: asString(rec['render_epoch']),
    renderRevision: asNumber(rec['render_revision']),
    stateSeq: asNumber(rec['state_seq']),
    foreground: asOptString(rec['terminal_foreground']),
    background: asOptString(rec['terminal_background']),
    activeScreen: asString(rec['active_screen']),
    anchor: asString(rec['anchor']),
    historyRows: asNumber(rec['history_rows']),
    scrollbackRows: asNumber(rec['scrollback_rows']),
    scrollbackSpans: decodeSpans(rec['scrollback_spans'])
  };
  return grid;
}

/** Extracts the render grid from a mobile.terminal.replay result. */
export function decodeReplay(result: Object | null | undefined): RenderGrid | null {
  const rec = asRecord(result);
  if (rec === null) {
    return null;
  }
  return decodeRenderGrid(rec['render_grid']);
}

// ---------------------------------------------------------------------------
// Host status and workspaces (mobile.host.status / mobile.workspace.list)
// ---------------------------------------------------------------------------

export interface HostStatus {
  macDisplayName: string;
  macAppVersion: string;
  terminalFidelity: string;
  workspaceCount: number;
  capabilities: string[];
}

export interface WorkspaceTerminal {
  surfaceId: string;
  title: string;
  /** The terminal the Mac has focused; the one to open first. */
  isFocused: boolean;
}

/**
 * A surface of a workspace that is not a terminal (a browser pane, a todo
 * list, …): the phone cannot draw it, but can ask the Mac to bring it forward.
 */
export interface WorkspaceSurface {
  surfaceId: string;
  /** terminal, browser, markdown, todo, … as the Mac names it. */
  kind: string;
  title: string;
  /** A todo surface's checklist snapshot; null on every other surface. */
  todo: TodoSnapshot | null;
}

/** One checklist item of a todo surface (cmux MobileTodoItem). */
export interface TodoItem {
  id: string;
  text: string;
  /** pending | in_progress | completed (cmux MobileTodoItemState). */
  state: string;
  /** user | agent. */
  origin: string;
}

/**
 * The checklist snapshot riding on a todo surface (cmux MobileTodoSnapshot):
 * the workspace's status lane, whether it hides the lane, and the items in
 * the Mac's storage order.
 */
export interface TodoSnapshot {
  /** todo | working | needs-attention | review | done (cmux MobileTodoStatus). */
  status: string;
  statusHidden: boolean;
  items: TodoItem[];
}

/** No snapshot: surfaces without one decode their todo to this. */
export const NO_TODO: TodoSnapshot = { status: '', statusHidden: false, items: [] };

/** One row of notification.list (the payload of ControlCommandCoordinator+Notification). */
export interface NotificationItem {
  id: string;
  workspaceId: string;
  surfaceId: string;
  title: string;
  subtitle: string;
  body: string;
  /** The Mac tab's title, when the notification carries one. */
  tabTitle: string;
  /** created_at is an ISO 8601 string on the wire, parsed to ms here. */
  createdAtMs: number;
  isRead: boolean;
}

export interface WorkspaceGroup {
  id: string;
  name: string;
  /** The Mac sidebar's collapse state. The phone only uses it as the first-seen seed of its own. */
  isCollapsed: boolean;
  /** The group's own pin; the header shows it, rows only their workspace's. */
  isPinned: boolean;
  /** No members: hidden on the phone. The anchor id is then a placeholder equal to the group id. */
  isEmpty: boolean;
  /** The workspace the header stands for — never a workspace id when the group is empty. */
  anchorWorkspaceId: string;
  /** Members in the Mac sidebar's order, the anchor included. */
  memberWorkspaceIds: string[];
}

export interface Workspace {
  id: string;
  title: string;
  isSelected: boolean;
  isPinned: boolean;
  hasUnread: boolean;
  unreadCount: number;
  lastActivityAt: number;
  preview: string;
  currentDirectory: string;
  /** Empty when the workspace is not in a group. */
  groupId: string;
  terminals: WorkspaceTerminal[];
  /** The workspace's surfaces that are not terminals, in the Mac's order. */
  macSurfaces: WorkspaceSurface[];
}

export interface WorkspaceListResult {
  workspaces: Workspace[];
  groups: WorkspaceGroup[];
  /** The local socket's answer carries none (hello does), so this is usually null. */
  hostStatus: HostStatus | null;
}

export function decodeHostStatus(value: Object | null | undefined): HostStatus | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const status: HostStatus = {
    macDisplayName: asString(rec['mac_display_name']),
    macAppVersion: asString(rec['mac_app_version']),
    terminalFidelity: asString(rec['terminal_fidelity']),
    workspaceCount: asNumber(rec['workspace_count']),
    capabilities: stringList(rec['capabilities'])
  };
  return status;
}

/**
 * The terminals of a workspace. In cmux's workspace list a terminal's id is
 * "id" (surfaces[] calls the same thing "surface_id"), and it is what
 * mobile.terminal.replay takes as surface_id.
 */
function decodeTerminals(value: Object | null | undefined): WorkspaceTerminal[] {
  const out: WorkspaceTerminal[] = [];
  for (const t of recordList(value)) {
    const surfaceId: string = asOptString(t['surface_id']) ?? asString(t['id']);
    const terminal: WorkspaceTerminal = {
      surfaceId: surfaceId,
      title: asString(t['title']),
      isFocused: asBool(t['is_focused'])
    };
    if (terminal.surfaceId !== '') {
      out.push(terminal);
    }
  }
  return out;
}

/**
 * The workspace's non-terminal surfaces, from surfaces[]. Terminals are left
 * out: terminals[] already lists them, with the id replay takes. A todo
 * surface carries its checklist snapshot right on the surface record.
 */
function decodeMacSurfaces(value: Object | null | undefined): WorkspaceSurface[] {
  const out: WorkspaceSurface[] = [];
  for (const s of recordList(value)) {
    const kind: string = asString(s['kind']);
    if (kind === 'terminal') {
      continue;
    }
    const surface: WorkspaceSurface = {
      surfaceId: asString(s['surface_id']),
      kind: kind,
      title: asString(s['title']),
      todo: decodeTodoSnapshot(s['todo'])
    };
    if (surface.surfaceId !== '') {
      out.push(surface);
    }
  }
  return out;
}

/** The checklist snapshot of a todo surface; surfaces without one decode to NO_TODO. */
export function decodeTodoSnapshot(value: Object | null | undefined): TodoSnapshot | null {
  if (value === null || value === undefined) {
    return null;
  }
  const rec = value as JsonRecord;
  const items: TodoItem[] = [];
  for (const it of recordList(rec['items'])) {
    const item: TodoItem = {
      id: asString(it['id']),
      text: asString(it['text']),
      state: asString(it['state']),
      origin: asString(it['origin'])
    };
    items.push(item);
  }
  const snapshot: TodoSnapshot = {
    status: asString(rec['status']),
    statusHidden: asBool(rec['status_hidden']),
    items: items
  };
  return snapshot;
}

/**
 * notification.list's rows (ControlCommandCoordinator+Notification). The
 * created_at is an ISO 8601 string, not the workspace list's epoch seconds;
 * parsed to ms here for the day grouping and row times.
 */
export function decodeNotificationList(value: Object | null | undefined): NotificationItem[] {
  const out: NotificationItem[] = [];
  if (value === null || value === undefined) {
    return out;
  }
  const rec = value as JsonRecord;
  for (const n of recordList(rec['notifications'])) {
    const parsed = new Date(asString(n['created_at'])).getTime();
    const item: NotificationItem = {
      id: asString(n['id']),
      workspaceId: asString(n['workspace_id']),
      surfaceId: asString(n['surface_id']),
      title: asString(n['title']),
      subtitle: asString(n['subtitle']),
      body: asString(n['body']),
      tabTitle: asString(n['tab_title']),
      createdAtMs: Number.isNaN(parsed) ? 0 : parsed,
      isRead: asBool(n['is_read'])
    };
    out.push(item);
  }
  return out;
}

function decodeGroups(value: Object | null | undefined): WorkspaceGroup[] {
  const out: WorkspaceGroup[] = [];
  for (const g of recordList(value)) {
    const group: WorkspaceGroup = {
      id: asString(g['id']),
      name: asString(g['name']),
      isCollapsed: asBool(g['is_collapsed']),
      isPinned: asBool(g['is_pinned']),
      isEmpty: asBool(g['is_empty']),
      anchorWorkspaceId: asString(g['anchor_workspace_id']),
      memberWorkspaceIds: stringList(g['member_workspace_ids'])
    };
    out.push(group);
  }
  return out;
}

function decodeWorkspace(rec: JsonRecord): Workspace {
  const ws: Workspace = {
    id: asString(rec['id']),
    title: asString(rec['title']),
    isSelected: asBool(rec['is_selected']),
    isPinned: asBool(rec['is_pinned']),
    hasUnread: asBool(rec['has_unread']),
    unreadCount: asNumber(rec['unread_count']),
    lastActivityAt: asNumber(rec['last_activity_at']),
    preview: asString(rec['preview']),
    currentDirectory: asString(rec['current_directory']),
    groupId: asString(rec['group_id']),
    terminals: decodeTerminals(rec['terminals']),
    macSurfaces: decodeMacSurfaces(rec['surfaces'])
  };
  return ws;
}

/**
 * The terminal surface.split just created, from its answer ({surface_id,
 * workspace_id, pane_id, …} in cmux v0.65.2.2). Empty when the answer carries
 * none, so the caller keeps the terminal it is on.
 */
export function decodeSplitSurface(result: Object | null | undefined): string {
  const rec = asRecord(result);
  return rec === null ? '' : asString(rec['surface_id']);
}

/**
 * The text surface.read_text returned: plain text with the visible screen,
 * plus the scrollback the request asked for. The answer also carries a base64
 * copy of the same bytes; the text is enough.
 */
export function decodeSurfaceText(result: Object | null | undefined): string {
  const rec = asRecord(result);
  return rec === null ? '' : asString(rec['text']);
}

/** Decodes mobile.workspace.list. The local socket's answer carries no host status; hello does. */
export function decodeWorkspaceList(result: Object | null | undefined): WorkspaceListResult {
  const out: WorkspaceListResult = { workspaces: [], groups: [], hostStatus: null };
  const rec = asRecord(result);
  if (rec === null) {
    return out;
  }
  for (const w of recordList(rec['workspaces'])) {
    const ws = decodeWorkspace(w);
    if (ws.id !== '') {
      out.workspaces.push(ws);
    }
  }
  out.groups = decodeGroups(rec['groups']);
  out.hostStatus = decodeHostStatus(rec['host_status']);
  return out;
}

/** The terminal to open in a workspace: the one the Mac has focused, else the first. */
export function primaryTerminal(ws: Workspace | null): WorkspaceTerminal | null {
  if (ws === null || ws.terminals.length === 0) {
    return null;
  }
  for (const t of ws.terminals) {
    if (t.isFocused) {
      return t;
    }
  }
  return ws.terminals[0];
}

// ---------------------------------------------------------------------------
// Agent workstream feed (feed.list): permission requests, questions, plan modes
// ---------------------------------------------------------------------------

export interface FeedOption {
  id: string;
  label: string;
  description: string;
}

export interface FeedQuestion {
  id: string;
  multiSelect: boolean;
  header: string;
  prompt: string;
  options: FeedOption[];
}

export interface FeedItem {
  id: string;
  kind: string;
  /** pending | resolved | expired | telemetry; a timeline keeps the resolved and expired rows too. */
  status: string;
  title: string;
  requestId: string;
  toolName: string;
  toolInput: string;
  workspaceId: string;
  surfaceId: string;
  workspaceTitle: string;
  surfaceTitle: string;
  questions: FeedQuestion[];
  questionPrompt: string;
  questionMultiSelect: boolean;
  defaultMode: string;
  planSummary: string;
  createdAt: string;
  /** When a resolved or expired row was decided or timed out (ISO 8601); '' while pending. */
  resolvedAt: string;
  /** What it was decided with, for a resolved row: kind permission | exit_plan | question. */
  decisionKind: string;
  /** The permission or plan mode it was decided with; '' for a question. */
  decisionMode: string;
  /** The revise text of an exit plan that was sent back. */
  decisionFeedback: string;
  /** The answers a question got, one per question. */
  decisionSelections: string[];
}

export const FEED_KIND_PERMISSION: string = 'permissionRequest';
export const FEED_KIND_QUESTION: string = 'question';
export const FEED_KIND_EXIT_PLAN: string = 'exitPlan';

/** What a settled row says, as the official app's inline conclusion line; see conclusionLabel. */
export const CONCLUSION_EXPIRED: string = 'expired';
export const CONCLUSION_ONCE: string = 'once';
export const CONCLUSION_ALWAYS: string = 'always';
export const CONCLUSION_ALL: string = 'all';
export const CONCLUSION_BYPASS: string = 'bypass';
export const CONCLUSION_DENIED: string = 'denied';
export const CONCLUSION_REVISED: string = 'revised';
export const CONCLUSION_APPROVED: string = 'approved';
export const CONCLUSION_ANSWERED: string = 'answered';

/**
 * How a settled row reads: an expired request, or the decision it got. A
 * permission's modes map to their own words; a plan that went back with
 * revise text was revised, otherwise approved or denied; a question was
 * answered. '' while the row is still pending.
 */
export function conclusionOf(item: FeedItem): string {
  if (item.status === 'expired') {
    return CONCLUSION_EXPIRED;
  }
  if (item.status !== 'resolved') {
    return '';
  }
  if (item.decisionKind === 'question') {
    return CONCLUSION_ANSWERED;
  }
  if (item.decisionMode === 'deny') {
    return CONCLUSION_DENIED;
  }
  if (item.decisionKind === 'exit_plan') {
    return item.decisionFeedback !== '' ? CONCLUSION_REVISED : CONCLUSION_APPROVED;
  }
  if (item.decisionMode === 'once') {
    return CONCLUSION_ONCE;
  }
  if (item.decisionMode === 'always') {
    return CONCLUSION_ALWAYS;
  }
  if (item.decisionMode === 'all') {
    return CONCLUSION_ALL;
  }
  if (item.decisionMode === 'bypass') {
    return CONCLUSION_BYPASS;
  }
  return CONCLUSION_APPROVED;
}

function decodeQuestions(value: Object | null | undefined): FeedQuestion[] {
  const out: FeedQuestion[] = [];
  for (const q of recordList(value)) {
    const options: FeedOption[] = [];
    for (const o of recordList(q['options'])) {
      const option: FeedOption = {
        id: asString(o['id']),
        label: asString(o['label']),
        description: asString(o['description'])
      };
      options.push(option);
    }
    const question: FeedQuestion = {
      id: asString(q['id']),
      multiSelect: asBool(q['multi_select']),
      header: asString(q['header']),
      prompt: asString(q['prompt']),
      options: options
    };
    out.push(question);
  }
  return out;
}

/** feed.list always sends tool_input as JSON text (over 8000 chars it is cut and marked); the object form is only tolerated. */
function toolInputText(value: Object | null | undefined): string {
  if (value === null || value === undefined) {
    return '';
  }
  if (typeof value === 'string') {
    return value as string;
  }
  try {
    return JSON.stringify(value);
  } catch (e) {
    return '';
  }
}

/** One question's answer as the user drafted it: picked option ids, or free text (which wins when set). */
export interface QuestionDraft {
  optionIds: string[];
  customText: string;
}

/**
 * The selections feed.question.reply takes, as cmux's own card and the
 * official app build them (FeedPanelView.composedAnswers,
 * AgentFeedQuestionAnswerBuilder): one string per question in order — the
 * trimmed free text when the custom answer is chosen, else the picked
 * options' labels joined with ", " in the options' own order. Returns null
 * unless every question is answered, so nothing half-done is ever sent.
 */
export function composeQuestionSelections(questions: FeedQuestion[], drafts: QuestionDraft[]): string[] | null {
  if (questions.length === 0) {
    return null;
  }
  const out: string[] = [];
  for (let i = 0; i < questions.length; i++) {
    const q = questions[i];
    const draft = drafts[i];
    const text = draft === undefined ? '' : draft.customText.trim();
    if (draft !== undefined && draft.optionIds.indexOf(CUSTOM_ANSWER_ID) >= 0) {
      if (text === '') {
        return null;
      }
      out.push(text);
      continue;
    }
    const labels: string[] = [];
    for (const o of q.options) {
      if (draft !== undefined && draft.optionIds.indexOf(o.id) >= 0) {
        labels.push(o.label);
      }
    }
    if (labels.length === 0) {
      return null;
    }
    out.push(labels.join(', '));
  }
  return out;
}

/** Stands for "type my own answer" in a draft's option ids (the Mac's own card does the same). */
export const CUSTOM_ANSWER_ID: string = '__custom__';

/**
 * Decodes feed.list: the actionable kinds it carries. With pending_only (the
 * badge and the pending list) that is only what awaits an answer; without it,
 * the whole timeline, resolved and expired rows included, each with what it
 * was decided.
 */
export function decodeFeedList(result: Object | null | undefined): FeedItem[] {
  const out: FeedItem[] = [];
  const rec = asRecord(result);
  if (rec === null) {
    return out;
  }
  for (const it of recordList(rec['items'])) {
    const kind = asString(it['kind']);
    if (kind !== FEED_KIND_PERMISSION && kind !== FEED_KIND_QUESTION && kind !== FEED_KIND_EXIT_PLAN) {
      continue;
    }
    const decision = asRecord(it['decision']);
    const item: FeedItem = {
      id: asString(it['id']),
      kind: kind,
      status: asString(it['status']),
      title: asString(it['title']),
      requestId: asString(it['request_id']),
      toolName: asString(it['tool_name']),
      toolInput: toolInputText(it['tool_input']),
      workspaceId: asString(it['workspace_id']),
      surfaceId: asString(it['surface_id']),
      workspaceTitle: asString(it['workspace_title']),
      surfaceTitle: asString(it['surface_title']),
      questions: decodeQuestions(it['questions']),
      questionPrompt: asString(it['question_prompt']),
      questionMultiSelect: asBool(it['question_multi_select']),
      defaultMode: asString(it['default_mode']),
      planSummary: asString(it['plan_summary']),
      createdAt: asString(it['created_at']),
      resolvedAt: asString(it['resolved_at']),
      decisionKind: decision === null ? '' : asString(decision['kind']),
      decisionMode: decision === null ? '' : asString(decision['mode']),
      decisionFeedback: decision === null ? '' : asString(decision['feedback']),
      decisionSelections: decision === null ? [] : stringList(decision['selections'])
    };
    if (item.requestId !== '') {
      out.push(item);
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// events.stream frames relayed by the gateway
// ---------------------------------------------------------------------------

export interface CmuxEvent {
  seq: number;
  name: string;
  category: string;
  workspaceId: string | null;
  surfaceId: string | null;
}

export function decodeEvent(rec: JsonRecord): CmuxEvent | null {
  if (asString(rec['type']) !== 'event') {
    return null;
  }
  const ev: CmuxEvent = {
    seq: asNumber(rec['seq']),
    name: asString(rec['name']),
    category: asString(rec['category']),
    workspaceId: asOptString(rec['workspace_id']),
    surfaceId: asOptString(rec['surface_id'])
  };
  return ev;
}

// ---------------------------------------------------------------------------
// Read-only pairings
// ---------------------------------------------------------------------------

const READ_ONLY_METHODS: string[] = [
  'mobile.host.status', 'mobile.workspace.list', 'feed.list', 'surface.read_text', 'notification.list'
];

/**
 * Whether a read-only pairing may send this request. A read-only pairing never
 * changes anything on the Mac: it does not select workspaces, type, answer
 * approvals, manage workspaces, or report a viewport (that would re-lay the
 * terminal out on the Mac). Pure logic, so it is unit-tested.
 */
export function allowsReadOnly(method: string, params: Object | null | undefined): boolean {
  if (method.startsWith('gateway.')) {
    return true;
  }
  if (READ_ONLY_METHODS.indexOf(method) >= 0) {
    return true;
  }
  if (method === 'mobile.terminal.replay') {
    const rec = asRecord(params);
    return rec === null || asString(rec['client_id']) === '';
  }
  return false;
}
