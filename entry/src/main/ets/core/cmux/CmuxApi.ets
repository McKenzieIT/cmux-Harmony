import { CmuxConnection, RpcResult } from './CmuxConnection';
import { ViewportReport } from '../terminal/SharedSizing';

/**
 * Replay params. The viewport fields take part in cmux's shared sizing when
 * client_id is set. Without a report they are left out entirely, as the
 * official client does: cmux reads "client_id and the dimensions travel
 * together or not at all".
 */
interface ReplayParams {
  surface_id: string;
  anchor: string;
  /** History rows to include; 0 for the live screen only. */
  max_scrollback_rows: number;
  client_id?: string;
  viewport_columns?: number;
  viewport_rows?: number;
  device_kind?: string;
  device_name?: string;
}

interface SurfaceTextParams {
  surface_id: string;
  text: string;
}

interface PasteParams {
  surface_id: string;
  text: string;
  submit_key: string;
}

interface FeedListParams {
  pending_only: boolean;
}

interface RequestModeParams {
  request_id: string;
  mode: string;
}

interface QuestionReplyParams {
  request_id: string;
  selections: string[];
}

interface ExitPlanReplyParams {
  request_id: string;
  mode: string;
  /** Only sent with text: a non-nil feedback becomes a "block" decision on the Mac. */
  feedback?: string;
}

interface WorkspaceIdParams {
  workspace_id: string;
}

interface WorkspaceTitleParams {
  workspace_id: string;
  title: string;
}

interface WorkspaceCreateParams {
  title: string;
  working_directory: string;
  focus: boolean;
}

interface WorkspaceActionParams {
  workspace_id: string;
  action: string;
}

interface SurfaceSplitParams {
  workspace_id: string;
  direction: string;
  focus: boolean;
}

interface SurfaceIdParams {
  surface_id: string;
}

interface SurfaceFocusParams {
  workspace_id: string;
  surface_id: string;
}

interface GroupIdParams {
  group_id: string;
}

interface WorkspaceTextParams {
  workspace_id: string;
  text: string;
}

interface TodoItemParams {
  workspace_id: string;
  id: string;
}

interface TodoStateParams {
  workspace_id: string;
  id: string;
  state: string;
}

interface TodoEditParams {
  workspace_id: string;
  id: string;
  text: string;
}

interface TodoMoveParams {
  workspace_id: string;
  id: string;
  to_index: number;
}

interface WorkspaceStatusParams {
  workspace_id: string;
  status: string;
}

interface NotificationIdParams {
  id: string;
}

interface NotificationAllReadParams {
  all: boolean;
}

interface NotificationAllReadDismissParams {
  all_read: boolean;
}

interface GroupRenameParams {
  group_id: string;
  name: string;
}

interface GroupDeleteParams {
  group_id: string;
  close_workspaces: boolean;
}

interface GroupMemberParams {
  group_id: string;
  workspace_id: string;
}

interface GroupCreateParams {
  name: string;
  child_workspace_ids: string[];
}

/**
 * Typed wrappers for the cmux control-socket methods this app uses. Everything
 * goes through the gateway, which relays to the Mac untouched.
 */
export class CmuxApi {
  private conn: CmuxConnection;

  constructor(conn: CmuxConnection) {
    this.conn = conn;
  }

  hostStatus(): Promise<RpcResult> {
    return this.conn.request('mobile.host.status', null);
  }

  /** Lists workspaces; the result also carries the host status. */
  workspaceList(): Promise<RpcResult> {
    return this.conn.request('mobile.workspace.list', null);
  }

  /**
   * Fetches the terminal's rendered grid. With screenAnchor the live screen is
   * returned regardless of where the Mac has scrolled (needs capability
   * terminal.render_grid.screen_anchor.v1). With a viewport report, cmux lays
   * the terminal out at the reported size while reports keep coming (shared
   * sizing), so the text reflows to this device's width.
   *
   * scrollbackRows bounds the history in the answer. Without the limit a real
   * cmux sends the whole scrollback (thousands of spans, 1–2 MB and a tenth of
   * a second of its main thread per poll) that this app does not draw.
   */
  replay(surfaceId: string, screenAnchor: boolean, report: ViewportReport | null, scrollbackRows: number = 0): Promise<RpcResult> {
    const params: ReplayParams = {
      surface_id: surfaceId,
      anchor: screenAnchor ? 'screen' : 'viewport',
      max_scrollback_rows: Math.max(0, Math.floor(scrollbackRows))
    };
    if (report !== null) {
      params.client_id = report.client_id;
      params.viewport_columns = report.viewport_columns;
      params.viewport_rows = report.viewport_rows;
      params.device_kind = report.device_kind;
      params.device_name = report.device_name;
    }
    return this.conn.request('mobile.terminal.replay', params);
  }

  /** Writes text to the terminal exactly as if typed. */
  input(surfaceId: string, text: string): Promise<RpcResult> {
    const params: SurfaceTextParams = { surface_id: surfaceId, text: text };
    return this.conn.request('mobile.terminal.input', params);
  }

