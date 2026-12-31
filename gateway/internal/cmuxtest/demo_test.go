package cmuxtest

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"
)

// gridText joins the text of every span in the last replay result.
func gridText(t *testing.T, replay Handler, surface string) string {
	t.Helper()
	var result map[string]any
	replay(Request{Params: json.RawMessage(fmt.Sprintf(`{"surface_id":%q}`, surface))},
		func(ok bool, res any, code, message string) {
			if !ok {
				t.Fatalf("replay failed: %s %s", code, message)
			}
			result, _ = res.(map[string]any)
		})
	grid, _ := result["render_grid"].(map[string]any)
	spans, _ := grid["row_spans"].([]any)
	var b strings.Builder
	for _, s := range spans {
		b.WriteString(s.(map[string]any)["text"].(string))
	}
	return b.String()
}

// TestDemoChoicePrompt checks the demo's multiple-choice prompt: arrow keys
// move the highlight, Enter confirms it and control keys are never echoed.
func TestDemoChoicePrompt(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	input := d.handlers["mobile.terminal.input"]
	send := func(surface, text string) {
		params, err := json.Marshal(map[string]string{"surface_id": surface, "text": text})
		if err != nil {
			t.Fatal(err)
		}
		input(Request{Params: params}, func(bool, any, string, string) {})
	}

	if got := gridText(t, d.handlers["mobile.terminal.replay"], "surf-docs"); !strings.Contains(got, "❯ 1. Yes") {
		t.Fatalf("the first option should be highlighted at first:\n%s", got)
	}
	send("surf-docs", "\u001b[B")
	if got := gridText(t, d.handlers["mobile.terminal.replay"], "surf-docs"); !strings.Contains(got, "❯ 2. Yes") || strings.Contains(got, "\x1b") {
		t.Fatalf("down should move the highlight without echoing:\n%s", got)
	}
	send("surf-docs", "\u001b[A")
	send("surf-docs", "\u001b[A")
	if got := gridText(t, d.handlers["mobile.terminal.replay"], "surf-docs"); !strings.Contains(got, "❯ 1. Yes") {
		t.Fatalf("up should stop at the first option:\n%s", got)
	}
	send("surf-docs", "\r")
	got := gridText(t, d.handlers["mobile.terminal.replay"], "surf-docs")
	if !strings.Contains(got, "[demo] answered: Yes") || strings.Contains(got, "Do you want to proceed?") {
		t.Fatalf("enter should answer the prompt and clear it:\n%s", got)
	}

	send("surf-docs", "\u001b[B")
	if got := gridText(t, d.handlers["mobile.terminal.replay"], "surf-docs"); strings.Contains(got, "\x1b") {
		t.Fatalf("arrow keys must not be echoed as text:\n%s", got)
	}
}

// TestDemoEscapeCancels checks that Esc moves the highlight to the cancel option.
func TestDemoEscapeCancels(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	d.handlers["mobile.terminal.input"](
		Request{Params: json.RawMessage(`{"surface_id":"surf-docs","text":"\u001b"}`)},
		func(bool, any, string, string) {})
	if got := gridText(t, d.handlers["mobile.terminal.replay"], "surf-docs"); !strings.Contains(got, "❯ 3. No (esc)") {
		t.Fatalf("escape should highlight the cancel option:\n%s", got)
	}
}

// commandLine returns the text and cursor column of a terminal's command line.
func commandLine(t *testing.T, replay Handler, surface string) (string, int) {
	t.Helper()
	var result map[string]any
	replay(Request{Params: json.RawMessage(fmt.Sprintf(`{"surface_id":%q}`, surface))},
		func(ok bool, res any, code, message string) {
			if !ok {
				t.Fatalf("replay failed: %s %s", code, message)
			}
			result, _ = res.(map[string]any)
		})
	grid, _ := result["render_grid"].(map[string]any)
	cursor, _ := grid["cursor"].(map[string]any)
	var line strings.Builder
	for _, s := range grid["row_spans"].([]any) {
		span := s.(map[string]any)
		if span["row"].(int) == demoRows-2 {
			line.WriteString(span["text"].(string))
		}
	}
	return line.String(), cursor["column"].(int)
}

// TestDemoLineEditor checks that the demo's command line behaves like a line
// editor: text is inserted at the cursor, arrow keys move it, backspace and
// delete remove around it, and Enter runs the line.
func TestDemoLineEditor(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	input := d.handlers["mobile.terminal.input"]
	paste := d.handlers["mobile.terminal.paste"]
	send := func(handler Handler, text string) {
		params, err := json.Marshal(map[string]string{"surface_id": "surf-api", "text": text, "submit_key": "none"})
		if err != nil {
			t.Fatal(err)
		}
		handler(Request{Params: params}, func(bool, any, string, string) {})
	}
	replay := d.handlers["mobile.terminal.replay"]
	const prompt = "mcken@studio api-server % "

	send(input, "ab")
	send(paste, "cd") // paste only lands in the line, without a newline
	send(input, "\u001b[D")
	send(input, "\u001b[D")
	send(input, "X")
	if line, col := commandLine(t, replay, "surf-api"); line != prompt+"abXcd" || col != demoWidth(prompt+"abX") {
		t.Fatalf("inserting at the cursor: %q at %d", line, col)
	}

	send(input, "\u007f") // backspace removes the character before the cursor
	if line, col := commandLine(t, replay, "surf-api"); line != prompt+"abcd" || col != demoWidth(prompt+"ab") {
		t.Fatalf("backspace: %q at %d", line, col)
	}

	send(input, "\u0001") // ctrl-a
	send(input, "_")
	if line, col := commandLine(t, replay, "surf-api"); line != prompt+"_abcd" || col != demoWidth(prompt+"_") {
		t.Fatalf("inserting at the start: %q at %d", line, col)
	}

	send(input, "\u0005") // ctrl-e
	send(input, "\u001b[D")
	send(input, "\u001b[3~") // delete removes the character at the cursor
	if line, _ := commandLine(t, replay, "surf-api"); line != prompt+"_abc" {
		t.Fatalf("delete: %q", line)
	}

	send(input, "\r")
	if line, col := commandLine(t, replay, "surf-api"); line != prompt || col != demoWidth(prompt) {
		t.Fatalf("enter should run the line and clear it: %q at %d", line, col)
	}
	if got := gridText(t, replay, "surf-api"); !strings.Contains(got, "[demo] ran: _abc") {
		t.Fatalf("enter should record the command:\n%s", got)
	}

	// Control keys are never echoed as text.
	send(input, "\u001b[A")
	send(input, "\t")
	if line, _ := commandLine(t, replay, "surf-api"); line != prompt {
		t.Fatalf("control keys must not be echoed: %q", line)
	}
}

