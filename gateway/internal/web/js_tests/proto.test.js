'use strict';
// Unit tests for the web client's DOM-free logic. Run with `node --test`
// (go test runs them too when Node is installed).

const test = require('node:test');
const assert = require('node:assert/strict');
const P = require('../static/proto.js');

test('charWidth tables are sorted and widths follow wcwidth rules', () => {
  assert.equal(P.rangesAreSorted(), true);
  assert.equal(P.charWidth(0x61), 1);
  assert.equal(P.charWidth(0x1B), 0);
  assert.equal(P.charWidth(0x4E2D), 2);
  assert.equal(P.charWidth(0x3000), 2);
  assert.equal(P.charWidth(0x1F600), 2);
  assert.equal(P.charWidth(0x0301), 0);
  assert.equal(P.charWidth(0xFE0F), 0);
  assert.equal(P.charWidth(0x200D), 0);
  assert.equal(P.charWidth(0x1160), 0);
  assert.equal(P.charWidth(0xAC00), 2);
});

test('layoutSpan places clusters on consecutive columns', () => {
  assert.deepEqual(P.layoutSpan('ab', 3), [
    { text: 'a', column: 3, width: 1 },
    { text: 'b', column: 4, width: 1 }
  ]);
  assert.equal(P.spanWidth('中文'), 4);
  assert.equal(P.spanWidth('a中'), 3);
  assert.equal(P.spanWidth(''), 0);
});

test('layoutSpan keeps combining marks and joined sequences together', () => {
  const clusters = P.layoutSpan('e\u0301x', 0);
  assert.equal(clusters.length, 2);
  assert.equal(clusters[0].text, 'e\u0301');
  assert.equal(clusters[1].column, 1);

  const family = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}';
  const joined = P.layoutSpan(family, 5);
  assert.equal(joined.length, 1);
  assert.equal(joined[0].text, family);
  assert.equal(joined[0].column, 5);
  assert.equal(joined[0].width, 2);

  const leading = P.layoutSpan('\u0301a', 0);
  assert.equal(leading.length, 1);
  assert.equal(leading[0].text, 'a');
});

function span(row, column, text) {
  return { row: row, column: column, styleId: 0, text: text };
}

function grid(full, epoch, revision, spans, cleared) {
  return {
    surfaceId: 's', columns: 4, rows: 3, full: full, styles: [], rowSpans: spans,
    clearedRows: cleared || [], cursor: null, renderEpoch: epoch, renderRevision: revision
  };
}

test('GridModel applies full frames and detects unchanged ones', () => {
  const m = new P.GridModel();
  assert.equal(m.isEmpty(), true);
  assert.equal(m.apply(grid(true, 'e1', 1, [span(0, 0, 'abc'), span(2, 1, 'z')])), P.ApplyResult.CHANGED);
  assert.equal(m.columns, 4);
  assert.equal(m.rows, 3);
  assert.equal(m.textForRow(0), 'abc');
  assert.equal(m.textForRow(1), '');
  assert.equal(m.textForRow(2), 'z');
  assert.equal(m.apply(grid(true, 'e1', 1, [span(0, 0, 'abc'), span(2, 1, 'z')])), P.ApplyResult.UNCHANGED);
  assert.equal(m.apply(grid(true, 'e1', 2, [span(0, 0, 'new')])), P.ApplyResult.CHANGED);
  assert.equal(m.textForRow(0), 'new');
  assert.equal(m.textForRow(2), '');
});

test('GridModel follows the active screen, so a full-screen app is noticed', () => {
  const m = new P.GridModel();
  assert.equal(m.activeScreen, 'primary');
  m.apply(grid(true, 'e1', 1, [span(0, 0, 'abc')]));
  // The frame's active_screen is part of the signature: a TUI taking the screen is a change.
  const alt = grid(true, 'e1', 2, [span(0, 0, 'abc')]);
  alt.activeScreen = 'alternate';
  assert.equal(m.apply(alt), P.ApplyResult.CHANGED);
  assert.equal(m.activeScreen, 'alternate');
  const back = grid(true, 'e1', 3, [span(0, 0, 'abc')]);
  back.activeScreen = 'primary';
  assert.equal(m.apply(back), P.ApplyResult.CHANGED);
  assert.equal(m.activeScreen, 'primary');
});

test('GridModel decides "unchanged" from the content, not render_revision', () => {
  // On a real cmux every capture bumps render_revision, idle terminal or not.
  const m = new P.GridModel();
  const base = grid(true, 'e1', 1, [span(0, 0, 'idle')]);
  m.apply(base);
  assert.equal(m.apply({ ...base, renderRevision: 2 }), P.ApplyResult.UNCHANGED);
  assert.equal(m.apply({ ...base, renderRevision: 3, cursor: { row: 1, column: 0, visible: true } }), P.ApplyResult.CHANGED);
  assert.equal(m.apply({ ...base, renderRevision: 4, cursor: { row: 1, column: 0, visible: true } }), P.ApplyResult.UNCHANGED);
  assert.equal(m.apply({ ...base, renderRevision: 5, background: '#000' }), P.ApplyResult.CHANGED);
  assert.equal(m.apply({ ...base, renderRevision: 6, background: '#000', renderEpoch: 'e2' }), P.ApplyResult.CHANGED);
});

test('GridModel applies deltas to the listed rows only', () => {
  const m = new P.GridModel();
  m.apply(grid(true, 'e1', 1, [span(0, 0, 'aaa'), span(1, 0, 'bbb'), span(2, 0, 'ccc')]));
  assert.equal(m.apply(grid(false, 'e1', 2, [span(1, 0, 'XY')])), P.ApplyResult.CHANGED);
  assert.equal(m.textForRow(0), 'aaa');
  assert.equal(m.textForRow(1), 'XY');
  assert.equal(m.textForRow(2), 'ccc');
  assert.equal(m.apply(grid(false, 'e1', 3, [], [0])), P.ApplyResult.CHANGED);
  assert.equal(m.textForRow(0), '');
  assert.equal(m.apply(grid(false, 'e1', 3, [])), P.ApplyResult.UNCHANGED);
});

test('GridModel asks for a full frame when a delta cannot be placed', () => {
  const m = new P.GridModel();
  m.apply(grid(true, 'e1', 1, [span(0, 0, 'aaa')]));
  assert.equal(m.apply(grid(false, 'e2', 2, [span(1, 0, 'b')])), P.ApplyResult.NEEDS_FULL);
  assert.equal(m.textForRow(0), 'aaa');
  const resized = grid(false, 'e1', 2, [span(1, 0, 'b')]);
  resized.columns = 40;
  assert.equal(m.apply(resized), P.ApplyResult.NEEDS_FULL);
});

