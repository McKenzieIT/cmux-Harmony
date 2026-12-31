import { common } from '@kit.AbilityKit';
import { Log } from '../common/Logger';
import { CmuxApi } from '../core/cmux/CmuxApi';
import { ConnState, CmuxConnection, RpcResult, UpstreamState } from '../core/cmux/CmuxConnection';
import { GroupCollapseStore } from '../core/GroupCollapseStore';
import { PairingInfo } from '../core/pairing/PairingLink';
import { PairingStore } from '../core/pairing/PairingStore';
import { PeriodicPoller } from '../core/Poller';
import { DEFAULT_FIT, DEFAULT_FONT, DEFAULT_PHONE, DisplaySettings, DisplayStore } from '../core/terminal/DisplayStore';
import { KeyLayoutEntry, resolveLayout } from '../core/terminal/KeyBar';
import {
  CmuxEvent,
  decodeFeedList,
  decodeHostStatus,
  decodeNotificationList,
  decodeSplitSurface,
  decodeSurfaceText,
  decodeWorkspaceList,
  FeedItem,
  HostStatus,
  NotificationItem,
  primaryTerminal,
  Workspace,
  WorkspaceGroup
} from '../model/CmuxProtocol';
import {
  filterIsActive,
  filterWorkspaceSections,
  projectWorkspaceSections,
  WorkspaceFilter,
  WorkspaceSection
} from '../model/WorkspaceSections';

const WORKSPACE_IDLE_MS: number = 10000;
const FEED_POLL_MS: number = 1500;
/** The whole feed timeline is bigger than the pending list, so it is refetched less often, and only while shown. */
const TIMELINE_POLL_MS: number = 5000;
const TOAST_MS: number = 2500;

/** Capabilities that change how the app talks to cmux. */
export const CAP_SCREEN_ANCHOR: string = 'terminal.render_grid.screen_anchor.v1';
export const CAP_WORKSPACE_ACTIONS: string = 'workspace.actions.v1';
export const CAP_WORKSPACE_METADATA: string = 'workspace.metadata.v1';
export const CAP_WORKSPACE_CLOSE: string = 'workspace.close.v1';
export const CAP_SURFACE_FOCUS: string = 'surface.focus.v1';
/** The workspace.group.* verbs (rename, pin, add, remove, ungroup, delete…). */
export const CAP_WORKSPACE_GROUPS: string = 'workspace.groups.v1';

/**
 * The single observable state of the app: pairing, connection, the workspace
 * list and the pending approvals. UI components read it directly (V2 observes
 * @Trace properties wherever they are used) and call its methods to act.
 */
@ObservedV2
export class AppStore {
  /**
   * The one store of the app. It is created once this class definition has
   * finished (see appStore below): an instance made while the class is still
   * being defined — a `static instance = new AppStore()` field — exists
   * before the @ObservedV2 decorator is applied to the class, so its @Trace
   * properties never notify the UI.
   */
  static get instance(): AppStore {
    return appStore;
  }