  /**
   * Pastes text as a bracketed paste; cmux picks the agent-appropriate submit
   * key itself when submit is set.
   */
  paste(surfaceId: string, text: string, submit: boolean): Promise<RpcResult> {
    const params: PasteParams = { surface_id: surfaceId, text: text, submit_key: submit ? 'return' : 'none' };
    return this.conn.request('mobile.terminal.paste', params);
  }

  /**
   * The agent feed. Pending only (what awaits an answer) for the badge and
   * the pending list; without it the whole timeline, resolved and expired
   * rows included — newer first, at most 200 rows and cut to the frame budget
   * by cmux, so it is fetched only while the approvals page shows it.
   */
  feedList(pendingOnly: boolean = true): Promise<RpcResult> {
    const params: FeedListParams = { pending_only: pendingOnly };
    return this.conn.request('feed.list', params);
  }

  /** mode: once | always | all | bypass | deny */
  permissionReply(requestId: string, mode: string): Promise<RpcResult> {
    const params: RequestModeParams = { request_id: requestId, mode: mode };
    return this.conn.request('feed.permission.reply', params);
  }

  questionReply(requestId: string, selections: string[]): Promise<RpcResult> {
    const params: QuestionReplyParams = { request_id: requestId, selections: selections };
    return this.conn.request('feed.question.reply', params);
  }

  /** mode: ultraplan | bypassPermissions | autoAccept | manual | deny; feedback only when there is text. */
  exitPlanReply(requestId: string, mode: string, feedback: string): Promise<RpcResult> {
    const params: ExitPlanReplyParams = { request_id: requestId, mode: mode };
    if (feedback !== '') {
      params.feedback = feedback;
    }
    return this.conn.request('feed.exit_plan.reply', params);
  }

  selectWorkspace(workspaceId: string): Promise<RpcResult> {
    const params: WorkspaceIdParams = { workspace_id: workspaceId };
    return this.conn.request('workspace.select', params);
  }

  /** Creates a workspace with one terminal in the Mac's home directory. */
  createWorkspace(title: string, workingDirectory: string): Promise<RpcResult> {
    const params: WorkspaceCreateParams = {
      title: title,
      working_directory: workingDirectory,
      focus: false
    };
    return this.conn.request('workspace.create', params);
  }

  /** Ends the workspace and its terminals on the Mac. */
  closeWorkspace(workspaceId: string): Promise<RpcResult> {
    const params: WorkspaceIdParams = { workspace_id: workspaceId };
    return this.conn.request('workspace.close', params);
  }

  renameWorkspace(workspaceId: string, title: string): Promise<RpcResult> {
    const params: WorkspaceTitleParams = { workspace_id: workspaceId, title: title };
    return this.conn.request('workspace.rename', params);
  }

  /** action: pin | unpin | mark_read | … (workspace.actions.v1). */
  workspaceAction(workspaceId: string, action: string): Promise<RpcResult> {
    const params: WorkspaceActionParams = { workspace_id: workspaceId, action: action };
    return this.conn.request('workspace.action', params);
  }

  /**
   * Splits the workspace's focused terminal (right by default, like the
   * official app's New Terminal) and returns the new terminal's surface_id.
   * Without focus the Mac keeps its own selection; the phone switches on its own.
   */
  splitSurface(workspaceId: string, direction: string): Promise<RpcResult> {
    const params: SurfaceSplitParams = { workspace_id: workspaceId, direction: direction, focus: false };
    return this.conn.request('surface.split', params);
  }

  /**
   * Reads a terminal as plain text. A read, so a read-only pairing may send it;
   * cmux rate-limits it (a burst of 9, then one per 100 ms), which suits a
   * one-off "view as text".
   */
  readSurfaceText(surfaceId: string): Promise<RpcResult> {
    const params: SurfaceIdParams = { surface_id: surfaceId };
    return this.conn.request('surface.read_text', params);
  }

  /**
   * Asks the Mac to bring a surface to the front (its workspace is selected
   * and the surface focused there). The official app offers this for surfaces
   * the phone cannot draw, behind capability surface.focus.v1.
   */
  focusSurface(workspaceId: string, surfaceId: string): Promise<RpcResult> {
    const params: SurfaceFocusParams = { workspace_id: workspaceId, surface_id: surfaceId };
    return this.conn.request('surface.focus', params);
  }

  // workspace.group.* (cmux v0.65.2.2 ControlCommandCoordinator+WorkspaceGroup):
  // the fine-grained verbs the local socket has in place of the official
  // channel's aggregated workspace.group.action.

  groupRename(groupId: string, name: string): Promise<RpcResult> {
    const params: GroupRenameParams = { group_id: groupId, name: name };
    return this.conn.request('workspace.group.rename', params);
  }

  /** pin and unpin share one verb body with a flag. */
  groupSetPinned(groupId: string, pinned: boolean): Promise<RpcResult> {
    const params: GroupIdParams = { group_id: groupId };
    return this.conn.request(pinned ? 'workspace.group.pin' : 'workspace.group.unpin', params);
  }