test('GridModel reshapes must be asked before the frame is applied', () => {
  const m = new P.GridModel();
  m.apply(grid(true, 'e1', 1, [span(0, 0, 'aaa')]));
  // Same shape again: the canvas can stay.
  assert.equal(m.reshapes(grid(true, 'e1', 2, [span(0, 0, 'bbb')])), false);
  // The Mac resized its window: the canvas has to follow.
  const wider = grid(true, 'e1', 3, [span(0, 0, 'ccc')]);
  wider.columns = 40;
  assert.equal(m.reshapes(wider), true);
  m.apply(wider);
  // Too late now: the model already has the new shape.
  assert.equal(m.reshapes(wider), false);
});

test('GridModel ignores out-of-range spans and unknown styles fall back', () => {
  const m = new P.GridModel();
  m.apply(grid(true, 'e1', 1, [span(99, 0, 'nope'), span(-1, 0, 'nope'), span(1, 0, 'yes')]));
  assert.equal(m.textForRow(1), 'yes');
  assert.equal(m.styleFor(42).id, 0);
});

test('decodeReplay reads a replay result', () => {
  const result = JSON.parse(`{"surface_id":"s1","render_grid":{
    "format":"cmux.render-grid.v1","surface_id":"s1","state_seq":12,"render_epoch":"epoch-1","render_revision":57,
    "columns":3,"rows":2,"cursor":{"row":1,"column":2,"visible":true},"full":true,"cleared_rows":[],
    "styles":[{"id":0},{"id":3,"foreground":"#ff0000","bold":true}],
    "row_spans":[{"row":0,"column":0,"style_id":3,"text":"$ ls"},{"row":1,"column":0,"style_id":0,"text":"中文"}],
    "terminal_foreground":"#cccccc","terminal_background":"#111111"}}`);
  const g = P.decodeReplay(result);
  assert.notEqual(g, null);
  assert.equal(g.columns, 3);
  assert.equal(g.rows, 2);
  assert.equal(g.renderRevision, 57);
  assert.equal(g.rowSpans.length, 2);
  assert.equal(g.rowSpans[0].styleId, 3);
  assert.equal(g.styles[1].bold, true);
  assert.equal(g.styles[1].foreground, '#ff0000');
  assert.equal(g.background, '#111111');
  assert.equal(g.cursor.row, 1);
  assert.equal(P.decodeReplay({ render_grid: { columns: 0, rows: 0 } }), null);
  assert.equal(P.decodeReplay(null), null);
});

test('decodeWorkspaceList reads the shape the local socket really sends', () => {
  // Verified against a real cmux on 2026-12-29: a terminal's id is "id", the
  // answer has no host_status, and groups travel beside the workspaces.
  const r = P.decodeWorkspaceList(JSON.parse(`{
    "workspaces":[
      {"id":"w1","title":"api","window_id":null,"description":null,"is_selected":true,"is_pinned":true,"has_unread":true,
       "unread_count":3,"last_activity_at":1700000000.5,"preview":null,"preview_at":null,"group_id":"g1",
       "custom_color":null,"current_directory":"/tmp","simulators":[],
       "surfaces":[{"surface_id":"s1","kind":"terminal","title":"zsh","is_focused":false,"file_path":null},
                   {"surface_id":"b1","kind":"browser","title":"docs","is_focused":false,"file_path":null},
                   {"surface_id":"t9","kind":"todo","title":"待办","is_focused":false,"file_path":null,
                    "todo":{"status":"working","status_hidden":false,"items":[{"id":"i1","text":"first","state":"pending","origin":"user"}]}}],
       "terminals":[{"id":"s0","title":"first","current_directory":"/tmp","is_ready":true,"is_focused":false,
                     "agent_source":null,"agent_state":null},
                    {"id":"s1","title":"zsh","current_directory":"/tmp","is_ready":true,"is_focused":true,
                     "agent_source":"claude","agent_state":"running"}]},
      {"id":"w2","title":"docs","group_id":null,"preview":null,"terminals":[]},
      {"title":"no id"}],
    "groups":[{"id":"g1","name":"cmux-Harmony","is_collapsed":false,"member_workspace_ids":["w1"]}]}`));
  assert.equal(r.workspaces.length, 2);
  assert.equal(r.workspaces[0].isSelected, true);
  assert.equal(r.workspaces[0].unreadCount, 3);
  assert.equal(r.workspaces[0].groupId, 'g1');
  assert.equal(r.workspaces[0].preview, '');
  assert.deepEqual(r.workspaces[0].terminals.map((t) => t.surfaceId), ['s0', 's1']);
  assert.equal(r.workspaces[0].terminals[1].isFocused, true);
  // Only the non-terminal surfaces are kept: terminals[] already has the rest.
  // A todo surface carries its checklist snapshot; others decode it to null.
  assert.deepEqual(r.workspaces[0].macSurfaces, [
    { surfaceId: 'b1', kind: 'browser', title: 'docs', todo: null },
    { surfaceId: 't9', kind: 'todo', title: '待办', todo: { status: 'working', statusHidden: false, items: [{ id: 'i1', text: 'first', state: 'pending', origin: 'user' }] } }
  ]);
  assert.equal(r.workspaces[1].groupId, '');
  assert.equal(r.workspaces[1].terminals.length, 0);
  assert.deepEqual(r.workspaces[1].macSurfaces, []);
  assert.equal(r.groups.length, 1);
  assert.equal(r.groups[0].name, 'cmux-Harmony');
  assert.equal(r.hostStatus, null);
});

test('primaryTerminal prefers the focused terminal', () => {
  const r = P.decodeWorkspaceList(JSON.parse(`{"workspaces":[
    {"id":"w1","terminals":[{"id":"a"},{"id":"b","is_focused":true},{"id":"c"}]},
    {"id":"w2","terminals":[{"id":"a"},{"id":"c"}]},
    {"id":"w3","terminals":[]}],"groups":[]}`));
  assert.equal(P.primaryTerminal(r.workspaces[0]).surfaceId, 'b');
  assert.equal(P.primaryTerminal(r.workspaces[1]).surfaceId, 'a');
  assert.equal(P.primaryTerminal(r.workspaces[2]), null);
  assert.equal(P.primaryTerminal(null), null);
});

test('decodeWorkspaceList still reads a host_status when one is sent', () => {
  const r = P.decodeWorkspaceList(JSON.parse(`{"workspaces":[],"host_status":{"mac_display_name":"Studio","capabilities":["terminal.replay.v1"]}}`));
  assert.equal(r.hostStatus.macDisplayName, 'Studio');
});