  @Trace initialized: boolean = false;
  @Trace pairing: PairingInfo | null = null;
  @Trace connState: ConnState = ConnState.Disconnected;
  @Trace connDetail: string = '';
  @Trace upstream: UpstreamState = {
    rpcConnected: false,
    eventsConnected: false,
    refused: false,
    hint: '',
    hostStatus: null
  };
  @Trace host: HostStatus | null = null;
  /** In the Mac's order (mobile.workspace.list), pinned rows already in front; never reordered here. */
  @Trace workspaces: Workspace[] = [];
  /** The list as it is shown: group headers and rows, projected from workspaces and groups. */
  @Trace sections: WorkspaceSection[] = [];
  /**
   * The search query and the unread-only filter over the list, as the
   * official app has them. While either narrows the list, sections is a flat
   * run of matching rows (pinned first) instead of the grouped projection.
   */
  @Trace query: string = '';
  @Trace unreadOnly: boolean = false;
  /** False until the first workspace list answer arrived, so loading and empty look different. */
  @Trace workspacesLoaded: boolean = false;
  @Trace feed: FeedItem[] = [];
  /**
   * The approvals page as a timeline (like the official app's feed): every
   * actionable row, settled ones included with what they were decided. Only
   * fetched while the page shows it; `feed` stays the pending rows for the badge.
   */
  @Trace timeline: FeedItem[] = [];
  @Trace timelineLoaded: boolean = false;
  /** cmux predates the feed (feed.list is method_not_found): the page says so instead of "nothing pending". */
  @Trace feedUnavailable: boolean = false;
  /** Mac 侧栏的通知（notification.list）。页面开着时快轮询，其余时间慢轮询只为角标。 */
  @Trace notifications: NotificationItem[] = [];
  @Trace notificationsLoaded: boolean = false;
  @Trace lastError: string = '';
  @Trace toast: string = '';
  @Trace inForeground: boolean = true;
  @Trace busy: boolean = false;
  /** A read-only pairing only watches: nothing is sent that could change the Mac. */
  @Trace readOnly: boolean = false;
  /** The workspace whose terminal is (or was last) open. */
  @Trace openedWorkspaceId: string = '';
  @Trace openedSurfaceId: string = '';
  @Trace openedTitle: string = '';
  /**
   * A Mac surface the phone cannot draw (a browser pane, …) shown in place of
   * the terminal, or ''. Kept apart from openedSurfaceId so the terminal that
   * was being watched is still there when the visit ends, as in the official app.
   */
  @Trace openedMacSurfaceId: string = '';
  /** How terminals are drawn; shared by every terminal page and kept between launches. */
  @Trace fontSize: number = DEFAULT_FONT;
  @Trace fitWidth: boolean = DEFAULT_FIT;
  @Trace phoneWidth: boolean = DEFAULT_PHONE;
  /** "Don't show again" for the full-screen-app notice, as the official app keeps it. */
  @Trace altNoticeDismissed: boolean = false;
  /**
   * The key bar as this phone keeps it: every key in the user's order, each
   * shown or hidden. Empty means the default bar. Kept apart from the
   * definitions so an update can add keys without touching the saved layout.
   */
  @Trace keyLayout: KeyLayoutEntry[] = [];

  private conn: CmuxConnection = new CmuxConnection();
  private api: CmuxApi = new CmuxApi(this.conn);
  private workspacePoller: PeriodicPoller;
  private feedPoller: PeriodicPoller;
  private timelinePoller: PeriodicPoller;
  /** The notifications page's fast poll and, on every other screen, the badge's slow one. */
  private notificationPoller: PeriodicPoller;
  private notifBadgePoller: PeriodicPoller;
  /** Whether the approvals page is on screen and wants the timeline kept fresh. */
  private timelineWanted: boolean = false;
  /** Whether the notifications page is on screen (fast poll) or the badge is (slow poll). */
  private notificationsWanted: boolean = false;
  private toastTimer: number = -1;
  private context: common.Context | null = null;
  /** Shown once per session: a terminal too wide to fit starts at a fixed size. */
  @Trace fitHintShown: boolean = false;
  private terminalKickers: Array<() => void> = [];
  /** When the last full refresh started; see onUpstream. */
  private refreshedAt: number = 0;
  /** The terminal last seen per workspace; reopening goes back to it (the official app does too). */
  private lastSurfaceByWorkspace: Map<string, string> = new Map<string, string>();
  /** The Mac's groups as last listed; the views read them to offer group actions. */
  @Trace groups: WorkspaceGroup[] = [];
  /**
   * Which groups this phone keeps collapsed, by group id. Local state: the
   * Mac's is_collapsed seeds a group the first time it is seen, then this
   * decides, and nothing goes back to the Mac.
   */
  private collapsed: Map<string, boolean> = new Map<string, boolean>();

  constructor() {
    this.conn.onState = (state: ConnState, detail: string): void => {
      this.onConnState(state, detail);
    };
    this.conn.onUpstream = (up: UpstreamState): void => {
      this.onUpstream(up);
    };
    this.conn.onEvent = (ev: CmuxEvent): void => {
      this.onEvent(ev);
    };
    this.workspacePoller = new PeriodicPoller((): Promise<number> => this.pollWorkspaces());
    this.feedPoller = new PeriodicPoller((): Promise<number> => this.pollFeed());
    this.timelinePoller = new PeriodicPoller((): Promise<number> => this.refreshTimeline().then((): number => TIMELINE_POLL_MS));
    this.notificationPoller = new PeriodicPoller((): Promise<number> => this.refreshNotifications().then((): number => FEED_POLL_MS));
    this.notifBadgePoller = new PeriodicPoller((): Promise<number> => this.refreshNotifications().then((): number => 5000));
  }

  get connection(): CmuxConnection {
    return this.conn;
  }

  get apiRef(): CmuxApi {
    return this.api;
  }