  /** A new workspace inside the group; the answer carries its workspace_id. */
  groupNewWorkspace(groupId: string): Promise<RpcResult> {
    const params: GroupIdParams = { group_id: groupId };
    return this.conn.request('workspace.group.new_workspace', params);
  }

  /** Dissolves the group and keeps its workspaces (the official app's "Ungroup"). */
  groupUngroup(groupId: string): Promise<RpcResult> {
    const params: GroupIdParams = { group_id: groupId };
    return this.conn.request('workspace.group.ungroup', params);
  }

  /**
   * Deletes the group and closes its workspaces. close_workspaces has to be
   * explicit: without it the local socket's delete only dissolves the group.
   */
  groupDelete(groupId: string): Promise<RpcResult> {
    const params: GroupDeleteParams = { group_id: groupId, close_workspaces: true };
    return this.conn.request('workspace.group.delete', params);
  }

  /** Adds a workspace to a group (its anchor cannot be moved). */
  groupAdd(groupId: string, workspaceId: string): Promise<RpcResult> {
    const params: GroupMemberParams = { group_id: groupId, workspace_id: workspaceId };
    return this.conn.request('workspace.group.add', params);
  }

  /** Takes a workspace out of its group. */
  groupRemove(workspaceId: string): Promise<RpcResult> {
    const params: WorkspaceIdParams = { workspace_id: workspaceId };
    return this.conn.request('workspace.group.remove', params);
  }

  /** Makes a member the group's anchor (the workspace its header stands for). */
  groupSetAnchor(groupId: string, workspaceId: string): Promise<RpcResult> {
    const params: GroupMemberParams = { group_id: groupId, workspace_id: workspaceId };
    return this.conn.request('workspace.group.set_anchor', params);
  }

  /** Creates a group from existing workspaces; its first child becomes the anchor. */
  groupCreate(name: string, childWorkspaceIds: string[]): Promise<RpcResult> {
    const params: GroupCreateParams = { name: name, child_workspace_ids: childWorkspaceIds };
    return this.conn.request('workspace.group.create', params);
  }

  // workspace.todo.* / workspace.status.* (cmux v0.65.2.2
  // ControlCommandCoordinator+WorkspaceTodo): the checklist mutations behind the
  // official channel's mobile.todo.* / mobile.status.* aliases. The snapshot
  // itself rides on the todo surface in mobile.workspace.list.

  todoAdd(workspaceId: string, text: string): Promise<RpcResult> {
    const params: WorkspaceTextParams = { workspace_id: workspaceId, text: text };
    return this.conn.request('workspace.todo.add', params);
  }

  todoSetState(workspaceId: string, itemId: string, state: string): Promise<RpcResult> {
    const params: TodoStateParams = { workspace_id: workspaceId, id: itemId, state: state };
    return this.conn.request('workspace.todo.set_state', params);
  }

  todoEdit(workspaceId: string, itemId: string, text: string): Promise<RpcResult> {
    const params: TodoEditParams = { workspace_id: workspaceId, id: itemId, text: text };
    return this.conn.request('workspace.todo.edit', params);
  }

  todoRemove(workspaceId: string, itemId: string): Promise<RpcResult> {
    const params: TodoItemParams = { workspace_id: workspaceId, id: itemId };
    return this.conn.request('workspace.todo.remove', params);
  }

  todoMove(workspaceId: string, itemId: string, toIndex: number): Promise<RpcResult> {
    const params: TodoMoveParams = { workspace_id: workspaceId, id: itemId, to_index: toIndex };
    return this.conn.request('workspace.todo.move', params);
  }

  /** Pins the manual status lane; status "auto" clears the override. */
  statusSet(workspaceId: string, status: string): Promise<RpcResult> {
    const params: WorkspaceStatusParams = { workspace_id: workspaceId, status: status };
    return this.conn.request('workspace.status.set', params);
  }

  statusCycle(workspaceId: string): Promise<RpcResult> {
    const params: WorkspaceIdParams = { workspace_id: workspaceId };
    return this.conn.request('workspace.status.cycle', params);
  }

  // notification.* (cmux v0.65.2.2 ControlCommandCoordinator+Notification):
  // list is read-only; mark_read and dismiss are writes.

  notificationList(): Promise<RpcResult> {
    return this.conn.request('notification.list', null);
  }

  notificationMarkRead(id: string): Promise<RpcResult> {
    const params: NotificationIdParams = { id: id };
    return this.conn.request('notification.mark_read', params);
  }

  notificationMarkAllRead(): Promise<RpcResult> {
    const params: NotificationAllReadParams = { all: true };
    return this.conn.request('notification.mark_read', params);
  }

  notificationDismiss(id: string): Promise<RpcResult> {
    const params: NotificationIdParams = { id: id };
    return this.conn.request('notification.dismiss', params);
  }

  notificationDismissAllRead(): Promise<RpcResult> {
    const params: NotificationAllReadDismissParams = { all_read: true };
    return this.conn.request('notification.dismiss', params);
  }
}