test('the new terminal comes out of a split, the text out of a read', () => {
  // surface.split's answer as cmux v0.65.2.2 writes it.
  const split = P.decodeSplitSurface({
    window_id: '3F2A9C1E', window_ref: 'window:1', workspace_id: 'w1', workspace_ref: 'workspace:3',
    pane_id: 'p1', pane_ref: 'pane:2', surface_id: 's9', surface_ref: 'surface:4', type: null
  });
  assert.equal(split, 's9');
  assert.equal(P.decodeSplitSurface({ workspace_id: 'w1' }), '');
  assert.equal(P.decodeSplitSurface(null), '');
  // surface.read_text answers the text and a base64 copy of the same bytes.
  assert.equal(P.decodeSurfaceText({ text: '$ ls\nREADME.md\n$ ', base64: 'JCBscw==', surface_id: 's1' }), '$ ls\nREADME.md\n$ ');
  assert.equal(P.decodeSurfaceText({ text: '' }), '');
  assert.equal(P.decodeSurfaceText(null), '');
});

test('a question reply is one string per question: labels joined, or the custom text', () => {
  // As cmux's own card composes it (FeedPanelView.composedAnswers): the picked
  // options' labels in the options' order, and free text for a custom answer.
  const questions = [
    { id: 'q1', multiSelect: true, header: '', prompt: '', options: [
      { id: 'eslint', label: 'ESLint', description: '' }, { id: 'prettier', label: 'Prettier', description: '' }] },
    { id: 'q2', multiSelect: false, header: '', prompt: '', options: [
      { id: 'rebase', label: 'Rebase', description: '' }, { id: 'merge', label: 'Merge', description: '' }] }
  ];
  const pick = (...ids) => ({ optionIds: ids, customText: '' });
  // Nothing is sent until every question is answered.
  assert.equal(P.composeQuestionSelections(questions, [pick('prettier', 'eslint'), pick()]), null);
  assert.equal(P.composeQuestionSelections(questions, []), null);
  assert.equal(P.composeQuestionSelections([], []), null);
  // Labels, in the options' order whatever the picking order; never the ids.
  assert.deepEqual(P.composeQuestionSelections(questions, [pick('prettier', 'eslint'), pick('merge')]), ['ESLint, Prettier', 'Merge']);
  // A custom answer is the trimmed text; whitespace alone is no answer.
  const custom = { optionIds: [P.CUSTOM_ANSWER_ID], customText: '  keep both  ' };
  assert.deepEqual(P.composeQuestionSelections(questions, [pick('eslint'), custom]), ['ESLint', 'keep both']);
  assert.equal(P.composeQuestionSelections(questions, [pick('eslint'), { optionIds: [P.CUSTOM_ANSWER_ID], customText: '   ' }]), null);
  // Options left in the draft beside a custom answer do not count: the custom answer wins.
  assert.deepEqual(P.composeQuestionSelections(questions, [{ optionIds: [P.CUSTOM_ANSWER_ID, 'eslint'], customText: 'none' }, pick('merge')]), ['none', 'Merge']);
});

test('decodeWorkspaceList reads every field of groups[] as a real cmux sends them', () => {
  // Shapes checked against cmux v0.65.2.2 (TerminalController+MobileWorkspaceList.swift):
  // an empty group's anchor id is a placeholder equal to the group id.
  const r = P.decodeWorkspaceList(JSON.parse(`{"workspaces":[],"groups":[
    {"id":"g1","name":"工作","is_collapsed":false,"is_pinned":true,"icon_symbol":"briefcase","is_empty":false,
     "anchor_workspace_id":"w1","member_workspace_ids":["w1","w2"],
     "anchor_workspace_provenance":"generated","anchor_workspace_is_generated":true},
    {"id":"g2","name":"归档","is_collapsed":true,"is_pinned":false,"icon_symbol":null,"is_empty":true,
     "anchor_workspace_id":"g2","member_workspace_ids":[],
     "anchor_workspace_provenance":"unknown","anchor_workspace_is_generated":false}]}`));
  assert.equal(r.groups.length, 2);
  assert.deepEqual(r.groups[0], {
    id: 'g1', name: '工作', isCollapsed: false, isPinned: true, isEmpty: false,
    anchorWorkspaceId: 'w1', memberWorkspaceIds: ['w1', 'w2']
  });
  assert.deepEqual(r.groups[1], {
    id: 'g2', name: '归档', isCollapsed: true, isPinned: false, isEmpty: true,
    anchorWorkspaceId: 'g2', memberWorkspaceIds: []
  });
  assert.deepEqual(P.decodeWorkspaceList(null).groups, []);
});

// ---------------------------------------------------------------- grouped list

function ws(id, title, extra) {
  return Object.assign({
    id: id, title: title, isSelected: false, isPinned: false, hasUnread: false, unreadCount: 0,
    lastActivityAt: 0, preview: '', currentDirectory: '~/w/' + id, groupId: '', terminals: []
  }, extra || {});
}

function grp(id, name, anchor, members, extra) {
  return Object.assign({
    id: id, name: name, isCollapsed: false, isPinned: false, isEmpty: false,
    anchorWorkspaceId: anchor, memberWorkspaceIds: members
  }, extra || {});
}

/** The lines of a projection at a glance: "[name+]" a header, "[name-]" collapsed, "id*" a row showing its directory. */
function outline(sections) {
  return sections.map((s) => s.kind === P.SECTION_GROUP
    ? '[' + s.group.name + (s.collapsed ? '-' : '+') + ']'
    : s.ws.id + (s.showDirectory ? '*' : ''));
}

const NONE = new Map();

test('projectWorkspaceSections keeps the Mac order; the header is the anchor\'s line and stands at the first member', () => {
  // The Mac lists a member before the anchor (member_workspace_ids does not
  // promise the anchor first; the iOS client defends against it too). The
  // anchor gets no row of its own, so the other members follow in Mac order.
  const groups = [grp('g1', '工作', 'a1', ['m1', 'a1', 'm2'])];
  const sections = P.projectWorkspaceSections([ws('m1', 'm1', { groupId: 'g1' }), ws('a1', 'a1', { groupId: 'g1' }), ws('m2', 'm2', { groupId: 'g1' })], groups, NONE);
  assert.deepEqual(outline(sections), ['[工作+]', 'm1', 'm2']);
  assert.equal(sections[0].ws.id, 'a1');
  assert.equal(sections[0].group.name, '工作');
  assert.equal(sections[1].group.name, '工作'); // a member row knows its group, to be indented under the header
  assert.equal(sections[1].ws.id, 'm1');
  // The same group with the anchor first: same lines.
  assert.deepEqual(outline(P.projectWorkspaceSections([ws('a1', 'a1', { groupId: 'g1' }), ws('m1', 'm1', { groupId: 'g1' }), ws('m2', 'm2', { groupId: 'g1' })], groups, NONE)), ['[工作+]', 'm1', 'm2']);
});