  /** True when cmux can return the live screen regardless of the Mac's scroll position. */
  get screenAnchor(): boolean {
    const host = this.host;
    return host !== null && host.capabilities.indexOf(CAP_SCREEN_ANCHOR) >= 0;
  }

  /**
   * Workspace actions, gated the same way the official iOS client gates them:
   * pin/unpin need workspace.actions.v1, rename also needs metadata, close
   * needs workspace.close.v1.
   */
  get canWorkspaceAction(): boolean {
    const host = this.host;
    return host !== null && host.capabilities.indexOf(CAP_WORKSPACE_ACTIONS) >= 0;
  }

  get canRenameWorkspace(): boolean {
    const host = this.host;
    return this.canWorkspaceAction && host !== null && host.capabilities.indexOf(CAP_WORKSPACE_METADATA) >= 0;
  }

  get canCloseWorkspace(): boolean {
    const host = this.host;
    return host !== null && host.capabilities.indexOf(CAP_WORKSPACE_CLOSE) >= 0;
  }

  get canManageWorkspaces(): boolean {
    return !this.readOnly && (this.canWorkspaceAction || this.canCloseWorkspace);
  }

  /** Whether the Mac can be asked to bring a surface forward, as the official app's "Open on Mac" needs. */
  get canFocusSurface(): boolean {
    const host = this.host;
    return !this.readOnly && host !== null && host.capabilities.indexOf(CAP_SURFACE_FOCUS) >= 0;
  }

  /** Whether groups can be managed on the Mac (the official app's "supportsGroupActions"). */
  get canGroupActions(): boolean {
    const host = this.host;
    return !this.readOnly && host !== null && host.capabilities.indexOf(CAP_WORKSPACE_GROUPS) >= 0;
  }

  get ready(): boolean {
    return this.connState === ConnState.Connected && this.upstream.rpcConnected;
  }

  /** Loads the saved pairing on first launch and connects when there is one. */
  async init(context: common.Context): Promise<void> {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    this.context = context;
    const display: DisplaySettings = DisplayStore.load(context);
    this.fontSize = display.fontSize;
    this.fitWidth = display.fitWidth;
    this.phoneWidth = display.phoneWidth;
    this.altNoticeDismissed = display.altNoticeDismissed;
    // An empty saved layout means the default bar; whatever was saved is made
    // whole (keys added since follow at the end), so the settings page lists them.
    this.keyLayout = resolveLayout(display.keyLayout);
    this.collapsed = GroupCollapseStore.load(context);
    const saved = await PairingStore.load(context);
    this.pairing = saved;
    if (saved !== null) {
      this.applyReadOnly(saved.readOnly);
      await this.connect();
    }
  }

  async connect(): Promise<void> {
    const p = this.pairing;
    if (p === null) {
      return;
    }
    this.applyReadOnly(p.readOnly);
    try {
      await this.conn.connect(p.host, p.port, p.token);
    } catch (e) {
      // The connection keeps retrying on its own; surface the reason for now.
      Log.info('connect failed: ' + (e as Error).message);
    }
  }

  private applyReadOnly(readOnly: boolean): void {
    this.readOnly = readOnly;
    this.conn.readOnly = readOnly;
    if (readOnly) {
      // Phone-width mode reports a viewport, which re-lays the terminal out on the Mac.
      this.phoneWidth = false;
    }
  }

  async applyPairing(context: common.Context, info: PairingInfo): Promise<void> {
    this.conn.disconnect();
    await PairingStore.save(context, info);
    this.pairing = info;
    this.lastError = '';
    await this.connect();
  }

  /**
   * Switches the current pairing between watching and acting. The connection
   * layer enforces it from the next request on; the setting is kept.
   */
  async setReadOnly(readOnly: boolean): Promise<void> {
    const p = this.pairing;
    if (p === null || p.readOnly === readOnly) {
      return;
    }
    const next: PairingInfo = {
      host: p.host, port: p.port, token: p.token, name: p.name, readOnly: readOnly
    };
    this.pairing = next;
    this.applyReadOnly(readOnly);
    if (this.context !== null) {
      await this.persistDisplay();
      await PairingStore.save(this.context, next);
    }
  }

  /** Keeps the terminal display choices for the next launch. */
  async persistDisplay(): Promise<void> {
    if (this.context === null) {
      return;
    }
    const settings: DisplaySettings = {
      fontSize: this.fontSize,
      fitWidth: this.fitWidth,
      phoneWidth: this.phoneWidth,
      altNoticeDismissed: this.altNoticeDismissed,
      keyLayout: this.keyLayout
    };
    await DisplayStore.save(this.context, settings);
  }

