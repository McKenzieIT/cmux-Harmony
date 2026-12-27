package cmuxtest

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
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