test('projectWorkspaceSections hides empty groups and never resolves their placeholder anchor', () => {
  const groups = [grp('g-empty', '归档', 'g-empty', [], { isEmpty: true }), grp('g1', '工作', 'a1', ['a1'])];
  // A workspace that claims the empty group is shown as an ungrouped row.
  const sections = P.projectWorkspaceSections([ws('a1', 'a1', { groupId: 'g1' }), ws('x', 'x', { groupId: 'g-empty' })], groups, NONE);
  assert.deepEqual(outline(sections), ['[工作+]', 'x']);
});

test('projectWorkspaceSections leaves ungrouped rows where the Mac has them, between groups', () => {
  const groups = [grp('g1', '工作', 'a1', ['a1', 'm1']), grp('g2', '工具', 'b1', ['b1'])];
  const list = [ws('a1', 'a1', { groupId: 'g1' }), ws('m1', 'm1', { groupId: 'g1' }), ws('u1', 'u1'), ws('b1', 'b1', { groupId: 'g2' }), ws('u2', 'u2')];
  const sections = P.projectWorkspaceSections(list, groups, NONE);
  assert.deepEqual(outline(sections), ['[工作+]', 'm1', 'u1', '[工具+]', 'u2']);
  assert.equal(sections[1].group.name, '工作');
  assert.equal(sections[2].group, null); // an ungrouped row
  // No local reordering: a pinned ungrouped row behind an unpinned group stays behind it.
  const pinned = [ws('a1', 'a1', { groupId: 'g1' }), ws('u1', 'u1', { isPinned: true })];
  assert.deepEqual(outline(P.projectWorkspaceSections(pinned, groups, NONE)), ['[工作+]', 'u1']);
});

test('projectWorkspaceSections keeps the pins apart: the header carries the group pin, rows their own', () => {
  const groups = [grp('g1', '工作', 'a1', ['a1', 'm1'], { isPinned: true })];
  const sections = P.projectWorkspaceSections([ws('a1', 'a1', { groupId: 'g1' }), ws('m1', 'm1', { groupId: 'g1', isPinned: true })], groups, NONE);
  assert.deepEqual(outline(sections), ['[工作+]', 'm1']);
  assert.equal(sections[0].group.isPinned, true);
  assert.equal(sections[1].ws.isPinned, true);
});

test('projectWorkspaceSections collapses from this phone first and the Mac second', () => {
  const groups = [grp('g1', '工作', 'a1', ['a1', 'm1']), grp('g2', '工具', 'b1', ['b1'], { isCollapsed: true })];
  const list = [ws('a1', 'a1', { groupId: 'g1', unreadCount: 2 }), ws('m1', 'm1', { groupId: 'g1', unreadCount: 3 }), ws('b1', 'b1', { groupId: 'g2', unreadCount: 1 })];
  // A collapsed header shows the whole group's unread; an expanded one only the anchor's.
  let sections = P.projectWorkspaceSections(list, groups, new Map([['g1', true], ['g2', false]]));
  assert.deepEqual(outline(sections), ['[工作-]', '[工具+]']);
  assert.equal(sections[0].unreadCount, 5);
  sections = P.projectWorkspaceSections(list, groups, new Map([['g1', false]]));
  assert.deepEqual(outline(sections), ['[工作+]', 'm1', '[工具-]']);
  assert.equal(sections[0].unreadCount, 2);
  // A group the phone has not decided on yet follows the Mac.
  assert.equal(sections[2].collapsed, true);
});

test('projectWorkspaceSections marks rows whose name repeats, so they show their directory', () => {
  const groups = [grp('g1', '工作', 'a1', ['a1']), grp('g3', 'cmux-Harmony', 'h1', ['h1', 'h2'])];
  const list = [
    ws('a1', 'api', { groupId: 'g1' }),
    ws('h1', 'cmux-Harmony', { groupId: 'g3', currentDirectory: '~/work/cmux-Harmony' }),
    ws('h2', 'cmux-Harmony', { groupId: 'g3', currentDirectory: '~/forks/cmux-Harmony-web' }),
    ws('d1', 'docs', { currentDirectory: '~/x/docs' }),
    ws('d2', 'docs', { currentDirectory: '~/y/docs' }),
    ws('u1', 'unique')
  ];
  const sections = P.projectWorkspaceSections(list, groups, NONE);
  assert.deepEqual(outline(sections), ['[工作+]', '[cmux-Harmony+]', 'h2*', 'd1*', 'd2*', 'u1']);
  // The header counts by its group's name; the row under it is told apart by its directory.
  assert.equal(sections[2].showDirectory, true);
  assert.equal(sections[5].showDirectory, false);
  // A row with no title is named by its directory, like the row itself shows it.
  const untitled = P.projectWorkspaceSections([ws('p', '', { currentDirectory: '~/p' }), ws('q', '~/p')], [], NONE);
  assert.deepEqual(outline(untitled), ['p*', 'q*']);
});

test('projectWorkspaceSections treats a group_id that names no group as ungrouped, and a listed member as a member', () => {
  const groups = [grp('g1', '工作', 'a1', ['a1', 'm9'])];
  const list = [ws('a1', 'a1', { groupId: 'g1' }), ws('m9', 'm9'), ws('lost', 'lost', { groupId: 'nope' })];
  assert.deepEqual(outline(P.projectWorkspaceSections(list, groups, NONE)), ['[工作+]', 'm9', 'lost']);
});

test('projectWorkspaceSections still heads a group whose anchor the Mac does not list', () => {
  const groups = [grp('g1', '工作', 'gone', ['gone', 'm1'])];
  const sections = P.projectWorkspaceSections([ws('m1', 'm1', { groupId: 'g1', unreadCount: 4 })], groups, NONE);
  assert.deepEqual(outline(sections), ['[工作+]', 'm1']);
  // The header then has nothing to show or open: an empty stand-in, not a null to guard.
  assert.equal(sections[0].ws, P.NO_WORKSPACE);
  assert.equal(sections[0].unreadCount, 0);
  assert.equal(P.projectWorkspaceSections([ws('m1', 'm1', { groupId: 'g1', unreadCount: 4 })], groups, new Map([['g1', true]]))[0].unreadCount, 4);
});

test('projectWorkspaceSections without groups is the plain list', () => {
  assert.deepEqual(outline(P.projectWorkspaceSections([ws('a', 'a'), ws('b', 'b')], [], NONE)), ['a', 'b']);
  assert.deepEqual(P.projectWorkspaceSections([], [], NONE), []);
});

