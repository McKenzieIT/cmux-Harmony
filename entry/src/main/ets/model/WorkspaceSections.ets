import { Workspace, WorkspaceGroup } from './CmuxProtocol';

/**
 * The workspace list as the Mac sidebar groups it: a flat list of lines, each
 * either a group header (which stands for the group's anchor workspace) or a
 * workspace row. Pure logic, no kit imports, so it is unit-tested; proto.js
 * mirrors it (projectWorkspaceSections) for the web client.
 */

export const SECTION_GROUP: string = 'group';
export const SECTION_WORKSPACE: string = 'workspace';

export interface WorkspaceSection {
  /** SECTION_GROUP or SECTION_WORKSPACE. */
  kind: string;
  /** The group of a header, and of a member row (which is indented under it); null for an ungrouped row. */
  group: WorkspaceGroup | null;
  /** The row's workspace; for a header its anchor — NO_WORKSPACE when the Mac lists none. */
  ws: Workspace;
  /** Headers only: whether this phone keeps the group collapsed. */
  collapsed: boolean;
  /** The badge of the line: a header's anchor when expanded, the whole group's when collapsed. */
  unreadCount: number;
  /** Rows only: the name repeats in this list, so the directory is shown under it. */
  showDirectory: boolean;
}

/** Stands in for a header's anchor when the Mac does not list it: nothing to show or open. */
export const NO_WORKSPACE: Workspace = {
  id: '',
  title: '',
  isSelected: false,
  isPinned: false,
  hasUnread: false,
  unreadCount: 0,
  lastActivityAt: 0,
  preview: '',
  currentDirectory: '',
  groupId: '',
  terminals: [],
  macSurfaces: []
};

/** What a row is called: its title, or its directory when it has none. */
function displayName(ws: Workspace): string {
  return ws.title !== '' ? ws.title : ws.currentDirectory;
}

/** The last segment of a path: "~/work/api-server" is "api-server". */
export function lastPathSegment(path: string): string {
  let p = path;
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  const at = p.lastIndexOf('/');
  const segment = p.substring(at + 1);
  return segment !== '' ? segment : p;
}

function row(ws: Workspace, group: WorkspaceGroup | null): WorkspaceSection {
  const section: WorkspaceSection = {
    kind: SECTION_WORKSPACE,
    group: group,
    ws: ws,
    collapsed: false,
    unreadCount: ws.unreadCount,
    showDirectory: false
  };
  return section;
}

function header(group: WorkspaceGroup, anchor: Workspace, collapsed: boolean, unread: number): WorkspaceSection {
  const section: WorkspaceSection = {
    kind: SECTION_GROUP,
    group: group,
    ws: anchor,
    collapsed: collapsed,
    unreadCount: unread,
    showDirectory: false
  };
  return section;
}

/**
 * Projects mobile.workspace.list into the lines to show, in the Mac's order:
 * groups, the workspaces inside them and the ungrouped rows all stay where the
 * Mac sidebar has them (pinned ones already in front), a group's header stands
 * at the position of its first member and is the anchor's line — the anchor
 * gets no row of its own, the other members follow in the Mac's order.
 * `collapsed` is this phone's own table (group id -> collapsed); a group that
 * is not in it yet follows the Mac's is_collapsed, which is also what the
 * caller seeds the table with the first time it sees the group.
 */
export function projectWorkspaceSections(workspaces: Workspace[], groups: WorkspaceGroup[],
  collapsed: Map<string, boolean>): WorkspaceSection[] {
  // Only groups with members take part: an empty group's anchor id is a placeholder.
  const live = new Map<string, WorkspaceGroup>();
  for (const g of groups) {
    if (g.id !== '' && !g.isEmpty) {
      live.set(g.id, g);
    }
  }
  // A workspace belongs to the group its group_id names; failing that, to a group
  // that lists it as a member or as its anchor — the same fact, spelled twice.
  const listed = new Map<string, WorkspaceGroup>();
  for (const g of live.values()) {
    for (const id of [g.anchorWorkspaceId].concat(g.memberWorkspaceIds)) {
      if (id !== '' && !listed.has(id)) {
        listed.set(id, g);
      }
    }
  }
  const groupOf = (ws: Workspace): WorkspaceGroup | null => {
    const own = live.get(ws.groupId);
    if (own !== undefined) {
      return own;
    }
    const other = listed.get(ws.id);
    return other !== undefined ? other : null;
  };

  const groupByRow: Array<WorkspaceGroup | null> = [];
  // Where each group starts: its first member in the Mac's order.
  const firstAt = new Map<string, number>();
  for (let i = 0; i < workspaces.length; i++) {
    const g = groupOf(workspaces[i]);
    groupByRow.push(g);
    if (g !== null && !firstAt.has(g.id)) {
      firstAt.set(g.id, i);
    }
  }

  const out: WorkspaceSection[] = [];
  for (let i = 0; i < workspaces.length; i++) {
    const ws = workspaces[i];
    const g = groupByRow[i];
    if (g === null) {
      out.push(row(ws, null));
      continue;
    }
    if (firstAt.get(g.id) !== i) {
      // Shown with the group, at the group's own position.
      continue;
    }
    const isCollapsed = collapsed.has(g.id) ? collapsed.get(g.id) === true : g.isCollapsed;
    const members: Workspace[] = [];
    let anchor: Workspace = NO_WORKSPACE;
    let total = 0;
    for (let j = 0; j < workspaces.length; j++) {
      if (groupByRow[j] !== g) {
        continue;
      }
      const m = workspaces[j];
      members.push(m);
      total += m.unreadCount;
      if (m.id === g.anchorWorkspaceId) {
        anchor = m;
      }
    }
    out.push(header(g, anchor, isCollapsed, isCollapsed ? total : anchor.unreadCount));
    if (isCollapsed) {
      continue;
    }
    // The anchor has no row of its own: the header is its line.
    for (const m of members) {
      if (m.id !== anchor.id) {
        out.push(row(m, g));
      }
    }
  }

  // Rows whose name also names another line get their directory too, so the
  // user can tell them apart. A header counts by its group's name.
  const counts = new Map<string, number>();
  for (const s of out) {
    const name = s.kind === SECTION_GROUP && s.group !== null && s.group.name !== '' ? s.group.name : displayName(s.ws);
    if (name !== '') {
      counts.set(name, (counts.get(name) ?? 0) + 1);
    }
  }
  for (const s of out) {
    if (s.kind === SECTION_WORKSPACE) {
      s.showDirectory = (counts.get(displayName(s.ws)) ?? 0) > 1;
    }
  }
  return out;
}