  /** Shows or hides one key of the bar; a hidden key keeps its place in the order. */
  setKeyShown(id: string, shown: boolean): void {
    const next: KeyLayoutEntry[] = [];
    for (const e of this.keyLayout) {
      next.push({ id: e.id, shown: e.id === id ? shown : e.shown });
    }
    this.keyLayout = resolveLayout(next);
    this.persistDisplay();
  }

  /** Moves a key one place towards the start (towards -1) or the end (+1) of the bar. */
  moveKey(id: string, delta: number): void {
    const layout = this.keyLayout.slice();
    const at = layout.findIndex((e: KeyLayoutEntry): boolean => e.id === id);
    const to = at + delta;
    if (at < 0 || to < 0 || to >= layout.length) {
      return;
    }
    const moved = layout[at];
    layout[at] = layout[to];
    layout[to] = moved;
    this.keyLayout = layout;
    this.persistDisplay();
  }

  /** Puts the bar back to the default keys in the default order. */
  resetKeyLayout(): void {
    this.keyLayout = resolveLayout([]);
    this.persistDisplay();
  }

  async unpair(context: common.Context): Promise<void> {
    this.conn.disconnect();
    await PairingStore.clear(context);
    this.pairing = null;
    this.workspaces = [];
    this.groups = [];
    this.sections = [];
    this.collapsed = new Map<string, boolean>();
    await GroupCollapseStore.clear(context);
    this.workspacesLoaded = false;
    this.feed = [];
    this.timeline = [];
    this.timelineLoaded = false;
    this.feedUnavailable = false;
    this.host = null;
    this.openedWorkspaceId = '';
    this.openedSurfaceId = '';
    this.openedTitle = '';
    this.openedMacSurfaceId = '';
    this.readOnly = false;
    this.conn.readOnly = false;
    this.lastSurfaceByWorkspace.clear();
  }

  /** Pauses networking in the background and resumes it in the foreground. */
  setForeground(foreground: boolean): void {
    this.inForeground = foreground;
    if (foreground) {
      if (this.pairing !== null) {
        this.connect();
      }
    } else {
      this.conn.disconnect();
    }
  }

  // ---------------------------------------------------------------------------
  // Refresh
  // ---------------------------------------------------------------------------

  async refreshAll(): Promise<void> {
    this.refreshedAt = Date.now();
    await this.refreshWorkspaces();
    await this.refreshFeed();
    if (this.timelineWanted) {
      await this.refreshTimeline();
    }
  }

  async refreshWorkspaces(): Promise<void> {
    if (!this.conn.isConnected || this.busy) {
      return;
    }
    const res = await this.api.workspaceList();
    if (res.ok && res.result !== null) {
      const list = decodeWorkspaceList(res.result);
      this.workspaces = list.workspaces;
      this.groups = list.groups;
      this.seedCollapsed(list.groups);
      this.rebuildSections();
      if (list.hostStatus !== null) {
        this.host = list.hostStatus;
      }
      this.workspacesLoaded = true;
      this.lastError = '';
    } else if (!res.ok && res.error !== null) {
      // e.g. method_not_found on a cmux that predates the mobile verbs
      this.lastError = describeError(res);
    }
  }

  /** The list as it is shown: grouped, or flat while a search or filter narrows it. */
  private rebuildSections(): void {
    const filter: WorkspaceFilter = { query: this.query, unreadOnly: this.unreadOnly };
    this.sections = filterIsActive(filter)
      ? filterWorkspaceSections(this.workspaces, this.groups, filter)
      : projectWorkspaceSections(this.workspaces, this.groups, this.collapsed);
  }

  /** Whether a search or the unread filter narrows the list. */
  get filterActive(): boolean {
    return filterIsActive({ query: this.query, unreadOnly: this.unreadOnly });
  }

  /** The search query over the list (trimmed by the filter, so spaces alone do not narrow). */
  setQuery(query: string): void {
    if (query !== this.query) {
      this.query = query;
      this.rebuildSections();
    }
  }

  setUnreadOnly(unreadOnly: boolean): void {
    if (unreadOnly !== this.unreadOnly) {
      this.unreadOnly = unreadOnly;
      this.rebuildSections();
    }
  }