test('lastPathSegment names the directory a row shows', () => {
  assert.equal(P.lastPathSegment('~/work/api-server'), 'api-server');
  assert.equal(P.lastPathSegment('/Users/me/proj/'), 'proj');
  assert.equal(P.lastPathSegment('~'), '~');
  assert.equal(P.lastPathSegment('/'), '/');
  assert.equal(P.lastPathSegment(''), '');
});

// ---------------------------------------------------------------- search and filter

const term = (title) => ({ surfaceId: 't-' + title, title: title, isFocused: false });

test('a query narrows the list flat, pinned first, matching name, preview, directory, terminal and group', () => {
  const groups = [grp('g1', '工作', 'a1', ['a1', 'm1'])];
  const list = [
    ws('a1', 'api-server', { groupId: 'g1', isPinned: false, preview: 'Tests passed' }),
    ws('m1', 'm1', { groupId: 'g1', currentDirectory: '~/work/m1', terminals: [term('zsh'), term('Postgres')] }),
    ws('u1', 'api-client', { isPinned: true }),
    ws('u2', 'API docs', { hasUnread: true })
  ];
  // Grouped while nothing narrows the list; flat as soon as something does.
  assert.equal(P.filterIsActive({ query: '', unreadOnly: false }), false);
  assert.equal(P.filterIsActive({ query: '   ', unreadOnly: false }), false);
  assert.equal(P.filterIsActive({ query: '', unreadOnly: true }), true);
  assert.deepEqual(outline(P.projectWorkspaceSections(list, groups, NONE)), ['[工作+]', 'm1', 'u1', 'u2']);
  const filter = (query, unreadOnly) => P.filterWorkspaceSections(list, groups, { query: query, unreadOnly: !!unreadOnly });
  // Case-insensitive on the title; the pinned match comes first even though the Mac lists it last.
  assert.deepEqual(outline(filter('api', false)), ['u1', 'a1', 'u2']);
  // Preview, terminal title and directory (the last two case-insensitively too).
  assert.deepEqual(outline(filter('tests', false)), ['a1']);
  assert.deepEqual(outline(filter('postgres', false)), ['m1']);
  assert.deepEqual(outline(filter('work/m1', false)), ['m1']);
  // The group's name finds every member, with no header in a flat list.
  assert.deepEqual(outline(filter('工作', false)), ['a1', 'm1']);
  // A query is trimmed; spaces alone do not narrow (the list stays grouped, see filterIsActive).
  assert.deepEqual(outline(filter('  api  ', false)), ['u1', 'a1', 'u2']);
  assert.deepEqual(outline(filter('   ', false)), ['u1', 'a1', 'm1', 'u2']);
  assert.deepEqual(outline(P.projectWorkspaceSections(list, groups, NONE)).length, 4);
  // Unread only: matching rows in the Mac's order, no reordering.
  assert.deepEqual(outline(filter('', true)), ['u2']);
  assert.deepEqual(outline(filter('api', true)), ['u2']);
  // Nothing matches: an empty list, not the unfiltered one.
  assert.deepEqual(filter('nope', false), []);
  // A row with no title is named by its directory, as the row shows it.
  assert.deepEqual(outline(P.filterWorkspaceSections([ws('p', '', { currentDirectory: '~/proj/x' })], [], { query: 'proj', unreadOnly: false })), ['p']);
  // Same names among the matches show their directory.
  const twins = [ws('h1', 'cmux', { currentDirectory: '~/a/cmux' }), ws('h2', 'cmux', { currentDirectory: '~/b/cmux' })];
  assert.deepEqual(outline(P.filterWorkspaceSections(twins, [], { query: 'cmux', unreadOnly: false })), ['h1*', 'h2*']);
});

test('the group of a workspace follows the projection\'s rule', () => {
  const groups = [grp('g1', '工作', 'a1', ['a1', 'm9']), grp('g-empty', '归档', 'g-empty', [], { isEmpty: true })];
  assert.equal(P.groupOfWorkspace(ws('a1', 'a1', { groupId: 'g1' }), groups).name, '工作');
  // Listed as a member though its group_id does not say so.
  assert.equal(P.groupOfWorkspace(ws('m9', 'm9'), groups).name, '工作');
  assert.equal(P.groupOfWorkspace(ws('u', 'u'), groups), null);
  assert.equal(P.groupOfWorkspace(ws('x', 'x', { groupId: 'g-empty' }), groups), null);
});

test('the back button counts the other unread workspaces and caps at 99+', () => {
  const list = [ws('a', 'a', { hasUnread: true }), ws('b', 'b'), ws('c', 'c', { hasUnread: true }), ws('d', 'd', { hasUnread: true })];
  assert.equal(P.unreadWorkspaceCount(list, 'a'), 2);
  assert.equal(P.unreadWorkspaceCount(list, ''), 3);
  assert.equal(P.badgeCount(3), '3');
  assert.equal(P.badgeCount(99), '99');
  assert.equal(P.badgeCount(100), '99+');
});

test('decodeFeedList keeps only actionable items', () => {
  const items = P.decodeFeedList(JSON.parse(`{"items":[
    {"id":"i1","kind":"permissionRequest","status":"pending","request_id":"r1","tool_name":"Bash",
     "tool_input":{"command":"rm -rf build"},"workspace_title":"api"},
    {"id":"i2","kind":"question","status":"pending","request_id":"r2",
     "questions":[{"id":"q1","multi_select":true,"header":"Style","prompt":"Which?",
       "options":[{"id":"a","label":"A"},{"id":"b","label":"B","description":"second"}]}]},
    {"id":"i3","kind":"toolUse","status":"telemetry","request_id":"r3"},
    {"id":"i4","kind":"permissionRequest","status":"pending"}]}`));
  assert.equal(items.length, 2);
  assert.equal(items[0].kind, P.FEED_KIND.PERMISSION);
  assert.equal(items[0].toolInput, '{"command":"rm -rf build"}');
  assert.equal(items[1].kind, P.FEED_KIND.QUESTION);
  assert.equal(items[1].questions[0].options[1].description, 'second');
});