// replayGrid returns the render grid of a terminal. A non-empty report is
// merged into the replay params as a client's size report.
func replayGrid(t *testing.T, replay Handler, surface string, report map[string]any) map[string]any {
	t.Helper()
	params := map[string]any{"surface_id": surface}
	for k, v := range report {
		params[k] = v
	}
	encoded, err := json.Marshal(params)
	if err != nil {
		t.Fatal(err)
	}
	var result map[string]any
	replay(Request{Params: encoded},
		func(ok bool, res any, code, message string) {
			if !ok {
				t.Fatalf("replay failed: %s %s", code, message)
			}
			result, _ = res.(map[string]any)
		})
	grid, _ := result["render_grid"].(map[string]any)
	return grid
}

var phoneReport = map[string]any{"client_id": "web-demo", "viewport_columns": 60, "viewport_rows": 30}

// TestDemoScrollback: a replay that asks for max_scrollback_rows gets the newest
// history rows above the screen, oldest first and indexed 0..<scrollback_rows>
// as the real scrollback_spans are, and history_rows says how deep the history
// runs. A live poll (0) gets none; the alternate screen never has any; a
// deeper fetch returns the same rows with older ones above them, so a client's
// frozen picture stays put when it reaches further back.
func TestDemoScrollback(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	replay := d.handlers["mobile.terminal.replay"]
	// history maps each history row that has text to that text; rows without
	// spans (blank lines) are simply absent, as in a real grid.
	history := func(grid map[string]any) map[int]string {
		spans, _ := grid["scrollback_spans"].([]any)
		out := make(map[int]string, len(spans))
		for _, sp := range spans {
			m := sp.(map[string]any)
			out[m["row"].(int)] += m["text"].(string)
		}
		return out
	}
	live := replayGrid(t, replay, "surf-api", nil)
	if live["scrollback_rows"] != 0 || len(live["scrollback_spans"].([]any)) != 0 {
		t.Fatalf("a live poll carries no history, got %v rows", live["scrollback_rows"])
	}
	if live["history_rows"] != 1200 {
		t.Fatalf("history_rows is the terminal's whole history, got %v", live["history_rows"])
	}
	five := replayGrid(t, replay, "surf-api", map[string]any{"max_scrollback_rows": 500})
	if five["scrollback_rows"] != 500 || five["rows"] != live["rows"] || five["columns"] != live["columns"] {
		t.Fatalf("500 history rows on the same screen, got %v rows of %vx%v", five["scrollback_rows"], five["columns"], five["rows"])
	}
	// The screen itself is still the live one; only the history is added.
	if len(five["row_spans"].([]any)) != len(live["row_spans"].([]any)) {
		t.Fatal("the screen's spans change with a history fetch")
	}
	deepest := replayGrid(t, replay, "surf-api", map[string]any{"max_scrollback_rows": 20000})
	if deepest["scrollback_rows"] != 1200 {
		t.Fatalf("a fetch deeper than the history gets all of it, got %v", deepest["scrollback_rows"])
	}
	// The newest rows of a deeper fetch are the rows of the shallower one, shifted up.
	fiveRows, deepRows := history(five), history(deepest)
	if len(fiveRows) == 0 || len(deepRows) <= len(fiveRows) {
		t.Fatalf("history rows with text: %d in the shallow fetch, %d in the deep one", len(fiveRows), len(deepRows))
	}
	for row, text := range fiveRows {
		if deepRows[700+row] != text {
			t.Fatalf("row %d (%q): the deep fetch has %q at %d: the history is not a stable suffix", row, text, deepRows[700+row], 700+row)
		}
	}
	// Every span stays inside its row's index range and the grid's width.
	for _, sp := range deepest["scrollback_spans"].([]any) {
		m := sp.(map[string]any)
		if m["row"].(int) < 0 || m["row"].(int) >= 1200 {
			t.Fatalf("history span outside 0..<scrollback_rows: %v", m)
		}
	}
	// A terminal without history answers an empty history; the alternate screen never has one.
	if g := replayGrid(t, replay, "surf-scratch", map[string]any{"max_scrollback_rows": 500}); g["scrollback_rows"] != 0 || g["history_rows"] != 0 {
		t.Fatalf("a fresh terminal has no history, got %v", g["scrollback_rows"])
	}
	if g := replayGrid(t, replay, "surf-wide", map[string]any{"max_scrollback_rows": 500}); g["scrollback_rows"] != 0 || g["active_screen"] != "alternate" {
		t.Fatalf("the alternate screen has no scrollback, got %v", g["scrollback_rows"])
	}
}

