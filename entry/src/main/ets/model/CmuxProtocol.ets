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
    scrollbackRows: asNumber(rec['scrollback_rows'])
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
  terminals: WorkspaceTerminal[];
}

export interface WorkspaceListResult {
  workspaces: Workspace[];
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

function decodeWorkspace(rec: JsonRecord): Workspace {
  const terminals: WorkspaceTerminal[] = [];
  for (const t of recordList(rec['terminals'])) {
    const terminal: WorkspaceTerminal = {
      surfaceId: asString(t['surface_id']),
      title: asString(t['title'])
    };
    if (terminal.surfaceId !== '') {
      terminals.push(terminal);
    }
  }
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
    terminals: terminals
  };
  return ws;
}

/** Decodes mobile.workspace.list, which also carries the host status. */
export function decodeWorkspaceList(result: Object | null | undefined): WorkspaceListResult {
  const out: WorkspaceListResult = { workspaces: [], hostStatus: null };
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
  out.hostStatus = decodeHostStatus(rec['host_status']);
  return out;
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
}

export const FEED_KIND_PERMISSION: string = 'permissionRequest';
export const FEED_KIND_QUESTION: string = 'question';
export const FEED_KIND_EXIT_PLAN: string = 'exitPlan';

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

/** cmux size-limits tool_input and may send it as an object or a string. */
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

/** Decodes feed.list; only pending, actionable items are returned. */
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
      createdAt: asString(it['created_at'])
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