test('a settled feed row keeps what it was decided, and reads as its conclusion', () => {
  const items = P.decodeFeedList(JSON.parse(`{"revision":7,"items":[
    {"id":"s1","kind":"permissionRequest","status":"resolved","request_id":"r1","tool_name":"Bash",
     "decision":{"kind":"permission","mode":"always"},"resolved_at":"2026-12-30T10:00:00.000Z"},
    {"id":"s2","kind":"exitPlan","status":"resolved","request_id":"r2",
     "decision":{"kind":"exit_plan","mode":"manual","feedback":"add a rollback step"},"resolved_at":"2026-12-30T10:01:00.000Z"},
    {"id":"s3","kind":"exitPlan","status":"resolved","request_id":"r3","decision":{"kind":"exit_plan","mode":"autoAccept"}},
    {"id":"s4","kind":"question","status":"resolved","request_id":"r4",
     "decision":{"kind":"question","selections":["ESLint","Merge"]},"resolved_at":"2026-12-30T10:02:00.000Z"},
    {"id":"s5","kind":"permissionRequest","status":"expired","request_id":"r5","resolved_at":"2026-12-30T10:03:00.000Z"},
    {"id":"s6","kind":"permissionRequest","status":"pending","request_id":"r6"},
    {"id":"s7","kind":"permissionRequest","status":"resolved","request_id":"r7","decision":{"kind":"permission","mode":"deny"}}]}`));
  assert.equal(items.length, 7);
  const [s1, s2, s3, s4, s5, s6, s7] = items;
  assert.equal(s1.decisionKind, 'permission');
  assert.equal(s1.decisionMode, 'always');
  assert.equal(s1.resolvedAt, '2026-12-30T10:00:00.000Z');
  assert.equal(s2.decisionFeedback, 'add a rollback step');
  assert.deepEqual(s4.decisionSelections, ['ESLint', 'Merge']);
  assert.equal(s5.decisionKind, '');
  assert.deepEqual(s5.decisionSelections, []);
  // The conclusion line of each, as the official app's.
  assert.equal(P.conclusionOf(s1), P.CONCLUSION.ALWAYS);
  assert.equal(P.conclusionOf(s2), P.CONCLUSION.REVISED);
  assert.equal(P.conclusionOf(s3), P.CONCLUSION.APPROVED);
  assert.equal(P.conclusionOf(s4), P.CONCLUSION.ANSWERED);
  assert.equal(P.conclusionOf(s5), P.CONCLUSION.EXPIRED);
  assert.equal(P.conclusionOf(s6), '');
  assert.equal(P.conclusionOf(s7), P.CONCLUSION.DENIED);
  assert.equal(P.conclusionOf(Object.assign({}, s1, { decisionMode: 'once' })), P.CONCLUSION.ONCE);
  assert.equal(P.conclusionOf(Object.assign({}, s1, { decisionMode: 'all' })), P.CONCLUSION.ALL);
  assert.equal(P.conclusionOf(Object.assign({}, s1, { decisionMode: 'bypass' })), P.CONCLUSION.BYPASS);
});

test('looking back: history rows stack above the screen, oldest first, and the fetch depth doubles up to the cap', () => {
  assert.equal(P.HISTORY_FIRST_ROWS, 500);
  assert.equal(P.HISTORY_MAX_ROWS, 4000);
  assert.equal(P.nextHistoryRows(0), 500);
  assert.equal(P.nextHistoryRows(500), 1000);
  assert.equal(P.nextHistoryRows(2000), 4000);
  // At the cap there is nothing left to ask for.
  assert.equal(P.nextHistoryRows(4000), 0);

  // A history frame keeps scrollback_spans (a live poll's is empty).
  const frame = P.decodeReplay({ render_grid: {
    columns: 10, rows: 2, styles: [{ id: 1, foreground: '#ff0000' }],
    row_spans: [{ row: 0, column: 0, style_id: 1, text: 'screen 0' }, { row: 1, column: 0, style_id: 1, text: 'screen 1' }],
    scrollback_rows: 3,
    scrollback_spans: [{ row: 0, column: 0, style_id: 1, text: 'old' }, { row: 2, column: 0, style_id: 1, text: 'newer' }, { row: 1, column: 0, style_id: 1, text: 'middle' }],
    cursor: null, full: true
  } });
  assert.equal(frame.scrollbackRows, 3);
  assert.equal(frame.scrollbackSpans.length, 3);

  const m = new P.ScrollbackModel();
  assert.equal(m.isEmpty, true);
  // Only the grid that is on screen fits: same width, same screen height, a full frame.
  assert.equal(m.fits(frame, 10, 2), true);
  assert.equal(m.fits(frame, 20, 2), false);
  assert.equal(m.fits(frame, 10, 3), false);
  assert.equal(m.fits(Object.assign({}, frame, { full: false }), 10, 2), false);
  m.attach(frame);
  assert.equal(m.isEmpty, false);
  assert.equal(m.rowCount, 5);
  assert.equal(m.historyCount, 3);
  assert.equal(m.columnCount, 10);
  // History 0..<3 oldest first, in row order whatever order the spans came in.
  assert.equal(m.rowAt(0).spans[0].text, 'old');
  assert.equal(m.rowAt(1).spans[0].text, 'middle');
  assert.equal(m.rowAt(2).spans[0].text, 'newer');
  // The screen follows the history, in its own order.
  assert.equal(m.rowAt(3).spans[0].text, 'screen 0');
  assert.equal(m.rowAt(4).spans[0].text, 'screen 1');
  assert.deepEqual(m.rowAt(5).spans, []);
  assert.deepEqual(m.rowAt(-1).spans, []);
  assert.equal(m.styleFor(1).foreground, '#ff0000');
  assert.equal(m.styleFor(99), null);
  // Spans outside their part have no place.
  m.attach(Object.assign({}, frame, {
    scrollbackSpans: [{ row: 0, column: 0, styleId: 1, text: 'h' }, { row: 5, column: 0, styleId: 1, text: 'lost' }],
    rowSpans: [{ row: 0, column: 0, styleId: 1, text: 's0' }, { row: 3, column: 0, styleId: 1, text: 'lost too' }],
    scrollbackRows: 2
  }));
  assert.equal(m.rowCount, 4);
  assert.deepEqual(m.rowAt(1).spans, []);
  assert.equal(m.rowAt(2).spans[0].text, 's0');
  m.clear();
  assert.equal(m.isEmpty, true);
  assert.equal(m.rowCount, 0);
});

test('decodeGateway understands hello and upstream_state', () => {
  const hello = P.decodeGateway(JSON.parse(`{"type":"gateway","event":"hello","data":{"gateway_version":"t","protocol":1,
    "upstream":{"socket_path":"/tmp/cmux.sock","rpc_connected":false,"events_connected":false}}}`));
  assert.equal(hello.event, 'hello');
  assert.equal(hello.upstream.rpcConnected, false);

  const state = P.decodeGateway(JSON.parse(`{"type":"gateway","event":"upstream_state","data":{
    "socket_path":"/tmp/cmux.sock","rpc_connected":true,"events_connected":true,
    "host_status":{"mac_display_name":"Studio","capabilities":["terminal.render_grid.v1"]}}}`));
  assert.equal(state.event, 'upstream_state');
  assert.equal(state.upstream.rpcConnected, true);
  assert.equal(state.upstream.eventsConnected, true);
  assert.equal(state.upstream.hostStatus.mac_display_name, 'Studio');

  const refused = P.decodeGateway(JSON.parse('{"type":"gateway","event":"upstream_state","data":{"rpc_connected":false,"refused":true,"hint":"set mode"}}'));
  assert.equal(refused.upstream.refused, true);
  assert.equal(refused.upstream.hint, 'set mode');
  assert.equal(P.decodeGateway({ event: 'nope' }), null);
});