// TestDemoSharedSizing checks the demo's take on cmux's shared sizing: a size
// report re-lays the terminal out at the reported size, out-of-range reports
// are clamped, and the layout springs back once reports stop.
func TestDemoSharedSizing(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	replay := d.handlers["mobile.terminal.replay"]

	if cols := replayGrid(t, replay, "surf-api", nil)["columns"]; cols != demoColumns {
		t.Fatalf("without a report the grid should be %d columns, got %v", demoColumns, cols)
	}

	// A phone-sized report: the grid shrinks and lines are clipped to its width.
	grid := replayGrid(t, replay, "surf-docs", phoneReport)
	if grid["columns"] != 60 || grid["rows"] != 30 {
		t.Fatalf("report should size the grid 60x30, got %vx%v", grid["columns"], grid["rows"])
	}
	spans, _ := grid["row_spans"].([]any)
	for _, s := range spans {
		span := s.(map[string]any)
		if int(span["column"].(int))+demoWidth(span["text"].(string)) > 60 {
			t.Fatalf("span overflows the reported width: %+v", span)
		}
	}

	// Clamped the way cmux does.
	huge := map[string]any{"client_id": "web-demo", "viewport_columns": 5, "viewport_rows": 999}
	grid = replayGrid(t, replay, "surf-api", huge)
	if grid["columns"] != 20 || grid["rows"] != 120 {
		t.Fatalf("report should be clamped to 20x120, got %vx%v", grid["columns"], grid["rows"])
	}

	// The layout returns to the Mac's size when reports stop arriving.
	terminal := d.terminals["surf-api"]
	d.mu.Lock()
	terminal.reportedAt = time.Now().Add(-reportTTL - time.Second)
	d.mu.Unlock()
	if cols := replayGrid(t, replay, "surf-api", nil)["columns"]; cols != demoColumns {
		t.Fatalf("after the report expired the grid should be %d columns, got %v", demoColumns, cols)
	}
}

// workspaceCall invokes one of the demo's workspace.* handlers with params and
// returns the ok flag, the result and the error code.
func workspaceCall(t *testing.T, handler Handler, params map[string]any) (bool, map[string]any, string) {
	t.Helper()
	encoded, err := json.Marshal(params)
	if err != nil {
		t.Fatal(err)
	}
	var ok bool
	var result map[string]any
	var code string
	handler(Request{Params: encoded}, func(o bool, res any, c, _ string) {
		ok = o
		if res != nil {
			result, _ = res.(map[string]any)
		}
		code = c
	})
	return ok, result, code
}

// demoTitles lists the workspace titles in list order.
func demoTitles(t *testing.T, list Handler) []string {
	t.Helper()
	var result map[string]any
	list(Request{Params: json.RawMessage(`null`)}, func(ok bool, res any, code, message string) {
		if !ok {
			t.Fatalf("workspace.list failed: %s %s", code, message)
		}
		result, _ = res.(map[string]any)
	})
	rows, _ := result["workspaces"].([]any)
	titles := make([]string, 0, len(rows))
	for _, r := range rows {
		titles = append(titles, r.(map[string]any)["title"].(string))
	}
	return titles
}

// demoWorkspaceRow returns one workspace row from the list result by id.
func demoWorkspaceRow(t *testing.T, list Handler, id string) map[string]any {
	t.Helper()
	var result map[string]any
	list(Request{Params: json.RawMessage(`null`)}, func(ok bool, res any, code, message string) {
		if !ok {
			t.Fatalf("workspace.list failed: %s %s", code, message)
		}
		result, _ = res.(map[string]any)
	})
	rows, _ := result["workspaces"].([]any)
	for _, r := range rows {
		row := r.(map[string]any)
		if row["id"] == id {
			return row
		}
	}
	return nil
}

// TestDemoWorkspaceActions checks the demo's workspace.create / close / rename
// / action against its list: a created workspace shows up with a terminal that
// replays, rename and pin change the list row, and close removes the row.
func TestDemoWorkspaceActions(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	list := d.handlers["mobile.workspace.list"]
	replay := d.handlers["mobile.terminal.replay"]
	create := d.handlers["workspace.create"]
	closeWs := d.handlers["workspace.close"]
	rename := d.handlers["workspace.rename"]
	action := d.handlers["workspace.action"]

	if titles := demoTitles(t, list); len(titles) != 11 {
		t.Fatalf("the demo starts with 11 workspaces, got %v", titles)
	}

	ok, res, code := workspaceCall(t, create, map[string]any{"title": "新玩具", "working_directory": "~/work/new", "focus": false})
	if !ok || code != "" {
		t.Fatalf("create failed: ok=%v code=%s", ok, code)
	}
	id, _ := res["workspace_id"].(string)
	if id == "" {
		t.Fatalf("create should return workspace_id, got %v", res)
	}
	row := demoWorkspaceRow(t, list, id)
	if row == nil || row["title"] != "新玩具" || row["current_directory"] != "~/work/new" {
		t.Fatalf("created workspace is not in the list: %v", row)
	}
	terms, _ := row["terminals"].([]any)
	if len(terms) != 1 {
		t.Fatalf("created workspace should have one terminal, got %v", terms)
	}
	// The local socket names a terminal's id "id" (surfaces[] says "surface_id").
	surface := terms[0].(map[string]any)["id"].(string)
	grid := replayGrid(t, replay, surface, nil)
	if grid["columns"] != demoColumns {
		t.Fatalf("the created terminal should replay, got %v", grid)
	}

	// Focusing selects it; without focus the selection stays.
	if ok, _, code = workspaceCall(t, create, map[string]any{"title": "焦点", "cwd": "~/work/focus", "focus": true}); !ok {
		t.Fatalf("create with focus failed: %s", code)
	}
	if row := demoWorkspaceRow(t, list, "ws-created-2"); row == nil || row["is_selected"] != true {
		t.Fatalf("create with focus should select the workspace, got %v", row)
	}

	if ok, _, code = workspaceCall(t, rename, map[string]any{"workspace_id": id, "title": "改名后"}); !ok {
		t.Fatalf("rename failed: %s", code)
	}
	if row := demoWorkspaceRow(t, list, id); row["title"] != "改名后" {
		t.Fatalf("rename should change the title, got %v", row["title"])
	}

	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": id, "action": "pin"}); !ok {
		t.Fatalf("pin failed: %s", code)
	}
	if row := demoWorkspaceRow(t, list, id); row["is_pinned"] != true {
		t.Fatalf("pin should set is_pinned, got %v", row["is_pinned"])
	}
	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": id, "action": "unpin"}); !ok {
		t.Fatalf("unpin failed: %s", code)
	}
	if row := demoWorkspaceRow(t, list, id); row["is_pinned"] != false {
		t.Fatalf("unpin should clear is_pinned, got %v", row["is_pinned"])
	}
	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": id, "action": "set_color"}); ok || code != "invalid_params" {
		t.Fatalf("an unknown action should fail with invalid_params, as a real cmux answers, got ok=%v code=%s", ok, code)
	}

	if ok, _, code = workspaceCall(t, closeWs, map[string]any{"workspace_id": id}); !ok {
		t.Fatalf("close failed: %s", code)
	}
	if row := demoWorkspaceRow(t, list, id); row != nil {
		t.Fatalf("closed workspace should leave the list, got %v", row)
	}
	if ok, _, code = workspaceCall(t, closeWs, map[string]any{"workspace_id": id}); ok || code != "not_found" {
		t.Fatalf("closing again should fail with not_found, got ok=%v code=%s", ok, code)
	}
}

