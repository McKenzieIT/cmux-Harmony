package cmuxtest

import (
	"encoding/json"
	"testing"
)

// TestDemoTodos: the workspace.todo.* / workspace.status.* verbs answer in the
// shapes of the local control socket (cmux v0.65.2.2
// ControlCommandCoordinator+WorkspaceTodo), and the todo surface in
// mobile.workspace.list carries the same checklist the verbs change.
func TestDemoTodos(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	call := func(method string, params map[string]any) (bool, map[string]any, string) {
		t.Helper()
		encoded, err := json.Marshal(params)
		if err != nil {
			t.Fatal(err)
		}
		var ok bool
		var result map[string]any
		var code string
		d.handlers[method](Request{Method: method, Params: encoded}, func(o bool, res any, c, _ string) {
			ok = o
			if res != nil {
				result, _ = res.(map[string]any)
			}
			code = c
		})
		return ok, result, code
	}
	must := func(method string, params map[string]any) map[string]any {
		t.Helper()
		ok, res, code := call(method, params)
		if !ok {
			t.Fatalf("%s %v failed: %s", method, params, code)
		}
		return res
	}
	mustFail := func(method string, params map[string]any, code string) {
		t.Helper()
		ok, _, got := call(method, params)
		if ok || got != code {
			t.Fatalf("%s %v: got ok=%v code=%s, want %s", method, params, ok, got, code)
		}
	}
	items := func(res map[string]any) []any {
		t.Helper()
		rows, _ := res["items"].([]any)
		return rows
	}
	// Handlers are called directly, so numbers keep their Go types (int), not
	// the float64 a JSON round trip would produce.
	num := func(v any) float64 {
		t.Helper()
		switch n := v.(type) {
		case int:
			return float64(n)
		case int64:
			return float64(n)
		case float64:
			return n
		}
		t.Fatalf("not a number: %v (%T)", v, v)
		return 0
	}
	state := func(id string) string {
		t.Helper()
		res := must("workspace.todo.list", map[string]any{"workspace_id": "ws-api"})
		for _, row := range items(res) {
			if m := row.(map[string]any); m["id"] == id {
				return m["state"].(string)
			}
		}
		t.Fatalf("todo item %s not listed", id)
		return ""
	}

	// The seeded checklist travels on the todo surface in the workspace list.
	surfaceTodo := func() map[string]any {
		t.Helper()
		for _, w := range demoList(t, d.handlers["mobile.workspace.list"])["workspaces"].([]any) {
			ws := w.(map[string]any)
			if ws["id"] != "ws-api" {
				continue
			}
			for _, s := range ws["surfaces"].([]any) {
				su := s.(map[string]any)
				if su["kind"] == "todo" {
					todo, _ := su["todo"].(map[string]any)
					return todo
				}
			}
		}
		t.Fatal("no todo surface on ws-api")
		return nil
	}
	todo := surfaceTodo()
	if todo["status"] == "" || todo["status_hidden"] != false {
		t.Fatalf("todo surface payload: %v", todo)
	}
	if len(todo["items"].([]any)) != 3 {
		t.Fatalf("seeded checklist: %v", todo["items"])
	}

	// add: at the end, with progress in the answer.
	res := must("workspace.todo.add", map[string]any{"workspace_id": "ws-api", "text": "  新的待办  "})
	progress := res["progress"].(map[string]any)
	if num(progress["total"]) != 4 || num(progress["completed"]) != 1 {
		t.Fatalf("add progress: %v", progress)
	}
	added, _ := res["item"].(map[string]any)
	if added["text"] != "新的待办" || added["state"] != "pending" || num(added["index"]) != 3 {
		t.Fatalf("added row: %v", added)
	}
	newID := added["id"].(string)
	// set_state by id, edit by id.
	must("workspace.todo.set_state", map[string]any{"workspace_id": "ws-api", "id": newID, "state": "completed"})
	if state(newID) != "completed" {
		t.Fatal("set_state did not stick")
	}
	// A completed item moves within the completed partition even when asked for
	// the top: the clamp keeps the incomplete rows ahead of it.
	must("workspace.todo.move", map[string]any{"workspace_id": "ws-api", "id": newID, "to_index": 0})
	res = must("workspace.todo.list", map[string]any{"workspace_id": "ws-api"})
	movedRows := items(res)
	if movedRows[2].(map[string]any)["id"] != newID {
		t.Fatalf("move left the partition: %v", movedRows)
	}
	// remove and clear report the removed count.
	res = must("workspace.todo.remove", map[string]any{"workspace_id": "ws-api", "id": newID})
	if num(res["removed_count"]) != 1 {
		t.Fatalf("remove removed_count: %v", res["removed_count"])
	}
	mustFail("workspace.todo.set_state", map[string]any{"workspace_id": "ws-api", "id": "td-999", "state": "pending"}, "not_found")
	mustFail("workspace.todo.add", map[string]any{"workspace_id": "ws-api", "text": "   "}, "invalid_params")
	mustFail("workspace.todo.set_state", map[string]any{"workspace_id": "ws-api", "id": "td-2", "state": "done"}, "invalid_params")
	mustFail("workspace.todo.list", map[string]any{"workspace_id": "ws-nope"}, "not_found")

	// status: the override is the effective lane, auto clears it, cycle advances it.
	res = must("workspace.status.set", map[string]any{"workspace_id": "ws-api", "status": "review"})
	if res["effective"] != "review" || res["inferred"] == "" {
		t.Fatalf("status.set: %v", res["effective"])
	}
	if res["override"].(map[string]any)["status"] != "review" {
		t.Fatalf("status.set override: %v", res["override"])
	}
	if surfaceTodo()["status"] != "review" {
		t.Fatal("the surface snapshot did not follow the override")
	}
	res = must("workspace.status.cycle", map[string]any{"workspace_id": "ws-api"})
	if res["effective"] != "done" {
		t.Fatalf("status.cycle: %v", res["effective"])
	}
	res = must("workspace.status.set", map[string]any{"workspace_id": "ws-api", "status": "auto"})
	if res["override"] != nil {
		t.Fatalf("auto did not clear: %v", res["override"])
	}
	mustFail("workspace.status.set", map[string]any{"workspace_id": "ws-api", "status": "later"}, "invalid_params")
}