test('decodeEvent returns null for non-events', () => {
  const ev = P.decodeEvent({ type: 'event', seq: 7, name: 'workspace.renamed', category: 'workspace', workspace_id: 'w1' });
  assert.equal(ev.name, 'workspace.renamed');
  assert.equal(ev.seq, 7);
  assert.equal(P.decodeEvent({ type: 'heartbeat', seq: 8 }), null);
});

test('parseHash reads the web pairing payload', () => {
  const token = 'abcdefghijklmnopqrstuvwxyz012345';
  assert.deepEqual(P.parseHash('#v=1&t=' + token + '&n=My+Mac'), { version: '1', token: token, name: 'My Mac', readOnly: false });
  assert.deepEqual(P.parseHash('v=1&t=' + token), { version: '1', token: token, name: '', readOnly: false });
  assert.equal(P.parseHash('#v=1&t=' + token + '&ro=1').readOnly, true);
  assert.equal(P.parseHash('#v=1&t=' + token + '&ro=0').readOnly, false);
  assert.equal(P.parseHash(''), null);
  assert.equal(P.parseHash('#v=1'), null);
  assert.equal(P.parseHash('#t=short'), null);
  assert.equal(P.parseHash(null), null);
});

test('a read-only pairing may only send what changes nothing', () => {
  assert.equal(P.isReadOnlyMethod('mobile.host.status', null), true);
  assert.equal(P.isReadOnlyMethod('mobile.workspace.list', {}), true);
  assert.equal(P.isReadOnlyMethod('feed.list', { pending_only: true }), true);
  assert.equal(P.isReadOnlyMethod('gateway.status', null), true);
  assert.equal(P.isReadOnlyMethod('gateway.ping', null), true);
  // The live screen is fine; a viewport report re-lays the terminal out on the Mac.
  assert.equal(P.isReadOnlyMethod('mobile.terminal.replay', { surface_id: 's1', anchor: 'screen', max_scrollback_rows: 0 }), true);
  assert.equal(P.isReadOnlyMethod('mobile.terminal.replay', null), true);
  assert.equal(P.isReadOnlyMethod('mobile.terminal.replay', { surface_id: 's1', client_id: 'phone-1', viewport_columns: 60, viewport_rows: 30 }), false);
  // Reading a terminal as text changes nothing.
  assert.equal(P.isReadOnlyMethod('surface.read_text', { surface_id: 's1' }), true);
  for (const m of ['workspace.select', 'workspace.action', 'workspace.create', 'workspace.close', 'workspace.rename',
    'surface.split', 'surface.focus',
    'mobile.terminal.input', 'mobile.terminal.paste', 'mobile.terminal.scroll',
    'feed.permission.reply', 'feed.question.reply', 'feed.exit_plan.reply', 'some.future.method']) {
    assert.equal(P.isReadOnlyMethod(m, {}), false, m);
  }
  assert.equal(P.isReadOnlyMethod(undefined, null), false);
});

test('describeError formats gateway and cmux errors', () => {
  assert.equal(P.describeError({ error: { code: 'not_found', message: 'no such surface' } }), 'not_found: no such surface');
  assert.equal(P.describeError({ ok: true }), 'unknown error');
});

test('PeriodicPoller runs on schedule, kicks and stops', async () => {
  let calls = 0;
  const poller = new P.PeriodicPoller(() => {
    calls++;
    if (calls === 1) {
      throw new Error('boom');
    }
    return Promise.resolve(15);
  });
  poller.start(15);
  await new Promise((resolve) => setTimeout(resolve, 100));
  assert.equal(calls >= 2, true);
  poller.stop();
  const atStop = calls;
  await new Promise((resolve) => setTimeout(resolve, 60));
  assert.equal(calls, atStop);
});

test('PeriodicPoller kick runs at once', async () => {
  let calls = 0;
  const poller = new P.PeriodicPoller(() => {
    calls++;
    return Promise.resolve(10000);
  });
  poller.start(10000);
  poller.kick();
  await new Promise((resolve) => setTimeout(resolve, 60));
  poller.stop();
  assert.equal(calls, 1);
});

test('fitCells fits every column into the view width', () => {
  assert.deepEqual(P.fitCells(390, 100), { width: 3, height: 6 });
  assert.deepEqual(P.fitCells(390, 60), { width: 6, height: 13 });
  assert.deepEqual(P.fitCells(844, 100), { width: 8, height: 17 });
  // Never smaller than two pixels, even for absurd widths.
  assert.equal(P.fitCells(100, 500).width, 2);
});

test('fixedCells follow the font', () => {
  assert.deepEqual(P.fixedCells(13, 7.8), { width: 8, height: 18 });
  assert.deepEqual(P.fixedCells(9, 5), { width: 5, height: 12 });
  assert.equal(P.fixedCells(8, 1).width, 4);
});

test('tooWideToFit flags terminals that would become unreadable', () => {
  assert.equal(P.tooWideToFit(390, 100), true);
  assert.equal(P.tooWideToFit(390, 60), false);
  assert.equal(P.tooWideToFit(844, 100), false);
});

test('phoneGrid sizes a grid that fills the view at the given font', () => {
  // 390 px wide, 8 px cells -> 48 columns; 640 px tall, 18 px rows -> 35 rows.
  assert.deepEqual(P.phoneGrid(390, 640, 13, 7.8), { columns: 48, rows: 35 });
  // landscape: 844 px wide -> 105 columns, 390 px tall -> 21 rows.
  assert.deepEqual(P.phoneGrid(844, 390, 13, 7.8), { columns: 105, rows: 21 });
});

test('phoneGrid stays inside the limits cmux accepts', () => {
  // A tiny view still gets the smallest grid cmux allows...
  assert.deepEqual(P.phoneGrid(50, 20, 30, 20), { columns: P.MIN_REPORT_COLUMNS, rows: P.MIN_REPORT_ROWS });
  assert.equal(P.phoneGrid(100000, 100000, 8, 4).columns, P.MAX_REPORT_COLUMNS);
  assert.equal(P.phoneGrid(100000, 100000, 8, 4).rows, P.MAX_REPORT_ROWS);
});