// TestDemoQuestionAnswerShape: the demo answers feed.question.reply only in the
// shape a real client sends — one string per question, the picked labels joined
// with ", " or the custom answer's text — and refuses the option ids a client
// might send by mistake, so the clients' own tests catch it against the demo.
func TestDemoQuestionAnswerShape(t *testing.T) {
	// The demo's question (req-2) asks q1 (multi: ESLint / Prettier / Stylelint) and q2 (single: Rebase / Merge).
	cases := []struct {
		selections []string
		wantOK     bool
	}{
		{[]string{"ESLint, Prettier", "Merge"}, true},
		{[]string{"ESLint", "keep both"}, true},
		{[]string{"keep both", "Merge"}, true},
		{[]string{"eslint", "merge"}, false},                     // option ids, not labels
		{[]string{"ESLint, Prettier"}, false},                    // one answer missing
		{[]string{"ESLint, Prettier", "Rebase", "Merge"}, false}, // one answer too many
		{[]string{"", "Merge"}, false},                           // an empty answer
		// "ESLint, Vitest" would pass as a custom answer: free text can be anything,
		// on the real Mac too, so the demo cannot tell a mistyped label from one.
	}
	for _, c := range cases {
		// A fresh demo each time: like a real cmux it does not consult the registry,
		// so once req-2 is answered there is nothing left to check a shape against.
		d := NewDemo()
		params, _ := json.Marshal(map[string]any{"request_id": "req-2", "selections": c.selections})
		var gotOK bool
		var gotCode string
		d.handlers["feed.question.reply"](Request{Method: "feed.question.reply", Params: params}, func(o bool, _ any, cd, _ string) {
			gotOK, gotCode = o, cd
		})
		d.Close()
		if gotOK != c.wantOK {
			t.Fatalf("selections %v: ok=%v code=%s, want ok=%v", c.selections, gotOK, gotCode, c.wantOK)
		}
		if !c.wantOK && gotCode != "invalid_params" {
			t.Fatalf("selections %v: code %q, want invalid_params", c.selections, gotCode)
		}
	}

	d := NewDemo()
	defer d.Close()
	// The handler reads the method to know which shape to check, as the real dispatcher does.
	call := func(params map[string]any) (bool, string) {
		t.Helper()
		encoded, err := json.Marshal(params)
		if err != nil {
			t.Fatal(err)
		}
		var ok bool
		var code string
		d.handlers["feed.question.reply"](Request{Method: "feed.question.reply", Params: encoded}, func(o bool, _ any, c, _ string) {
			ok, code = o, c
		})
		return ok, code
	}
	if ok, code := call(map[string]any{"request_id": "req-2"}); ok || code != "invalid_params" {
		t.Fatalf("a reply without selections should fail with invalid_params, got ok=%v code=%s", ok, code)
	}
	// A well-shaped reply resolves the item, as on a real cmux.
	if ok, code := call(map[string]any{"request_id": "req-2", "selections": []string{"ESLint", "Merge"}}); !ok {
		t.Fatalf("a well-shaped reply should be delivered, got %s", code)
	}
	if got := demoFeedRequestIDs(t, d.handlers["feed.list"]); containsString(got, "req-2") {
		t.Fatalf("req-2 should be resolved, the feed still has %v", got)
	}
}

func demoFeedRequestIDs(t *testing.T, feedList Handler) []string {
	t.Helper()
	out := make([]string, 0)
	for _, it := range demoFeedItems(t, feedList, true) {
		out = append(out, it["request_id"].(string))
	}
	return out
}

/** The rows feed.list answers; the demo builds the slice as []any, the wire would carry JSON. */
func demoFeedItems(t *testing.T, feedList Handler, pendingOnly bool) []demoFeedItem {
	t.Helper()
	var result map[string]any
	feedList(Request{Params: json.RawMessage(`{"pending_only":` + fmt.Sprint(pendingOnly) + `}`)}, func(_ bool, res any, code, message string) {
		if res != nil {
			result, _ = res.(map[string]any)
		}
	})
	out := make([]demoFeedItem, 0)
	switch items := result["items"].(type) {
	case []any:
		for _, it := range items {
			if row, ok := it.(demoFeedItem); ok {
				out = append(out, row)
			}
		}
	case []demoFeedItem:
		out = append(out, items...)
	}
	return out
}

