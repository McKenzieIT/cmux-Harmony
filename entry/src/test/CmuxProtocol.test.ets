import { describe, expect, it } from '@ohos/hypium';
import {
  allowsReadOnly,
  composeQuestionSelections,
  CONCLUSION_ALL,
  CONCLUSION_ALWAYS,
  CONCLUSION_ANSWERED,
  CONCLUSION_APPROVED,
  CONCLUSION_BYPASS,
  CONCLUSION_DENIED,
  CONCLUSION_EXPIRED,
  CONCLUSION_ONCE,
  CONCLUSION_REVISED,
  conclusionOf,
  CUSTOM_ANSWER_ID,
  CmuxEvent,
  decodeEvent,
  decodeFeedList,
  decodeReplay,
  decodeSplitSurface,
  decodeSurfaceText,
  decodeWorkspaceList,
  FEED_KIND_PERMISSION,
  FEED_KIND_QUESTION,
  FeedItem,
  primaryTerminal,
  QuestionDraft
} from '../main/ets/model/CmuxProtocol';
import { asRecord, JsonRecord } from '../main/ets/common/Json';

function parse(json: string): Object {
  return JSON.parse(json) as Object;
}

function rec(json: string): JsonRecord {
  const r = asRecord(parse(json));
  if (r === null) {
    throw new Error('test payload is not a JSON object');
  }
  return r;
}

const REPLAY: string = `{
  "surface_id": "s1",
  "columns": 3, "rows": 2,
  "render_grid": {
    "format": "cmux.render-grid.v1", "surface_id": "s1", "state_seq": 12, "applied_input_sequence": 3,
    "render_epoch": "epoch-1", "render_revision": 57, "columns": 3, "rows": 2,
    "cursor": { "row": 1, "column": 2, "visible": true, "style": "block", "blinking": false },
    "full": true, "cleared_rows": [],
    "styles": [{ "id": 0 }, { "id": 3, "foreground": "#ff0000", "bold": true }],
    "row_spans": [
      { "row": 0, "column": 0, "style_id": 3, "text": "$ ls" },
      { "row": 1, "column": 0, "style_id": 0, "text": "中文" }
    ],
    "active_screen": "primary", "terminal_foreground": "#cccccc", "terminal_background": "#111111",
    "scrollback_rows": 0, "scrollback_spans": [], "anchor": "screen", "scrolled_rows": 0, "history_rows": 0
  }
}`;

