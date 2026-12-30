import { describe, expect, it } from '@ohos/hypium';
import { Workspace, WorkspaceGroup } from '../main/ets/model/CmuxProtocol';
import {
  lastPathSegment,
  NO_WORKSPACE,
  projectWorkspaceSections,
  SECTION_GROUP,
  WorkspaceSection
} from '../main/ets/model/WorkspaceSections';

function ws(id: string, title: string, groupId: string = '', unread: number = 0, pinned: boolean = false,
  directory: string = ''): Workspace {
  const w: Workspace = {
    id: id,
    title: title,
    isSelected: false,
    isPinned: pinned,
    hasUnread: unread > 0,
    unreadCount: unread,
    lastActivityAt: 0,
    preview: '',
    currentDirectory: directory !== '' ? directory : '~/w/' + id,
    groupId: groupId,
    terminals: [],
    macSurfaces: []
  };
  return w;
}

function grp(id: string, name: string, anchor: string, members: string[], isCollapsed: boolean = false,
  isPinned: boolean = false, isEmpty: boolean = false): WorkspaceGroup {
  const g: WorkspaceGroup = {
    id: id,
    name: name,
    isCollapsed: isCollapsed,
    isPinned: isPinned,
    isEmpty: isEmpty,
    anchorWorkspaceId: anchor,
    memberWorkspaceIds: members
  };
  return g;
}

/** The lines of a projection at a glance: "[name+]" a header, "[name-]" collapsed, "id*" a row showing its directory. */
function outline(sections: WorkspaceSection[]): string {
  const parts: string[] = [];
  for (const s of sections) {
    if (s.kind === SECTION_GROUP && s.group !== null) {
      parts.push('[' + s.group.name + (s.collapsed ? '-' : '+') + ']');
    } else if (s.ws !== null) {
      parts.push(s.ws.id + (s.showDirectory ? '*' : ''));
    }
  }
  return parts.join(' ');
}

const NONE: Map<string, boolean> = new Map<string, boolean>();