// TestDemoFeedTimeline: the approvals timeline reads feed.list without
// pending_only, and like a real cmux the demo keeps a settled row with what it
// was decided (status "resolved" + decision + resolved_at, as the control
// socket encodes WorkstreamItem.status), while pending_only leaves it out.
func TestDemoFeedTimeline(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	list := func(pendingOnly bool) []demoFeedItem {
		return demoFeedItems(t, d.handlers["feed.list"], pendingOnly)
	}
	byID := func(items []demoFeedItem, id string) demoFeedItem {
		for _, it := range items {
			if it["request_id"] == id {
				return it
			}
		}
		return nil
	}
	all := list(false)
	if len(all) != 5 {
		t.Fatalf("the timeline lists every actionable row, got %d: %v", len(all), demoFeedRequestIDs(t, d.handlers["feed.list"]))
	}
	// Newest first: the settled fixtures are the oldest two and come last (the expired one is the newer of them).
	if all[0]["request_id"] != "req-3" || all[3]["request_id"] != "req-old-2" || all[4]["request_id"] != "req-old-1" {
		t.Fatalf("the timeline is newest first, got %v …", all[0]["request_id"])
	}
	if it := byID(all, "req-old-1"); it["status"] != "resolved" || it["decision"].(map[string]any)["mode"] != "always" || it["resolved_at"] == "" {
		t.Fatalf("a resolved row carries status, decision and resolved_at, got %v", it)
	}
	if it := byID(all, "req-old-2"); it["status"] != "expired" || it["resolved_at"] == "" || it["decision"] != nil {
		t.Fatalf("an expired row carries resolved_at and no decision, got %v", it)
	}
	if got := demoFeedRequestIDs(t, d.handlers["feed.list"]); len(got) != 3 {
		t.Fatalf("pending_only leaves the settled rows out, got %v", got)
	}

	reply := func(method string, params map[string]any) bool {
		t.Helper()
		encoded, _ := json.Marshal(params)
		var ok bool
		d.handlers[method](Request{Method: method, Params: encoded}, func(o bool, _ any, c, m string) {
			if !o {
				t.Fatalf("%s failed: %s %s", method, c, m)
			}
			ok = o
		})
		return ok
	}
	reply("feed.permission.reply", map[string]any{"request_id": "req-1", "mode": "once"})
	reply("feed.exit_plan.reply", map[string]any{"request_id": "req-3", "mode": "manual", "feedback": "add a rollback step"})
	reply("feed.question.reply", map[string]any{"request_id": "req-2", "selections": []string{"ESLint", "Merge"}})
	if got := demoFeedRequestIDs(t, d.handlers["feed.list"]); len(got) != 0 {
		t.Fatalf("everything answered, the pending list should be empty, got %v", got)
	}
	all = list(false)
	if len(all) != 5 {
		t.Fatalf("the timeline keeps every row once settled, got %d", len(all))
	}
	if it := byID(all, "req-1"); it["status"] != "resolved" || it["decision"].(map[string]any)["kind"] != "permission" || it["decision"].(map[string]any)["mode"] != "once" {
		t.Fatalf("the permission row reads allowed once, got %v", it)
	}
	if it := byID(all, "req-3"); it["decision"].(map[string]any)["feedback"] != "add a rollback step" {
		t.Fatalf("a plan sent back carries its reason, got %v", it["decision"])
	}
	if it := byID(all, "req-2"); it["decision"].(map[string]any)["kind"] != "question" {
		t.Fatalf("the question row carries its answers, got %v", it["decision"])
	}
	// Like the real handlers, an unknown or already-settled request is still delivered and changes nothing.
	reply("feed.permission.reply", map[string]any{"request_id": "req-1", "mode": "deny"})
	if it := byID(list(false), "req-1"); it["decision"].(map[string]any)["mode"] != "once" {
		t.Fatalf("a settled row is not settled again, got %v", it["decision"])
	}
}

// TestDemoSplitAndReadText: the terminal menu's two actions against the demo.
// surface.split adds a terminal to the workspace and answers its surface_id
// (the Mac's focus untouched unless focus is set); surface.read_text answers
// the screen as plain text whose lines are laid out like the grid, so a client
// can show and copy it.
func TestDemoSplitAndReadText(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	list := d.handlers["mobile.workspace.list"]
	split := d.handlers["surface.split"]
	read := d.handlers["surface.read_text"]

	row := demoWorkspaceRow(t, list, "ws-db")
	terms, _ := row["terminals"].([]any)
	if len(terms) != 2 {
		t.Fatalf("ws-db starts with two terminals, got %v", terms)
	}
	ok, res, code := workspaceCall(t, split, map[string]any{"workspace_id": "ws-db", "direction": "right", "focus": false})
	if !ok || code != "" {
		t.Fatalf("split failed: ok=%v code=%s", ok, code)
	}
	surface, _ := res["surface_id"].(string)
	if surface == "" || res["workspace_id"] != "ws-db" || res["pane_id"] == "" {
		t.Fatalf("split should answer the new terminal's ids, got %v", res)
	}
	row = demoWorkspaceRow(t, list, "ws-db")
	terms, _ = row["terminals"].([]any)
	if len(terms) != 3 || terms[2].(map[string]any)["id"] != surface {
		t.Fatalf("the new terminal should join the workspace, got %v", terms)
	}
	// Without focus the Mac keeps its own focused terminal.
	if terms[1].(map[string]any)["is_focused"] != true || terms[2].(map[string]any)["is_focused"] != false {
		t.Fatalf("split without focus must not move the Mac's focus, got %v", terms)
	}
	if ok, _, code = workspaceCall(t, split, map[string]any{"workspace_id": "ws-db", "direction": "sideways"}); ok || code != "invalid_params" {
		t.Fatalf("a bad direction should fail with invalid_params, got ok=%v code=%s", ok, code)
	}
	if ok, _, code = workspaceCall(t, split, map[string]any{"workspace_id": "ws-nope", "direction": "right"}); ok || code != "not_found" {
		t.Fatalf("an unknown workspace should fail with not_found, got ok=%v code=%s", ok, code)
	}

	ok, res, code = workspaceCall(t, read, map[string]any{"surface_id": "surf-db"})
	if !ok || code != "" {
		t.Fatalf("read_text failed: ok=%v code=%s", ok, code)
	}
	text, _ := res["text"].(string)
	if !strings.Contains(text, "迁移") || !strings.Contains(text, "cols × 30 rows") {
		t.Fatalf("read_text should carry the screen's text, got:\n%s", text)
	}
	for i, line := range strings.Split(text, "\n") {
		if demoWidth(line) > demoColumns {
			t.Fatalf("line %d runs past the grid width (%d): %q", i, demoWidth(line), line)
		}
	}
	decoded, err := base64.StdEncoding.DecodeString(res["base64"].(string))
	if err != nil || string(decoded) != text {
		t.Fatalf("base64 should be the same bytes as text, got err=%v", err)
	}
	if res["workspace_id"] != "ws-db" || res["surface_id"] != "surf-db" {
		t.Fatalf("read_text should name the terminal it read, got %v", res)
	}
	if ok, _, code = workspaceCall(t, read, map[string]any{"surface_id": "surf-nope"}); ok || code != "not_found" {
		t.Fatalf("an unknown surface should fail with not_found, got ok=%v code=%s", ok, code)
	}
}

