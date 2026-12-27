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