export default function workspaceSectionsTest() {
  describe('WorkspaceSections', () => {
    it('keepsTheMacOrderWithTheHeaderAsTheAnchorsLineAtTheFirstMember', 0, () => {
      // The Mac lists a member before the anchor (member_workspace_ids does not
      // promise the anchor first). The anchor gets no row of its own, so the
      // other members follow in Mac order.
      const groups: WorkspaceGroup[] = [grp('g1', '工作', 'a1', ['m1', 'a1', 'm2'])];
      const sections = projectWorkspaceSections(
        [ws('m1', 'm1', 'g1'), ws('a1', 'a1', 'g1'), ws('m2', 'm2', 'g1')], groups, NONE);
      expect(outline(sections)).assertEqual('[工作+] m1 m2');
      expect(sections[0].kind).assertEqual(SECTION_GROUP);
      expect(sections[0].ws === null).assertFalse();
      if (sections[0].ws !== null) {
        expect(sections[0].ws.id).assertEqual('a1');
      }
      expect(sections[0].group === null).assertFalse();
      if (sections[0].group !== null) {
        expect(sections[0].group.name).assertEqual('工作');
      }
      // A member row knows its group, to be indented under the header.
      expect(sections[1].group !== null && sections[1].group.name === '工作').assertTrue();
      expect(sections[1].ws !== null && sections[1].ws.id === 'm1').assertTrue();
      // The same group with the anchor first: same lines.
      const anchored = projectWorkspaceSections(
        [ws('a1', 'a1', 'g1'), ws('m1', 'm1', 'g1'), ws('m2', 'm2', 'g1')], groups, NONE);
      expect(outline(anchored)).assertEqual('[工作+] m1 m2');
    });

    it('hidesEmptyGroupsAndNeverResolvesTheirPlaceholderAnchor', 0, () => {
      const groups: WorkspaceGroup[] = [grp('g-empty', '归档', 'g-empty', [], false, false, true), grp('g1', '工作', 'a1', ['a1'])];
      // A workspace that claims the empty group is shown as an ungrouped row.
      const sections = projectWorkspaceSections([ws('a1', 'a1', 'g1'), ws('x', 'x', 'g-empty')], groups, NONE);
      expect(outline(sections)).assertEqual('[工作+] x');
    });

    it('leavesUngroupedRowsWhereTheMacHasThemBetweenGroups', 0, () => {
      const groups: WorkspaceGroup[] = [grp('g1', '工作', 'a1', ['a1', 'm1']), grp('g2', '工具', 'b1', ['b1'])];
      const list: Workspace[] = [ws('a1', 'a1', 'g1'), ws('m1', 'm1', 'g1'), ws('u1', 'u1'), ws('b1', 'b1', 'g2'), ws('u2', 'u2')];
      const sections = projectWorkspaceSections(list, groups, NONE);
      expect(outline(sections)).assertEqual('[工作+] m1 u1 [工具+] u2');
      expect(sections[1].group !== null && sections[1].group.name === '工作').assertTrue();
      expect(sections[2].group === null).assertTrue();
      // No local reordering: a pinned ungrouped row behind an unpinned group stays behind it.
      const pinned: Workspace[] = [ws('a1', 'a1', 'g1'), ws('u1', 'u1', '', 0, true)];
      expect(outline(projectWorkspaceSections(pinned, groups, NONE))).assertEqual('[工作+] u1');
    });

    it('keepsThePinsApartTheHeaderCarriesTheGroupPinRowsTheirOwn', 0, () => {
      const groups: WorkspaceGroup[] = [grp('g1', '工作', 'a1', ['a1', 'm1'], false, true)];
      const sections = projectWorkspaceSections([ws('a1', 'a1', 'g1'), ws('m1', 'm1', 'g1', 0, true)], groups, NONE);
      expect(outline(sections)).assertEqual('[工作+] m1');
      expect(sections[0].group !== null && sections[0].group.isPinned).assertTrue();
      expect(sections[1].ws !== null && sections[1].ws.isPinned).assertTrue();
    });

    it('collapsesFromThisPhoneFirstAndTheMacSecond', 0, () => {
      const groups: WorkspaceGroup[] = [grp('g1', '工作', 'a1', ['a1', 'm1']), grp('g2', '工具', 'b1', ['b1'], true)];
      const list: Workspace[] = [ws('a1', 'a1', 'g1', 2), ws('m1', 'm1', 'g1', 3), ws('b1', 'b1', 'g2', 1)];
      // A collapsed header shows the whole group's unread; an expanded one only the anchor's.
      const decided: Map<string, boolean> = new Map<string, boolean>();
      decided.set('g1', true);
      decided.set('g2', false);
      let sections = projectWorkspaceSections(list, groups, decided);
      expect(outline(sections)).assertEqual('[工作-] [工具+]');
      expect(sections[0].unreadCount).assertEqual(5);
      const expanded: Map<string, boolean> = new Map<string, boolean>();
      expanded.set('g1', false);
      sections = projectWorkspaceSections(list, groups, expanded);
      expect(outline(sections)).assertEqual('[工作+] m1 [工具-]');
      expect(sections[0].unreadCount).assertEqual(2);
      // A group the phone has not decided on yet follows the Mac.
      expect(sections[2].collapsed).assertTrue();
    });

    it('marksRowsWhoseNameRepeatsSoTheyShowTheirDirectory', 0, () => {
      const groups: WorkspaceGroup[] = [grp('g1', '工作', 'a1', ['a1']), grp('g3', 'cmux-Harmony', 'h1', ['h1', 'h2'])];
      const list: Workspace[] = [
        ws('a1', 'api', 'g1'),
        ws('h1', 'cmux-Harmony', 'g3', 0, false, '~/work/cmux-Harmony'),
        ws('h2', 'cmux-Harmony', 'g3', 0, false, '~/forks/cmux-Harmony-web'),
        ws('d1', 'docs', '', 0, false, '~/x/docs'),
        ws('d2', 'docs', '', 0, false, '~/y/docs'),
        ws('u1', 'unique')
      ];
      const sections = projectWorkspaceSections(list, groups, NONE);
      expect(outline(sections)).assertEqual('[工作+] [cmux-Harmony+] h2* d1* d2* u1');
      // The header counts by its group's name; the row under it is told apart by its directory.
      expect(sections[2].showDirectory).assertTrue();
      expect(sections[5].showDirectory).assertFalse();
      // A row with no title is named by its directory, like the row itself shows it.
      const untitled: Workspace[] = [ws('p', '', '', 0, false, '~/p'), ws('q', '', '', 0, false, '~/p')];
      expect(outline(projectWorkspaceSections(untitled, [], NONE))).assertEqual('p* q*');
    });

    it('treatsAGroupIdThatNamesNoGroupAsUngroupedAndAListedMemberAsAMember', 0, () => {
      const groups: WorkspaceGroup[] = [grp('g1', '工作', 'a1', ['a1', 'm9'])];
      const list: Workspace[] = [ws('a1', 'a1', 'g1'), ws('m9', 'm9'), ws('lost', 'lost', 'nope')];
      expect(outline(projectWorkspaceSections(list, groups, NONE))).assertEqual('[工作+] m9 lost');
    });

    it('stillHeadsAGroupWhoseAnchorTheMacDoesNotList', 0, () => {
      const groups: WorkspaceGroup[] = [grp('g1', '工作', 'gone', ['gone', 'm1'])];
      const sections = projectWorkspaceSections([ws('m1', 'm1', 'g1', 4)], groups, NONE);
      expect(outline(sections)).assertEqual('[工作+] m1');
      // The header then has nothing to show or open: an empty stand-in, not a null to guard.
      expect(sections[0].ws === NO_WORKSPACE).assertTrue();
      expect(sections[0].unreadCount).assertEqual(0);
      const collapsed: Map<string, boolean> = new Map<string, boolean>();
      collapsed.set('g1', true);
      expect(projectWorkspaceSections([ws('m1', 'm1', 'g1', 4)], groups, collapsed)[0].unreadCount).assertEqual(4);
    });

    it('isThePlainListWithoutGroups', 0, () => {
      expect(outline(projectWorkspaceSections([ws('a', 'a'), ws('b', 'b')], [], NONE))).assertEqual('a b');
      expect(projectWorkspaceSections([], [], NONE).length).assertEqual(0);
    });

    it('namesTheDirectoryARowShows', 0, () => {
      expect(lastPathSegment('~/work/api-server')).assertEqual('api-server');
      expect(lastPathSegment('/Users/me/proj/')).assertEqual('proj');
      expect(lastPathSegment('~')).assertEqual('~');
      expect(lastPathSegment('/')).assertEqual('/');
      expect(lastPathSegment('')).assertEqual('');
    });
  });
}