// TestDemoMacSurfaces: the surfaces the phone cannot draw travel in surfaces[]
// with their kinds and never in terminals[]; surface.focus selects their
// workspace on the Mac, marks the surface focused and names both in its answer.
func TestDemoMacSurfaces(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	list := d.handlers["mobile.workspace.list"]
	focus := d.handlers["surface.focus"]

	row := demoWorkspaceRow(t, list, "ws-api")
	terms, _ := row["terminals"].([]any)
	surfaces, _ := row["surfaces"].([]any)
	if len(terms) != 1 || len(surfaces) != 3 {
		t.Fatalf("ws-api should list one terminal and three surfaces, got %v / %v", terms, surfaces)
	}
	if s := surfaces[1].(map[string]any); s["kind"] != "browser" || s["surface_id"] != "surf-api-docs" || s["is_focused"] != false {
		t.Fatalf("the browser pane should be a non-focused surface, got %v", s)
	}
	if row["is_selected"] != false {
		t.Fatalf("ws-api should not be selected at first, got %v", row["is_selected"])
	}

	ok, res, code := workspaceCall(t, focus, map[string]any{"workspace_id": "ws-api", "surface_id": "surf-api-docs"})
	if !ok || code != "" || res["workspace_id"] != "ws-api" || res["surface_id"] != "surf-api-docs" {
		t.Fatalf("focus should answer the workspace and surface, got ok=%v code=%s res=%v", ok, code, res)
	}
	row = demoWorkspaceRow(t, list, "ws-api")
	surfaces, _ = row["surfaces"].([]any)
	if row["is_selected"] != true || surfaces[1].(map[string]any)["is_focused"] != true || surfaces[2].(map[string]any)["is_focused"] != false {
		t.Fatalf("focus should select the workspace and focus the surface, got %v", row)
	}
	if ok, _, code = workspaceCall(t, focus, map[string]any{"workspace_id": "ws-api", "surface_id": "surf-nope"}); ok || code != "not_found" {
		t.Fatalf("an unknown surface should fail with not_found, got ok=%v code=%s", ok, code)
	}
	if ok, _, code = workspaceCall(t, focus, map[string]any{"workspace_id": "ws-api"}); ok || code != "invalid_params" {
		t.Fatalf("a missing surface_id should fail with invalid_params, got ok=%v code=%s", ok, code)
	}
}