  /** The first time a group is seen, the Mac's collapse state is what this phone starts with. */
  private seedCollapsed(groups: WorkspaceGroup[]): void {
    let fresh = false;
    for (const g of groups) {
      if (g.id !== '' && !g.isEmpty && !this.collapsed.has(g.id)) {
        this.collapsed.set(g.id, g.isCollapsed);
        fresh = true;
      }
    }
    if (fresh) {
      this.persistCollapsed();
    }
  }

  private persistCollapsed(): void {
    if (this.context !== null) {
      GroupCollapseStore.save(this.context, this.collapsed);
    }
  }

  /**
   * Collapses or expands a group on this phone only. Nothing is sent to the
   * Mac, so a read-only pairing may do it too.
   */
  toggleGroup(groupId: string): void {
    if (groupId === '') {
      return;
    }
    this.collapsed.set(groupId, !(this.collapsed.get(groupId) === true));
    this.persistCollapsed();
    this.rebuildSections();
  }

  async refreshFeed(): Promise<void> {
    if (!this.conn.isConnected) {
      return;
    }
    const res = await this.api.feedList();
    if (res.ok && res.result !== null) {
      this.feed = decodeFeedList(res.result);
      this.feedUnavailable = false;
    } else if (!res.ok && res.error !== null && res.error.code !== 'method_not_found') {
      this.lastError = describeError(res);
    }
  }

  /** The whole timeline; only while the approvals page shows it (see showTimeline). */
  async refreshTimeline(): Promise<void> {
    if (!this.conn.isConnected) {
      return;
    }
    const res = await this.api.feedList(false);
    if (res.ok && res.result !== null) {
      this.timeline = decodeFeedList(res.result);
      this.timelineLoaded = true;
      this.feedUnavailable = false;
    } else if (!res.ok && res.error !== null) {
      if (res.error.code === 'method_not_found') {
        // A cmux that predates the feed: the page says so instead of showing an empty timeline.
        this.feedUnavailable = true;
        this.timelineLoaded = true;
      } else {
        this.lastError = describeError(res);
      }
    }
  }

  /** The approvals page came on screen: keep the timeline fresh from now on. */
  showTimeline(): void {
    this.timelineWanted = true;
    this.timelinePoller.start(TIMELINE_POLL_MS);
    this.timelinePoller.kick();
  }

  hideTimeline(): void {
    this.timelineWanted = false;
    this.timelinePoller.stop();
  }

  /** notification.list 的行；角标也来自它（页面开着快、关着慢，见 showNotifications）。 */
  async refreshNotifications(): Promise<void> {
    if (!this.conn.isConnected) {
      return;
    }
    const res = await this.api.notificationList();
    if (res.ok && res.result !== null) {
      this.notifications = decodeNotificationList(res.result);
      this.notificationsLoaded = true;
    } else if (!res.ok && res.error !== null) {
      this.lastError = describeError(res);
    }
  }

  /** 通知页出现（或消失）：快轮询接替慢角标轮询，回来时再换回去。 */
  showNotifications(): void {
    this.notificationsWanted = true;
    this.notifBadgePoller.stop();
    this.notificationPoller.start(FEED_POLL_MS);
    this.notificationPoller.kick();
  }

  hideNotifications(): void {
    this.notificationsWanted = false;
    this.notificationPoller.stop();
    if (this.conn.isConnected) {
      this.notifBadgePoller.start(5000);
      this.notifBadgePoller.kick();
    }
  }

  /** How many notifications wait to be read; the header badge. */
  unreadNotificationCount(): number {
    let n = 0;
    for (const item of this.notifications) {
      if (!item.isRead) {
        n++;
      }
    }
    return n;
  }

  notificationMarkRead(id: string): Promise<boolean> {
    return this.simpleNotificationAction(this.api.notificationMarkRead(id));
  }

  notificationMarkAllRead(): Promise<boolean> {
    return this.simpleNotificationAction(this.api.notificationMarkAllRead());
  }

  notificationDismiss(id: string): Promise<boolean> {
    return this.simpleNotificationAction(this.api.notificationDismiss(id));
  }

  notificationDismissAllRead(): Promise<boolean> {
    return this.simpleNotificationAction(this.api.notificationDismissAllRead());
  }

  private async simpleNotificationAction(res: Promise<RpcResult>): Promise<boolean> {
    const result = await res;
    if (result.ok) {
      await this.refreshNotifications();
      return true;
    }
    this.showToast(describeError(result));
    return false;
  }