test('clientId is stable per browser and survives storage being blocked', () => {
  const store = new Map();
  const storage = { getItem: (k) => store.get(k) || null, setItem: (k, v) => store.set(k, v) };
  const first = P.clientId(storage);
  assert.equal(P.clientId(storage), first);
  assert.match(first, /^web-/);
  const blocked = { getItem: () => { throw new Error('blocked'); }, setItem: () => { throw new Error('blocked'); } };
  assert.equal(P.clientId(blocked), 'web-anonymous');
});

test('the key bar arms a modifier for one key and makes it sticky on a double tap', () => {
  // The same state machine as the native app's ModifierState, and as the
  // official client's TerminalInputModifierState.
  const state = new P.ModifierState();
  assert.equal(state.current, '');
  state.tap('control', 1000);
  assert.equal(state.current, 'control');
  assert.equal(state.isSticky(), false);
  state.consume();
  assert.equal(state.current, '');

  state.tap('alternate', 5000);
  state.tap('alternate', 5000 + P.STICKY_INTERVAL_MS - 1);
  assert.equal(state.isSticky(), true);
  state.consume();
  assert.equal(state.current, 'alternate');
  state.tap('alternate', 9000);
  assert.equal(state.current, '');

  // Just outside the window: off again, not sticky.
  state.tap('shift', 20000);
  state.tap('shift', 20000 + P.STICKY_INTERVAL_MS);
  assert.equal(state.current, '');

  // Only one modifier at a time; a tap on another replaces it.
  state.tap('control', 30000);
  state.tap('command', 30010);
  assert.equal(state.current, 'command');
  assert.equal(state.isSticky(), false);
});

test('the key bar encodes control, alt and command keys as the official client does', () => {
  assert.equal(P.encodeKey('control', 'c'), '\u0003');
  assert.equal(P.encodeKey('control', 'A'), '\u0001');
  assert.equal(P.encodeKey('control', ' '), '\u0000');
  assert.equal(P.encodeKey('control', '?'), '\u007f');
  assert.equal(P.encodeKey('control', '/'), '\u001f');
  assert.equal(P.encodeKey('alternate', 'b'), '\u001bb');
  assert.equal(P.encodeKey('alternate', '\u001b[D'), '\u001bb');
  assert.equal(P.encodeKey('alternate', '\u001b[C'), '\u001bf');
  assert.equal(P.encodeKey('alternate', '\u007f'), '\u001b\u007f');
  assert.equal(P.encodeKey('command', 'a'), '\u0001');
  assert.equal(P.encodeKey('command', 'e'), '\u0005');
  assert.equal(P.encodeKey('command', 'k'), '\u000b');
  assert.equal(P.encodeKey('command', 'u'), '\u0015');
  assert.equal(P.encodeKey('command', 'w'), '\u0017');
  assert.equal(P.encodeKey('command', 'x'), '');
  assert.equal(P.encodeKey('shift', '\t'), '\u001b[Z');
  assert.equal(P.encodeKey('shift', 'a'), 'a');
  assert.equal(P.encodeKey('', '\u001b[A'), '\u001b[A');
  // Every key's bytes, as in cmux v0.65.2.2 TerminalInputAccessoryAction.output.
  const byId = Object.fromEntries(P.KEY_DEFS.map((k) => [k.id, k.seq]));
  assert.equal(byId.home, '\u001b[H');
  assert.equal(byId.end, '\u001b[F');
  assert.equal(byId.pageUp, '\u001b[5~');
  assert.equal(byId.pageDown, '\u001b[6~');
  assert.equal(byId.ctrlD, '\u0004');
  assert.equal(byId.ctrlZ, '\u001a');
  assert.equal(byId.ctrlL, '\u000c');
  assert.equal(byId.control, '');
  assert.equal(byId.paste, '');
});

test('the key bar keeps the saved order and shown flags and adds new keys at the end', () => {
  const fresh = P.resolveKeyLayout([]);
  assert.equal(fresh.length, P.KEY_DEFS.length);
  assert.equal(P.shownKeys(fresh)[0].id, 'control');
  assert.equal(P.shownKeys(fresh)[5].id, 'tab');
  const saved = [
    { id: 'up', shown: true }, { id: 'down', shown: true }, { id: 'left', shown: true },
    { id: 'right', shown: false }, { id: 'bogus', shown: true }, { id: 'up', shown: false },
    { id: 'tab', shown: false }
  ];
  const whole = P.resolveKeyLayout(saved);
  assert.equal(whole[0].id, 'up');
  assert.equal(whole[3].id, 'right');
  assert.equal(whole[3].shown, false);
  assert.equal(whole[4].id, 'tab');
  assert.equal(whole.length, P.KEY_DEFS.length);
  const onBar = P.shownKeys(whole).map((k) => k.id);
  assert.equal(onBar[0], 'up');
  assert.equal(onBar.indexOf('right'), -1);
  assert.equal(onBar.indexOf('tab'), -1);
  assert.equal(onBar.indexOf('bogus'), -1);
  // defaultKeyLayout is whole: resolving it again changes nothing.
  assert.deepEqual(P.resolveKeyLayout(P.defaultKeyLayout()), P.defaultKeyLayout());
  // A key the default bar leaves out is in the layout, hidden, so settings can offer it.
  const del = P.resolveKeyLayout([]).find((e) => e.id === 'del');
  assert.equal(del.shown, false);
});

test('decodeNotificationList reads ISO created_at and keeps read state', () => {
  const rows = P.decodeNotificationList(JSON.parse(`{
    "notifications":[
      {"id":"n1","workspace_id":"w1","workspace_ref":"workspace:1","surface_id":null,"surface_ref":null,
       "title":"Claude Code","subtitle":"","body":"build passed","created_at":"2026-12-31T12:00:00Z","tab_title":null,"is_read":false},
      {"id":"n2","workspace_id":"w2","workspace_ref":"workspace:2","surface_id":"s2","surface_ref":"surface:2",
       "title":"npm test","subtitle":"failed","body":"","created_at":"2026-12-30T08:30:00+08:00","tab_title":"docs","is_read":true}
    ]}`));
  assert.equal(rows.length, 2);
  assert.equal(rows[0].id, 'n1');
  assert.equal(rows[0].surfaceId, '');
  assert.equal(rows[0].body, 'build passed');
  assert.equal(rows[0].isRead, false);
  // The ISO string parses to the same moment regardless of its offset.
  assert.equal(rows[0].createdAtMs, Date.UTC(2026, 11, 31, 12, 0, 0));
  assert.equal(rows[1].surfaceId, 's2');
  assert.equal(rows[1].tabTitle, 'docs');
  assert.equal(rows[1].isRead, true);
  assert.equal(P.decodeNotificationList(null).length, 0);
});
