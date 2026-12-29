package cmuxtest

import (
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

	if titles := demoTitles(t, list); len(titles) != 3 {
		t.Fatalf("the demo starts with 3 workspaces, got %v", titles)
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
	if ok, _, code = workspaceCall(t, action, map[string]any{"workspace_id": id, "action": "set_color"}); ok || code != "unknown_action" {
		t.Fatalf("an unknown action should fail with unknown_action, got ok=%v code=%s", ok, code)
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