// TestDemoNotifications: notification.list / mark_read / dismiss answer in the
// shapes of the local socket (cmux v0.65.2.2
// ControlCommandCoordinator+Notification).
func TestDemoNotifications(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	call := func(method string, params map[string]any) (bool, map[string]any, string) {
		t.Helper()
		encoded, err := json.Marshal(params)
		if err != nil {
			t.Fatal(err)
		}
		var ok bool
		var result map[string]any
		var code string
		d.handlers[method](Request{Method: method, Params: encoded}, func(o bool, res any, c, _ string) {
			ok = o
			if res != nil {
				result, _ = res.(map[string]any)
			}
			code = c
		})
		return ok, result, code
	}
	must := func(method string, params map[string]any) map[string]any {
		t.Helper()
		ok, res, code := call(method, params)
		if !ok {
			t.Fatalf("%s %v failed: %s", method, params, code)
		}
		return res
	}
	mustFail := func(method string, params map[string]any, code string) {
		t.Helper()
		ok, _, got := call(method, params)
		if ok || got != code {
			t.Fatalf("%s %v: got ok=%v code=%s, want %s", method, params, ok, got, code)
		}
	}
	rows := func() []any {
		t.Helper()
		list, _ := must("notification.list", nil)["notifications"].([]any)
		return list
	}
	// Handlers are called directly, so numbers keep their Go types (int).
	num := func(v any) float64 {
		t.Helper()
		switch n := v.(type) {
		case int:
			return float64(n)
		case int64:
			return float64(n)
		case float64:
			return n
		}
		t.Fatalf("not a number: %v (%T)", v, v)
		return 0
	}

	if len(rows()) != 4 {
		t.Fatalf("seeded notifications: %d", len(rows()))
	}
	first := rows()[0].(map[string]any)
	if first["workspace_id"] == "" || first["workspace_ref"] == nil || first["created_at"] == "" {
		t.Fatalf("notification row: %v", first)
	}
	if _, has := first["is_read"]; !has {
		t.Fatal("list rows carry is_read")
	}

	// mark_read: exactly one selector.
	res := must("notification.mark_read", map[string]any{"id": "notif-3"})
	if num(res["marked_read"]) != 1 || res["id"] != "notif-3" {
		t.Fatalf("mark_read by id: %v", res)
	}
	res = must("notification.mark_read", map[string]any{"workspace_id": "ws-api"})
	if num(res["marked_read"]) != 1 || res["workspace_ref"] == nil {
		t.Fatalf("mark_read by workspace: %v", res)
	}
	unread := 0
	for _, r := range rows() {
		if !r.(map[string]any)["is_read"].(bool) {
			unread++
		}
	}
	if unread != 1 {
		t.Fatalf("unread after marks: %d", unread)
	}
	res = must("notification.mark_read", map[string]any{"all": true})
	if num(res["marked_read"]) != 1 || res["all"] != true {
		t.Fatalf("mark_read all: %v", res)
	}
	mustFail("notification.mark_read", nil, "invalid_params")
	mustFail("notification.mark_read", map[string]any{"id": "notif-3", "all": true}, "invalid_params")
	mustFail("notification.mark_read", map[string]any{"id": "notif-9"}, "not_found")

	// dismiss: one by id, or every read one.
	res = must("notification.dismiss", map[string]any{"id": "notif-1"})
	if num(res["dismissed"]) != 1 || res["id"] != "notif-1" {
		t.Fatalf("dismiss by id: %v", res)
	}
	if len(rows()) != 3 {
		t.Fatalf("notifications after dismiss: %d", len(rows()))
	}
	res = must("notification.dismiss", map[string]any{"all_read": true})
	if num(res["dismissed"]) != 3 || res["all_read"] != true {
		t.Fatalf("dismiss all_read: %v", res)
	}
	if len(rows()) != 0 {
		t.Fatal("read notifications survived dismiss all_read")
	}
	mustFail("notification.dismiss", nil, "invalid_params")
	mustFail("notification.dismiss", map[string]any{"id": "notif-1"}, "not_found")
}