// TestDemoGroupsFollowTheSidebarInvariants: the demo's groups[] carries every
// field a real cmux sends and agrees with workspaces[] the way the clients'
// grouped list assumes (WorkspacesModel+GroupInvariants, v0.65.2.2) — members
// contiguous with the anchor first, the pinned tier in front, every member id
// resolvable, an empty group's anchor a placeholder — and pinning an ungrouped
// workspace moves it between the tiers as the Mac does, since the clients no
// longer reorder locally.
func TestDemoGroupsFollowTheSidebarInvariants(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	list := d.handlers["mobile.workspace.list"]
	action := d.handlers["workspace.action"]
	closeWs := d.handlers["workspace.close"]

	var result map[string]any
	list(Request{Params: json.RawMessage(`null`)}, func(ok bool, res any, code, message string) {
		if !ok {
			t.Fatalf("workspace.list failed: %s %s", code, message)
		}
		result, _ = res.(map[string]any)
	})
	rows, _ := result["workspaces"].([]any)
	groups, _ := result["groups"].([]any)
	if len(rows) != 11 || len(groups) != 4 {
		t.Fatalf("expected 11 workspaces and 4 groups, got %d and %d", len(rows), len(groups))
	}
	// The order the Mac sidebar has: the pinned tier first, then the unpinned groups and rows interleaved.
	want := []string{"工作", "api-server", "docs-site", "网关重构", "临时", "cmux-Harmony", "cmux-Harmony", "数据迁移", "等待恢复", "实验", "playground"}
	if got := demoTitles(t, list); strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("the sidebar order changed: %v", got)
	}

	position := map[string]int{}
	for i, r := range rows {
		row := r.(map[string]any)
		position[row["id"].(string)] = i
	}
	checkGroup := func(i int, id, name, anchor string, members []string, pinned, collapsed bool) map[string]any {
		t.Helper()
		g := groups[i].(map[string]any)
		if g["id"] != id || g["name"] != name {
			t.Fatalf("group %d should be %s %q, got %v", i, id, name, g["id"])
		}
		for _, field := range []string{"is_collapsed", "is_pinned", "icon_symbol", "is_empty", "anchor_workspace_id", "member_workspace_ids", "anchor_workspace_provenance", "anchor_workspace_is_generated"} {
			if _, ok := g[field]; !ok {
				t.Fatalf("group %s lacks %s, which a real cmux sends", id, field)
			}
		}
		if g["is_pinned"] != pinned || g["is_collapsed"] != collapsed || g["is_empty"] != false {
			t.Fatalf("group %s: pinned=%v collapsed=%v empty=%v", id, g["is_pinned"], g["is_collapsed"], g["is_empty"])
		}
		if g["anchor_workspace_id"] != anchor {
			t.Fatalf("group %s should be anchored on %s, got %v", id, anchor, g["anchor_workspace_id"])
		}
		got := make([]string, 0)
		for _, m := range g["member_workspace_ids"].([]string) {
			got = append(got, m)
		}
		if strings.Join(got, ",") != strings.Join(members, ",") {
			t.Fatalf("group %s members should be %v, got %v", id, members, got)
		}
		// Members contiguous in sidebar order with the anchor first, each naming the group back.
		first := position[members[0]]
		if members[0] != anchor {
			t.Fatalf("group %s: the anchor %s should lead its members %v", id, anchor, members)
		}
		for j, m := range members {
			if position[m] != first+j {
				t.Fatalf("group %s: member %s is at %d, expected %d (members must be contiguous)", id, m, position[m], first+j)
			}
			if row := demoWorkspaceRow(t, list, m); row["group_id"] != id {
				t.Fatalf("group %s: member %s has group_id %v", id, m, row["group_id"])
			}
		}
		return g
	}
	work := checkGroup(0, "grp-work", "工作", "ws-anchor-work", []string{"ws-anchor-work", "ws-api", "ws-docs", "ws-wide"}, true, false)
	if work["anchor_workspace_provenance"] != "generated" || work["anchor_workspace_is_generated"] != true || work["icon_symbol"] != "briefcase" {
		t.Fatalf("grp-work should carry its generated anchor's fields, got %v", work)
	}
	if row := demoWorkspaceRow(t, list, "ws-anchor-work"); row["is_pinned"] != true || row["is_selected"] != true {
		t.Fatalf("the pinned group's anchor should be pinned and the Mac's selection, got %v", row)
	}
	if row := demoWorkspaceRow(t, list, "ws-api"); row["is_pinned"] != false {
		t.Fatalf("a member of a pinned group keeps its own pin flag, got %v", row["is_pinned"])
	}
	if row := demoWorkspaceRow(t, list, "ws-scratch"); row["is_pinned"] != true || row["group_id"] != nil {
		t.Fatalf("ws-scratch should be a pinned ungrouped row, got %v", row)
	}
	harmony := checkGroup(1, "grp-harmony", "cmux-Harmony", "ws-harmony", []string{"ws-harmony", "ws-harmony-web"}, false, false)
	if harmony["anchor_workspace_provenance"] != "user" || harmony["anchor_workspace_is_generated"] != false {
		t.Fatalf("grp-harmony should carry its user anchor's fields, got %v", harmony)
	}
	// The same-named pair: equal titles, different directories.
	if a, b := demoWorkspaceRow(t, list, "ws-harmony"), demoWorkspaceRow(t, list, "ws-harmony-web"); a["title"] != b["title"] || a["current_directory"] == b["current_directory"] {
		t.Fatalf("the two cmux-Harmony rows should share a title and differ in directory, got %v / %v", a["title"], b["current_directory"])
	}
	checkGroup(2, "grp-lab", "实验", "ws-lab", []string{"ws-lab", "ws-play"}, false, true)
	// The empty group: hidden on the phones, never a workspace id to resolve.
	archive := groups[3].(map[string]any)
	if archive["id"] != "grp-archive" || archive["is_empty"] != true || archive["anchor_workspace_id"] != "grp-archive" || len(archive["member_workspace_ids"].([]string)) != 0 {
		t.Fatalf("the empty group should carry the placeholder anchor, got %v", archive)
	}
	if demoWorkspaceRow(t, list, "grp-archive") != nil {
		t.Fatalf("the empty group's placeholder anchor must not be a workspace")
	}

	// Pinning an ungrouped workspace moves it up behind the pinned tier; unpinning brings it back down.
	ok, res, code := workspaceCall(t, d.handlers["workspace.create"], map[string]any{"title": "新玩具", "working_directory": "~/work/new"})
	if !ok || code != "" {
		t.Fatalf("create failed: ok=%v code=%s", ok, code)
	}
	id := res["workspace_id"].(string)
	if titles := demoTitles(t, list); titles[len(titles)-1] != "新玩具" || len(titles) != 12 {
		t.Fatalf("a created workspace should land at the end, got %v", titles)
	}
	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": id, "action": "pin"}); !ok {
		t.Fatalf("pin failed: %s", code)
	}
	if titles := demoTitles(t, list); titles[5] != "新玩具" || titles[6] != "cmux-Harmony" || demoWorkspaceRow(t, list, id)["is_pinned"] != true {
		t.Fatalf("a pinned workspace should move up behind the pinned tier, got %v", titles)
	}
	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": id, "action": "unpin"}); !ok {
		t.Fatalf("unpin failed: %s", code)
	}
	// The boundary is the same slot: behind the pinned rows is in front of the unpinned ones.
	if titles := demoTitles(t, list); titles[5] != "新玩具" || titles[6] != "cmux-Harmony" || demoWorkspaceRow(t, list, id)["is_pinned"] != false {
		t.Fatalf("an unpinned workspace should move back down in front of the unpinned tier, got %v", titles)
	}
	if row := demoWorkspaceRow(t, list, "ws-api"); row["is_pinned"] != false {
		t.Fatalf("a member's pin follows its group and must not change here, got %v", row["is_pinned"])
	}
	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": "ws-api", "action": "pin"}); !ok {
		t.Fatalf("pinning a member failed: %s", code)
	}
	if titles := demoTitles(t, list); titles[1] != "api-server" {
		t.Fatalf("a member stays with its group when pinned, got %v", titles)
	}
	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": "ws-api", "action": "unpin"}); !ok {
		t.Fatalf("unpinning a member failed: %s", code)
	}

	// Closing an anchor hands the group to its first member; closing every member empties it.
	if ok, _, code = workspaceCall(t, closeWs, map[string]any{"workspace_id": "ws-harmony"}); !ok {
		t.Fatalf("close the anchor failed: %s", code)
	}
	harmony = demoList(t, list)["groups"].([]any)[1].(map[string]any)
	if harmony["anchor_workspace_id"] != "ws-harmony-web" || harmony["is_empty"] != false {
		t.Fatalf("after the anchor closed the first member should anchor the group, got %v", harmony)
	}
	if ok, _, code = workspaceCall(t, closeWs, map[string]any{"workspace_id": "ws-harmony-web"}); !ok {
		t.Fatalf("close the last member failed: %s", code)
	}
	harmony = demoList(t, list)["groups"].([]any)[1].(map[string]any)
	if harmony["anchor_workspace_id"] != "grp-harmony" || harmony["is_empty"] != true || len(harmony["member_workspace_ids"].([]string)) != 0 {
		t.Fatalf("with no members left the group should be empty with the placeholder anchor, got %v", harmony)
	}
}