  // Todo mutations (workspace.todo.* / workspace.status.*): the checklist
  // snapshot rides on the workspace list, so every one is followed by a fresh
  // list; a failure is a toast, like the other write paths.

  todoAdd(workspaceId: string, text: string): Promise<boolean> {
    return this.simpleTodoAction(this.api.todoAdd(workspaceId, text));
  }

  todoSetState(workspaceId: string, itemId: string, state: string): Promise<boolean> {
    return this.simpleTodoAction(this.api.todoSetState(workspaceId, itemId, state));
  }

  todoEdit(workspaceId: string, itemId: string, text: string): Promise<boolean> {
    return this.simpleTodoAction(this.api.todoEdit(workspaceId, itemId, text));
  }

  todoRemove(workspaceId: string, itemId: string): Promise<boolean> {
    return this.simpleTodoAction(this.api.todoRemove(workspaceId, itemId));
  }

  statusSet(workspaceId: string, status: string): Promise<boolean> {
    return this.simpleTodoAction(this.api.statusSet(workspaceId, status));
  }

  private async simpleTodoAction(res: Promise<RpcResult>): Promise<boolean> {
    const result = await res;
    if (result.ok) {
      await this.refreshWorkspaces();
      return true;
    }
    this.showToast(describeError(result));
    return false;
  }

  private async pollWorkspaces(): Promise<number> {
    await this.refreshWorkspaces();
    return WORKSPACE_IDLE_MS;
  }