export default function protocolTest() {
  describe('CmuxProtocol', () => {
    it('decodesAReplayResult', 0, () => {
      const grid = decodeReplay(parse(REPLAY));
      expect(grid === null).assertFalse();
      if (grid === null) {
        return;
      }
      expect(grid.columns).assertEqual(3);
      expect(grid.rows).assertEqual(2);
      expect(grid.full).assertTrue();
      expect(grid.renderEpoch).assertEqual('epoch-1');
      expect(grid.renderRevision).assertEqual(57);
      expect(grid.rowSpans.length).assertEqual(2);
      expect(grid.rowSpans[0].styleId).assertEqual(3);
      expect(grid.rowSpans[0].text).assertEqual('$ ls');
      expect(grid.rowSpans[1].text).assertEqual('中文');
      expect(grid.styles.length).assertEqual(2);
      expect(grid.styles[1].bold).assertTrue();
      expect(grid.styles[1].foreground).assertEqual('#ff0000');
      expect(grid.background).assertEqual('#111111');
      expect(grid.cursor !== null && grid.cursor !== undefined).assertTrue();
      if (grid.cursor !== null) {
        expect(grid.cursor.row).assertEqual(1);
        expect(grid.cursor.visible).assertTrue();
      }
    });

    it('rejectsAGridWithoutDimensions', 0, () => {
      expect(decodeReplay(parse('{"render_grid": {"columns": 0, "rows": 0}}'))).assertNull();
      expect(decodeReplay(parse('{"render_grid": "nope"}'))).assertNull();
      expect(decodeReplay(null)).assertNull();
    });

    it('decodesTheWorkspaceListInTheShapeTheLocalSocketSends', 0, () => {
      // Verified against a real cmux on 2026-12-29: a terminal's id is "id",
      // the answer has no host_status, and groups travel beside the workspaces.
      const result = decodeWorkspaceList(parse(`{
        "workspaces": [
          { "id": "w1", "title": "api", "window_id": null, "description": null, "is_selected": true, "is_pinned": true,
            "has_unread": true, "unread_count": 3, "last_activity_at": 1700000000.5, "preview": null, "preview_at": null,
            "group_id": "g1", "custom_color": null, "current_directory": "/tmp", "simulators": [],
            "surfaces": [{ "surface_id": "s1", "kind": "terminal", "title": "zsh", "is_focused": false, "file_path": null },
                         { "surface_id": "b1", "kind": "browser", "title": "docs", "is_focused": false, "file_path": null }],
            "terminals": [{ "id": "s0", "title": "first", "current_directory": "/tmp", "is_ready": true, "is_focused": false,
                            "agent_source": null, "agent_state": null },
                          { "id": "s1", "title": "zsh", "current_directory": "/tmp", "is_ready": true, "is_focused": true,
                            "agent_source": "claude", "agent_state": "running" }] },
          { "id": "w2", "title": "docs", "group_id": null, "preview": null, "terminals": [] },
          { "title": "no id" }
        ],
        "groups": [
          { "id": "g1", "name": "cmux-Harmony", "is_collapsed": false, "is_pinned": true, "icon_symbol": "shippingbox",
            "is_empty": false, "anchor_workspace_id": "w1", "member_workspace_ids": ["w1"],
            "anchor_workspace_provenance": "user", "anchor_workspace_is_generated": false },
          { "id": "g2", "name": "归档", "is_collapsed": true, "is_pinned": false, "icon_symbol": null, "is_empty": true,
            "anchor_workspace_id": "g2", "member_workspace_ids": [],
            "anchor_workspace_provenance": "unknown", "anchor_workspace_is_generated": false }
        ]
      }`));
      expect(result.workspaces.length).assertEqual(2);
      expect(result.workspaces[0].id).assertEqual('w1');
      expect(result.workspaces[0].isSelected).assertTrue();
      expect(result.workspaces[0].unreadCount).assertEqual(3);
      expect(result.workspaces[0].groupId).assertEqual('g1');
      expect(result.workspaces[0].preview).assertEqual('');
      expect(result.workspaces[0].terminals.length).assertEqual(2);
      expect(result.workspaces[0].terminals[0].surfaceId).assertEqual('s0');
      expect(result.workspaces[0].terminals[1].surfaceId).assertEqual('s1');
      expect(result.workspaces[0].terminals[1].isFocused).assertTrue();
      // Only the non-terminal surfaces are kept: terminals[] already has the rest.
      expect(result.workspaces[0].macSurfaces.length).assertEqual(1);
      expect(result.workspaces[0].macSurfaces[0].surfaceId).assertEqual('b1');
      expect(result.workspaces[0].macSurfaces[0].kind).assertEqual('browser');
      expect(result.workspaces[0].macSurfaces[0].title).assertEqual('docs');
      expect(result.workspaces[1].groupId).assertEqual('');
      expect(result.workspaces[1].terminals.length).assertEqual(0);
      expect(result.workspaces[1].macSurfaces.length).assertEqual(0);
      // Groups in the shape cmux v0.65.2.2 sends (TerminalController+MobileWorkspaceList.swift):
      // an empty group's anchor id is a placeholder equal to the group id.
      expect(result.groups.length).assertEqual(2);
      expect(result.groups[0].name).assertEqual('cmux-Harmony');
      expect(result.groups[0].isCollapsed).assertFalse();
      expect(result.groups[0].isPinned).assertTrue();
      expect(result.groups[0].isEmpty).assertFalse();
      expect(result.groups[0].anchorWorkspaceId).assertEqual('w1');
      expect(result.groups[0].memberWorkspaceIds.length).assertEqual(1);
      expect(result.groups[0].memberWorkspaceIds[0]).assertEqual('w1');
      expect(result.groups[1].isCollapsed).assertTrue();
      expect(result.groups[1].isEmpty).assertTrue();
      expect(result.groups[1].anchorWorkspaceId).assertEqual('g2');
      expect(result.groups[1].memberWorkspaceIds.length).assertEqual(0);
      expect(result.hostStatus).assertNull();
    });

    it('primaryTerminalPrefersTheFocusedTerminal', 0, () => {
      const result = decodeWorkspaceList(parse(`{
        "workspaces": [
          { "id": "w1", "terminals": [{ "id": "a" }, { "id": "b", "is_focused": true }, { "id": "c" }] },
          { "id": "w2", "terminals": [{ "id": "a" }, { "id": "c" }] },
          { "id": "w3", "terminals": [] }
        ],
        "groups": []
      }`));
      const first = primaryTerminal(result.workspaces[0]);
      const second = primaryTerminal(result.workspaces[1]);
      expect(first !== null && first.surfaceId === 'b').assertTrue();
      expect(second !== null && second.surfaceId === 'a').assertTrue();
      expect(primaryTerminal(result.workspaces[2])).assertNull();
      expect(primaryTerminal(null)).assertNull();
    });

    it('readsAHostStatusWhenTheListCarriesOne', 0, () => {
      const result = decodeWorkspaceList(parse(`{
        "workspaces": [],
        "host_status": { "mac_display_name": "Studio", "terminal_fidelity": "render_grid",
          "workspace_count": 2, "capabilities": ["terminal.render_grid.v1"] }
      }`));
      expect(result.hostStatus !== null).assertTrue();
      if (result.hostStatus !== null) {
        expect(result.hostStatus.macDisplayName).assertEqual('Studio');
        expect(result.hostStatus.capabilities[0]).assertEqual('terminal.render_grid.v1');
      }
    });

    it('readsTheNewTerminalFromASplitAndTheTextOfARead', 0, () => {
      // surface.split's answer as cmux v0.65.2.2 writes it (ControlCommandCoordinator+Surface.swift).
      const split = decodeSplitSurface(parse(`{
        "window_id": "3F2A9C1E-0000-4000-8000-000000000001", "window_ref": "window:1",
        "workspace_id": "w1", "workspace_ref": "workspace:3",
        "pane_id": "p1", "pane_ref": "pane:2", "surface_id": "s9", "surface_ref": "surface:4", "type": null
      }`));
      expect(split).assertEqual('s9');
      expect(decodeSplitSurface(parse('{"workspace_id":"w1"}'))).assertEqual('');
      expect(decodeSplitSurface(null)).assertEqual('');

      // surface.read_text answers the text and a base64 copy of the same bytes.
      const text = decodeSurfaceText(parse(`{"text":"$ ls\\nREADME.md\\n$ ","base64":"JCBscw==","workspace_id":"w1","surface_id":"s1"}`));
      expect(text).assertEqual('$ ls\nREADME.md\n$ ');
      expect(decodeSurfaceText(parse('{"text":""}'))).assertEqual('');
      expect(decodeSurfaceText(null)).assertEqual('');
    });

    it('composesAQuestionReplyAsOneStringPerQuestion', 0, () => {
      // As cmux's own card composes it (FeedPanelView.composedAnswers): the picked
      // options' labels in the options' order, and free text for a custom answer.
      const result = decodeFeedList(parse(`{"revision":1,"items":[
        { "id": "i1", "kind": "question", "status": "pending", "request_id": "r1",
          "questions": [
            { "id": "q1", "multi_select": true, "header": "", "prompt": "",
              "options": [{ "id": "eslint", "label": "ESLint", "description": "" }, { "id": "prettier", "label": "Prettier", "description": "" }] },
            { "id": "q2", "multi_select": false, "header": "", "prompt": "",
              "options": [{ "id": "rebase", "label": "Rebase", "description": "" }, { "id": "merge", "label": "Merge", "description": "" }] }
          ] }
      ]}`));
      const questions = result[0].questions;
      const pick = (...ids: string[]): QuestionDraft => {
        const draft: QuestionDraft = { optionIds: ids, customText: '' };
        return draft;
      };
      // Nothing is sent until every question is answered.
      expect(composeQuestionSelections(questions, [pick('prettier', 'eslint'), pick()])).assertNull();
      expect(composeQuestionSelections(questions, [])).assertNull();
      expect(composeQuestionSelections([], [])).assertNull();
      // Labels, in the options' order whatever the picking order; never the ids.
      const labels = composeQuestionSelections(questions, [pick('prettier', 'eslint'), pick('merge')]);
      expect(labels !== null && labels.length === 2 && labels[0] === 'ESLint, Prettier' && labels[1] === 'Merge').assertTrue();
      // A custom answer is the trimmed text; whitespace alone is no answer.
      const custom: QuestionDraft = { optionIds: [CUSTOM_ANSWER_ID], customText: '  keep both  ' };
      const mixed = composeQuestionSelections(questions, [pick('eslint'), custom]);
      expect(mixed !== null && mixed[0] === 'ESLint' && mixed[1] === 'keep both').assertTrue();
      const blank: QuestionDraft = { optionIds: [CUSTOM_ANSWER_ID], customText: '   ' };
      expect(composeQuestionSelections(questions, [pick('eslint'), blank])).assertNull();
      // Options left in the draft beside a custom answer do not count: the custom answer wins.
      const both: QuestionDraft = { optionIds: [CUSTOM_ANSWER_ID, 'eslint'], customText: 'none' };
      const won = composeQuestionSelections(questions, [both, pick('merge')]);
      expect(won !== null && won[0] === 'none' && won[1] === 'Merge').assertTrue();
    });

    it('aReadOnlyPairingMayOnlySendWhatChangesNothing', 0, () => {
      expect(allowsReadOnly('mobile.host.status', null)).assertTrue();
      expect(allowsReadOnly('mobile.workspace.list', null)).assertTrue();
      expect(allowsReadOnly('feed.list', parse('{"pending_only":true}'))).assertTrue();
      // Reading a terminal as text changes nothing; a split or a focus does.
      expect(allowsReadOnly('surface.read_text', parse('{"surface_id":"s1"}'))).assertTrue();
      expect(allowsReadOnly('surface.split', parse('{"workspace_id":"w1","direction":"right"}'))).assertFalse();
      expect(allowsReadOnly('surface.focus', parse('{"surface_id":"s1"}'))).assertFalse();
      expect(allowsReadOnly('gateway.status', null)).assertTrue();
      expect(allowsReadOnly('gateway.ping', null)).assertTrue();
      // The live screen is fine; a viewport report re-lays the terminal out on the Mac.
      expect(allowsReadOnly('mobile.terminal.replay', parse('{"surface_id":"s1","anchor":"screen","max_scrollback_rows":0}'))).assertTrue();
      expect(allowsReadOnly('mobile.terminal.replay', parse('{"surface_id":"s1","anchor":"screen","client_id":"phone-1","viewport_columns":60,"viewport_rows":30}'))).assertFalse();
      expect(allowsReadOnly('workspace.select', parse('{"workspace_id":"w1"}'))).assertFalse();
      expect(allowsReadOnly('workspace.action', parse('{"workspace_id":"w1","action":"mark_read"}'))).assertFalse();
      expect(allowsReadOnly('workspace.create', parse('{"title":"x"}'))).assertFalse();
      expect(allowsReadOnly('workspace.close', parse('{"workspace_id":"w1"}'))).assertFalse();
      expect(allowsReadOnly('workspace.rename', parse('{"workspace_id":"w1","title":"x"}'))).assertFalse();
      expect(allowsReadOnly('mobile.terminal.input', parse('{"surface_id":"s1","text":"ls"}'))).assertFalse();
      expect(allowsReadOnly('mobile.terminal.paste', parse('{"surface_id":"s1","text":"ls"}'))).assertFalse();
      expect(allowsReadOnly('feed.permission.reply', parse('{"request_id":"r1","mode":"once"}'))).assertFalse();
      expect(allowsReadOnly('feed.question.reply', parse('{"request_id":"r1","selections":["a"]}'))).assertFalse();
      expect(allowsReadOnly('feed.exit_plan.reply', parse('{"request_id":"r1","mode":"autoAccept"}'))).assertFalse();
      expect(allowsReadOnly('mobile.terminal.scroll', parse('{"surface_id":"s1"}'))).assertFalse();
      expect(allowsReadOnly('some.future.method', null)).assertFalse();
    });

    it('decodesTheFeedKeepingOnlyActionableItems', 0, () => {
      const items = decodeFeedList(parse(`{
        "items": [
          { "id": "i1", "kind": "permissionRequest", "status": "pending", "request_id": "r1",
            "tool_name": "Bash", "tool_input": { "command": "rm -rf build" }, "workspace_title": "api" },
          { "id": "i2", "kind": "question", "status": "pending", "request_id": "r2",
            "questions": [{ "id": "q1", "multi_select": true, "header": "Style", "prompt": "Which?",
              "options": [{ "id": "a", "label": "A" }, { "id": "b", "label": "B", "description": "second" }] }] },
          { "id": "i3", "kind": "toolUse", "status": "telemetry", "request_id": "r3" },
          { "id": "i4", "kind": "permissionRequest", "status": "pending" }
        ]
      }`));
      expect(items.length).assertEqual(2);
      expect(items[0].kind).assertEqual(FEED_KIND_PERMISSION);
      expect(items[0].toolName).assertEqual('Bash');
      expect(items[0].toolInput.indexOf('rm -rf build') >= 0).assertTrue();
      expect(items[1].kind).assertEqual(FEED_KIND_QUESTION);
      expect(items[1].questions.length).assertEqual(1);
      expect(items[1].questions[0].multiSelect).assertTrue();
      expect(items[1].questions[0].options.length).assertEqual(2);
      expect(items[1].questions[0].options[1].description).assertEqual('second');
    });

    it('keepsWhatASettledFeedRowWasDecidedAndReadsItsConclusion', 0, () => {
      const items = decodeFeedList(parse(`{ "revision": 7, "items": [
        { "id": "s1", "kind": "permissionRequest", "status": "resolved", "request_id": "r1", "tool_name": "Bash",
          "decision": { "kind": "permission", "mode": "always" }, "resolved_at": "2026-12-30T10:00:00.000Z" },
        { "id": "s2", "kind": "exitPlan", "status": "resolved", "request_id": "r2",
          "decision": { "kind": "exit_plan", "mode": "manual", "feedback": "add a rollback step" } },
        { "id": "s3", "kind": "exitPlan", "status": "resolved", "request_id": "r3", "decision": { "kind": "exit_plan", "mode": "autoAccept" } },
        { "id": "s4", "kind": "question", "status": "resolved", "request_id": "r4",
          "decision": { "kind": "question", "selections": ["ESLint", "Merge"] } },
        { "id": "s5", "kind": "permissionRequest", "status": "expired", "request_id": "r5", "resolved_at": "2026-12-30T10:03:00.000Z" },
        { "id": "s6", "kind": "permissionRequest", "status": "pending", "request_id": "r6" },
        { "id": "s7", "kind": "permissionRequest", "status": "resolved", "request_id": "r7", "decision": { "kind": "permission", "mode": "deny" } }
      ] }`));
      expect(items.length).assertEqual(7);
      expect(items[0].decisionKind).assertEqual('permission');
      expect(items[0].decisionMode).assertEqual('always');
      expect(items[0].resolvedAt).assertEqual('2026-12-30T10:00:00.000Z');
      expect(items[1].decisionFeedback).assertEqual('add a rollback step');
      expect(items[3].decisionSelections.length).assertEqual(2);
      expect(items[3].decisionSelections[1]).assertEqual('Merge');
      expect(items[4].decisionKind).assertEqual('');
      expect(items[4].decisionSelections.length).assertEqual(0);
      // The conclusion line of each, as the official app's inline one.
      expect(conclusionOf(items[0])).assertEqual(CONCLUSION_ALWAYS);
      expect(conclusionOf(items[1])).assertEqual(CONCLUSION_REVISED);
      expect(conclusionOf(items[2])).assertEqual(CONCLUSION_APPROVED);
      expect(conclusionOf(items[3])).assertEqual(CONCLUSION_ANSWERED);
      expect(conclusionOf(items[4])).assertEqual(CONCLUSION_EXPIRED);
      expect(conclusionOf(items[5])).assertEqual('');
      expect(conclusionOf(items[6])).assertEqual(CONCLUSION_DENIED);
      const once: FeedItem = items[0];
      once.decisionMode = 'once';
      expect(conclusionOf(once)).assertEqual(CONCLUSION_ONCE);
      once.decisionMode = 'all';
      expect(conclusionOf(once)).assertEqual(CONCLUSION_ALL);
      once.decisionMode = 'bypass';
      expect(conclusionOf(once)).assertEqual(CONCLUSION_BYPASS);
    });

    it('decodeEventIgnoresNonEvents', 0, () => {
      const ev: CmuxEvent | null = decodeEvent(rec('{"type":"event","seq":7,"name":"workspace.renamed","category":"workspace","workspace_id":"w1"}'));
      expect(ev === null).assertFalse();
      if (ev !== null) {
        expect(ev.seq).assertEqual(7);
        expect(ev.name).assertEqual('workspace.renamed');
        expect(ev.workspaceId).assertEqual('w1');
      }
      expect(decodeEvent(rec('{"type":"heartbeat","seq":8}'))).assertNull();
    });
  });
}