// demoList fetches the demo's whole mobile.workspace.list result.
func demoList(t *testing.T, list Handler) map[string]any {
	t.Helper()
	var result map[string]any
	list(Request{Params: json.RawMessage(`null`)}, func(ok bool, res any, code, message string) {
		if !ok {
			t.Fatalf("workspace.list failed: %s %s", code, message)
		}
		result, _ = res.(map[string]any)
	})
	return result
}

// TestDemoRealisticGrids: the wide terminal replays at its own 153x52, every
// span sits inside the grid and tiles its row when measured the way the
// clients measure, a long line is clipped exactly at the last column, and a
// terminal without a live surface answers ok with no grid, as a real cmux does.
func TestDemoRealisticGrids(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	replay := d.handlers["mobile.terminal.replay"]
	list := d.handlers["mobile.workspace.list"]

	grid := replayGrid(t, replay, "surf-wide", nil)
	if asInt(t, grid["columns"]) != 153 || asInt(t, grid["rows"]) != 52 {
		t.Fatalf("the wide terminal should replay at 153x52, got %vx%v", grid["columns"], grid["rows"])
	}
	spans := grid["row_spans"].([]any)
	if len(spans) < 200 {
		t.Fatalf("the wide grid should carry hundreds of spans, got %d", len(spans))
	}
	type cell struct{ col, end int }
	rows := map[int][]cell{}
	widest := 0
	for _, s := range spans {
		m := s.(map[string]any)
		col, row := asInt(t, m["column"]), asInt(t, m["row"])
		text := m["text"].(string)
		end := col + demoWidth(text)
		if row < 0 || row >= 52 || col < 0 || end > 153 || text == "" {
			t.Fatalf("span outside the grid or empty: %v", m)
		}
		if end > widest {
			widest = end
		}
		rows[row] = append(rows[row], cell{col, end})
	}
	if widest != 153 {
		t.Fatalf("a long line should be clipped exactly at the last column; widest span ends at %d", widest)
	}
	for row, cells := range rows {
		for i := 1; i < len(cells); i++ {
			if cells[i].col != cells[i-1].end {
				t.Fatalf("row %d: span %d starts at %d, the previous one ends at %d", row, i, cells[i].col, cells[i-1].end)
			}
		}
	}
	if text := gridText(t, replay, "surf-wide"); !strings.Contains(text, "全部通过") || !strings.Contains(text, "╭") {
		t.Fatalf("the wide body should carry its CJK transcript and box drawing, got %q", text[:80])
	}

	// is_ready follows the surface, and a replay without one answers ok and no grid.
	wait := d.terminals["surf-wait"]
	if got := demoWorkspaceRow(t, list, "ws-wait")["terminals"].([]any)[0].(map[string]any)["is_ready"]; got != wait.isReady(time.Now()) {
		t.Fatalf("is_ready should follow the surface: list says %v", got)
	}
	wait.ready = func(time.Time) bool { return false }
	var ok bool
	var result map[string]any
	replay(Request{Params: json.RawMessage(`{"surface_id":"surf-wait"}`)},
		func(o bool, res any, code, message string) { ok, result = o, res.(map[string]any) })
	if !ok || result["render_grid"] != nil || result["surface_id"] != "surf-wait" {
		t.Fatalf("a terminal without a live surface should answer ok with no grid, got ok=%v %v", ok, result)
	}
	wait.ready = nil
	if asInt(t, replayGrid(t, replay, "surf-wait", nil)["columns"]) != demoColumns {
		t.Fatalf("the terminal should replay again once it has a surface")
	}

	// A phone-width report overrides the terminal's own size, as on a real cmux.
	if g := replayGrid(t, replay, "surf-wide", phoneReport); asInt(t, g["columns"]) != 60 || asInt(t, g["rows"]) != 30 {
		t.Fatalf("a size report should re-lay the wide terminal out, got %vx%v", g["columns"], g["rows"])
	}
}

// asInt reads a number out of a demo result, which is a Go map (int) when a
// handler is called directly and JSON (float64) after a round trip.
func asInt(t *testing.T, v any) int {
	t.Helper()
	switch n := v.(type) {
	case int:
		return n
	case float64:
		return int(n)
	}
	t.Fatalf("not a number: %v (%T)", v, v)
	return 0
}