  private async pollFeed(): Promise<number> {
    await this.refreshFeed();
    return FEED_POLL_MS;
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  /**
   * Opens a workspace. The terminal is the Mac's focused one, unless the user
   * was last looking at another terminal of this workspace that still exists
   * (the official app keeps the last one across visits too).
   */
  openWorkspace(ws: Workspace): void {
    const remembered = this.lastSurfaceByWorkspace.get(ws.id);
    let surfaceId = '';
    if (remembered !== undefined) {
      for (const t of ws.terminals) {
        if (t.surfaceId === remembered) {
          surfaceId = remembered;
          break;
        }
      }
    }
    if (surfaceId === '') {
      const primary = primaryTerminal(ws);
      surfaceId = primary === null ? '' : primary.surfaceId;
    }
    this.openedWorkspaceId = ws.id;
    this.openedTitle = ws.title;
    this.openedSurfaceId = surfaceId;
    this.openedMacSurfaceId = '';
    if (ws.isSelected === false && !this.readOnly) {
      // Like the official app, the Mac follows the phone; a read-only pairing leaves it alone.
      this.api.selectWorkspace(ws.id).then((res: RpcResult) => {
        if (!res.ok) {
          Log.debug('workspace.select failed: ' + describeError(res));
        }
      });
    }
  }

  /** Notes which terminal of a workspace the user looked at last. */
  rememberSurface(workspaceId: string, surfaceId: string): void {
    if (workspaceId !== '' && surfaceId !== '') {
      this.lastSurfaceByWorkspace.set(workspaceId, surfaceId);
    }
  }

  /** Creates a workspace with one terminal in the Mac's home directory. */
  async createWorkspace(title: string): Promise<boolean> {
    const res = await this.api.createWorkspace(title, '~');
    if (res.ok) {
      this.workspacePoller.kick();
    } else {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  /** Ends the workspace and its terminals on the Mac. */
  async closeWorkspace(workspaceId: string): Promise<boolean> {
    const res = await this.api.closeWorkspace(workspaceId);
    if (res.ok) {
      if (this.openedWorkspaceId === workspaceId) {
        this.openedWorkspaceId = '';
        this.openedSurfaceId = '';
        this.openedTitle = '';
      }
      this.workspacePoller.kick();
    } else {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  async renameWorkspace(workspaceId: string, title: string): Promise<boolean> {
    const res = await this.api.renameWorkspace(workspaceId, title);
    if (res.ok) {
      this.workspacePoller.kick();
    } else {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  /** action: pin | unpin | mark_read | … */
  async workspaceAction(workspaceId: string, action: string): Promise<boolean> {
    const res = await this.api.workspaceAction(workspaceId, action);
    if (res.ok) {
      this.workspacePoller.kick();
    } else {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  /**
   * Splits the workspace's focused terminal and refreshes the list, so the new
   * terminal can be opened at once. Resolves with its surface id, or '' when
   * cmux did not make one (the reason is shown as a toast).
   */
  async splitTerminal(workspaceId: string): Promise<string> {
    const res = await this.api.splitSurface(workspaceId, 'right');
    if (!res.ok) {
      this.showToast(describeError(res));
      return '';
    }
    await this.refreshWorkspaces();
    return decodeSplitSurface(res.result);
  }

  /** The terminal as plain text for "view as text"; '' when the read failed. */
  async readSurfaceText(surfaceId: string): Promise<string> {
    const res = await this.api.readSurfaceText(surfaceId);
    if (!res.ok) {
      this.showToast(describeError(res));
      return '';
    }
    return decodeSurfaceText(res.result);
  }

  /** Asks the Mac to bring a surface forward ("Open on Mac"). Resolves false when it did not. */
  async focusSurface(workspaceId: string, surfaceId: string): Promise<boolean> {
    const res = await this.api.focusSurface(workspaceId, surfaceId);
    if (!res.ok) {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  // ---------------------------------------------------------------------------
  // Groups (workspace.group.*): every change is followed by a fresh list.
  // ---------------------------------------------------------------------------

  private async groupChange(res: Promise<RpcResult>): Promise<boolean> {
    const r = await res;
    if (r.ok) {
      this.workspacePoller.kick();
    } else {
      this.showToast(describeError(r));
    }
    return r.ok;
  }

  renameGroup(groupId: string, name: string): Promise<boolean> {
    return this.groupChange(this.api.groupRename(groupId, name));
  }

  setGroupPinned(groupId: string, pinned: boolean): Promise<boolean> {
    return this.groupChange(this.api.groupSetPinned(groupId, pinned));
  }

  /** A new workspace inside the group; the list refresh shows it as a member. */
  newWorkspaceInGroup(groupId: string): Promise<boolean> {
    return this.groupChange(this.api.groupNewWorkspace(groupId));
  }

  /** Dissolves the group and keeps its workspaces. */
  ungroupGroup(groupId: string): Promise<boolean> {
    return this.groupChange(this.api.groupUngroup(groupId));
  }

  /** Deletes the group and closes its workspaces. */
  deleteGroup(groupId: string): Promise<boolean> {
    return this.groupChange(this.api.groupDelete(groupId));
  }

  /** Moves a workspace into a group (an anchor cannot move: it is its group's head). */
  moveWorkspaceToGroup(groupId: string, workspaceId: string): Promise<boolean> {
    return this.groupChange(this.api.groupAdd(groupId, workspaceId));
  }

  /** Takes a workspace out of its group. */
  removeWorkspaceFromGroup(workspaceId: string): Promise<boolean> {
    return this.groupChange(this.api.groupRemove(workspaceId));
  }

  /** Makes a member the group's anchor. */
  setGroupAnchor(groupId: string, workspaceId: string): Promise<boolean> {
    return this.groupChange(this.api.groupSetAnchor(groupId, workspaceId));
  }

  /** Creates a group holding the given workspaces; its first one becomes the anchor. */
  createGroup(name: string, childWorkspaceIds: string[]): Promise<boolean> {
    return this.groupChange(this.api.groupCreate(name, childWorkspaceIds));
  }

  /** Sends text as a bracketed paste; with submit the agent gets a return key too. */
  async sendText(surfaceId: string, text: string, submit: boolean): Promise<boolean> {
    if (text.length === 0 || surfaceId === '') {
      return false;
    }
    this.busy = true;
    try {
      const res = await this.api.paste(surfaceId, text, submit);
      if (!res.ok) {
        this.showToast(describeError(res));
      }
      return res.ok;
    } finally {
      this.busy = false;
    }
  }

  /** Sends a raw key sequence, e.g. "\u001b" for Esc or "\u0003" for Ctrl-C. */
  async sendKey(surfaceId: string, key: string): Promise<boolean> {
    if (surfaceId === '') {
      return false;
    }
    const res = await this.api.input(surfaceId, key);
    if (!res.ok) {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  /** mode: once | always | all | bypass | deny */
  async replyPermission(item: FeedItem, mode: string): Promise<boolean> {
    const res = await this.api.permissionReply(item.requestId, mode);
    if (res.ok) {
      this.settleFeedItem(item, 'permission', mode, '', []);
    } else {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  async replyQuestion(item: FeedItem, selections: string[]): Promise<boolean> {
    const res = await this.api.questionReply(item.requestId, selections);
    if (res.ok) {
      this.settleFeedItem(item, 'question', '', '', selections);
    } else {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  async replyExitPlan(item: FeedItem, mode: string, feedback: string = ''): Promise<boolean> {
    const res = await this.api.exitPlanReply(item.requestId, mode, feedback);
    if (res.ok) {
      this.settleFeedItem(item, 'exit_plan', mode, feedback, []);
    } else {
      this.showToast(describeError(res));
    }
    return res.ok;
  }

  showToast(message: string): void {
    this.toast = message;
    if (this.toastSink !== null) {
      this.toastSink(message);
    }
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      this.toast = '';
      this.toastTimer = -1;
    }, TOAST_MS);
  }

  /** The root page installs this to show system toasts. */
  toastSink: ((message: string) => void) | null = null;

  /** Terminal pages register to be told when their surface may have changed. */
  addTerminalKicker(kick: () => void): void {
    if (this.terminalKickers.indexOf(kick) < 0) {
      this.terminalKickers.push(kick);
    }
  }

  removeTerminalKicker(kick: () => void): void {
    const at = this.terminalKickers.indexOf(kick);
    if (at >= 0) {
      this.terminalKickers.splice(at, 1);
    }
  }

  // ---------------------------------------------------------------------------
  // Connection callbacks
  // ---------------------------------------------------------------------------

  private onConnState(state: ConnState, detail: string): void {
    this.connState = state;
    this.connDetail = detail;
    if (state === ConnState.Connected) {
      this.workspacePoller.start(WORKSPACE_IDLE_MS);
      this.feedPoller.start(FEED_POLL_MS);
      if (this.timelineWanted) {
        this.timelinePoller.start(TIMELINE_POLL_MS);
      }
      if (this.notificationsWanted) {
        this.notificationPoller.start(FEED_POLL_MS);
        this.notificationPoller.kick();
      } else {
        this.notifBadgePoller.start(5000);
        this.notifBadgePoller.kick();
      }
      this.refreshAll();
    } else if (state === ConnState.Disconnected) {
      this.workspacePoller.stop();
      this.feedPoller.stop();
      this.timelinePoller.stop();
      this.notificationPoller.stop();
      this.notifBadgePoller.stop();
    }
  }

  private onUpstream(up: UpstreamState): void {
    this.upstream = up;
    const hs = decodeHostStatus(up.hostStatus);
    if (hs !== null) {
      this.host = hs;
    }
    if (up.rpcConnected && Date.now() - this.refreshedAt > 1000) {
      // The hello frame follows the socket opening by a few milliseconds; the
      // refresh that connection already started must not be sent twice.
      this.workspacePoller.kick();
      this.feedPoller.kick();
    }
  }

  private onEvent(ev: CmuxEvent): void {
    // The event stream only signals that something changed; the lists are refetched.
    if (ev.category !== 'mobile') {
      this.workspacePoller.kick();
    }
    if (ev.category === 'feed' || ev.category === 'agent' || ev.category === 'notification') {
      this.feedPoller.kick();
      this.timelinePoller.kick();
    }
    if (ev.category === 'workspace' || ev.category === 'surface' || ev.name === 'surface.input_sent') {
      for (const kick of this.terminalKickers) {
        kick();
      }
    }
  }

  /**
   * A reply went through: the row leaves the pending list at once, and in
   * the timeline it reads as settled with what was sent — the Mac's own view
   * of it arrives with the next timeline refresh. A settled row stands in
   * place with its conclusion, as on the official app, rather than vanishing.
   */
  private settleFeedItem(item: FeedItem, kind: string, mode: string, feedback: string, selections: string[]): void {
    const next: FeedItem[] = [];
    for (const f of this.feed) {
      if (f.id !== item.id) {
        next.push(f);
      }
    }
    this.feed = next;
    const settled: FeedItem = item;
    settled.status = 'resolved';
    settled.resolvedAt = new Date().toISOString();
    settled.decisionKind = kind;
    settled.decisionMode = mode;
    settled.decisionFeedback = feedback;
    settled.decisionSelections = selections;
    const timeline: FeedItem[] = [];
    for (const t of this.timeline) {
      timeline.push(t.id === item.id ? settled : t);
    }
    this.timeline = timeline;
    this.feedPoller.kick();
    this.timelinePoller.kick();
  }
}

const appStore: AppStore = new AppStore();

export function describeError(res: RpcResult): string {
  if (res.error === null) {
    return 'unknown error';
  }
  return res.error.code + ': ' + res.error.message;
}
