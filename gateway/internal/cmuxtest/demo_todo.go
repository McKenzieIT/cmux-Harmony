package cmuxtest

import (
	"encoding/json"
	"fmt"
	"strings"
	"time"
)

// The workspace.todo.* / workspace.status.* verbs of the local control socket
// (cmux v0.65.2.2 ControlCommandCoordinator+WorkspaceTodo.swift) and the
// notification.list / mark_read / dismiss trio
// (ControlCommandCoordinator+Notification.swift). The todo checklist also
// rides on the todo surface in mobile.workspace.list
// (TerminalController+MobileSurfaces.swift mobileTodoPayload). Status lanes,
// item states, limits, payload fields and error codes follow the source; the
// bounds are the shared mobile ones (maxItems 50, maxTextLength 500).

// Todo limits and lanes, as the shared mobile models spell them.
const (
	todoMaxItems      = 50
	todoMaxTextLength = 500
)

var todoItemStates = []string{"pending", "in_progress", "completed"}

var todoStatusLanes = []string{"todo", "working", "needs-attention", "review", "done"}

// demoTodoItem is one checklist row; ids are stable like the Mac's UUIDs.
type demoTodoItem struct {
	id     string
	text   string
	state  string // pending | in_progress | completed
	origin string // user | agent
}

// demoNotification is one row of notification.list.
type demoNotification struct {
	id         string
	workspace  string
	surface    string // "" when the notification has no surface target
	title      string
	subtitle   string
	body       string
	tabTitle   string
	createdAt  time.Time
	read       bool
}

// --- Todo state helpers (call with the lock held) ---

// todoItems returns the workspace's checklist in storage order.
func (ws *demoWorkspace) todoItems() []demoTodoItem {
	if ws.todoItemsField == nil {
		return []demoTodoItem{}
	}
	return ws.todoItemsField
}

// todoStatusEffective is the override when one is set, else the inferred lane.
func (d *Demo) todoStatusEffective(ws *demoWorkspace) (effective, inferred string) {
	inferred = d.todoStatusInferred(ws)
	if ws.todoOverride != "" {
		return ws.todoOverride, inferred
	}
	return inferred, inferred
}

// todoStatusInferred is the demo's stand-in for the Mac's signal-driven lane:
// a workspace with an agent waiting for input needs attention, one with a
// running agent is working, anything else is todo.
func (d *Demo) todoStatusInferred(ws *demoWorkspace) string {
	for _, t := range ws.terminals {
		if strings.Contains(t.heading, "等待") {
			return "needs-attention"
		}
	}
	for _, t := range ws.terminals {
		if t.title == "zsh" {
			continue
		}
		return "working"
	}
	return "todo"
}

// todoProgress is the checklist's progress payload.
func todoProgress(items []demoTodoItem) map[string]any {
	completed := 0
	first := ""
	for _, it := range items {
		if it.state == "completed" {
			completed++
			continue
		}
		if first == "" {
			first = it.text
		}
	}
	var firstAny any
	if first != "" {
		firstAny = first
	}
	return map[string]any{"completed": completed, "total": len(items), "first_unchecked_text": firstAny}
}

// todoItemPayload is one row with its current 0-based index.
func todoItemPayload(it demoTodoItem, index int) map[string]any {
	return map[string]any{"id": it.id, "text": it.text, "state": it.state, "origin": it.origin, "index": index}
}

// todoIdentity is the workspace/window identity every payload carries.
func (d *Demo) todoIdentity(ws *demoWorkspace) map[string]any {
	return map[string]any{
		"workspace_id": ws.id, "workspace_ref": fmt.Sprintf("workspace:%d", ws.ref),
		"window_id": "win-1", "window_ref": "window:1",
	}
}

// todoListPayload is the checklist answer (workspace.todo.list, and of the
// atomic set).
func (d *Demo) todoListPayload(ws *demoWorkspace) map[string]any {
	items := ws.todoItems()
	rows := make([]any, 0, len(items))
	for i, it := range items {
		rows = append(rows, todoItemPayload(it, i))
	}
	out := d.todoIdentity(ws)
	out["items"] = rows
	out["progress"] = todoProgress(items)
	return out
}

// todoMutationPayload is the shared mutation answer: identity, the touched
// item, and the post-mutation progress.
func (d *Demo) todoMutationPayload(ws *demoWorkspace, touched *demoTodoItem, removedCount int) map[string]any {
	out := d.todoIdentity(ws)
	if touched != nil {
		items := ws.todoItems()
		for i, it := range items {
			if it.id == touched.id {
				out["item"] = todoItemPayload(it, i)
				break
			}
		}
	}
	if removedCount > 0 {
		out["removed_count"] = removedCount
	}
	out["progress"] = todoProgress(ws.todoItems())
	return out
}

// todoStatusPayload is the status lane answer.
func (d *Demo) todoStatusPayload(ws *demoWorkspace) map[string]any {
	effective, inferred := d.todoStatusEffective(ws)
	var override any
	if ws.todoOverride != "" {
		override = map[string]any{"status": ws.todoOverride, "inferred_at_override": ws.todoOverrideAt.UTC().Format(time.RFC3339Nano)}
	}
	return map[string]any{
		"workspace_id": ws.id, "workspace_ref": fmt.Sprintf("workspace:%d", ws.ref),
		"window_id": "win-1", "window_ref": "window:1",
		"effective": effective, "inferred": inferred, "override": override,
		"signals": map[string]any{
			"any_agent_needs_input":                effective == "needs-attention",
			"any_agent_running":                    effective == "working",
			"any_open_pull_request":                false,
			"has_pull_requests":                    false,
			"all_pull_requests_merged_or_closed":   false,
			"is_git_dirty":                         false,
		},
	}
}

// todoSnapshotPayload is what a todo surface carries in mobile.workspace.list
// (TerminalController+MobileSurfaces mobileTodoPayload): no index, no refs,
// the effective status only.
func (d *Demo) todoSnapshotPayload(ws *demoWorkspace) map[string]any {
	effective, _ := d.todoStatusEffective(ws)
	items := ws.todoItems()
	rows := make([]any, 0, len(items))
	for _, it := range items {
		rows = append(rows, map[string]any{"id": it.id, "text": it.text, "state": it.state, "origin": it.origin})
	}
	return map[string]any{"status": effective, "status_hidden": ws.todoHidden, "items": rows}
}

// todoNormalizeText trims the text and rejects empty and oversized ones the
// way the Mac's storage path does.
func todoNormalizeText(raw string) (string, bool) {
	text := strings.TrimSpace(raw)
	if text == "" || len([]rune(text)) > todoMaxTextLength {
		return "", false
	}
	return text, true
}

// --- The workspace.todo.* / workspace.status.* verbs ---

func (d *Demo) workspaceTodo(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
		ID          string `json:"id"`
		Index       *int   `json:"index"`
		Text        string `json:"text"`
		State       string `json:"state"`
		Origin      string `json:"origin"`
		ToIndex     *int   `json:"to_index"`
		Status      string `json:"status"`
	}
	_ = json.Unmarshal(req.Params, &p)
	verb := strings.TrimPrefix(req.Method, "workspace.")
	d.mu.Lock()
	ws := d.workspaceByID(p.WorkspaceID)
	if ws == nil {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Workspace not found")
		return
	}
	switch verb {
	case "todo.list":
		d.mu.Unlock()
		reply(true, d.todoListPayload(ws), "", "")
	case "todo.add":
		text, ok := todoNormalizeText(p.Text)
		if !ok {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "text must not be empty")
			return
		}
		state := "pending"
		if p.State != "" {
			if !containsString(todoItemStates, p.State) {
				d.mu.Unlock()
				reply(false, nil, "invalid_params", "state must be one of: pending, in_progress, completed")
				return
			}
			state = p.State
		}
		if len(ws.todoItems()) >= todoMaxItems {
			d.mu.Unlock()
			reply(false, nil, "invalid_state", "Checklist is full")
			return
		}
		origin := "user"
		if containsString([]string{"user", "agent"}, p.Origin) {
			origin = p.Origin
		}
		d.todoSeq++
		item := demoTodoItem{id: fmt.Sprintf("td-%d", d.todoSeq), text: text, state: state, origin: origin}
		ws.todoItemsField = append(ws.todoItems(), item)
		d.mu.Unlock()
		reply(true, d.todoMutationPayload(ws, &item, 0), "", "")
		d.EmitEvent("workspace.moved", map[string]string{"workspace_id": ws.id})
	case "todo.set_state":
		idx, ok := d.todoIndex(ws, p.ID, p.Index)
		if !ok {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "Missing id or index")
			return
		}
		if !containsString(todoItemStates, p.State) {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "state must be one of: pending, in_progress, completed")
			return
		}
		items := ws.todoItems()
		if idx < 0 || idx >= len(items) {
			d.mu.Unlock()
			reply(false, nil, "not_found", "Checklist item not found")
			return
		}
		items[idx].state = p.State
		touched := items[idx]
		d.mu.Unlock()
		reply(true, d.todoMutationPayload(ws, &touched, 0), "", "")
		d.EmitEvent("workspace.moved", map[string]string{"workspace_id": ws.id})
	case "todo.edit":
		idx, ok := d.todoIndex(ws, p.ID, p.Index)
		if !ok {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "Missing id or index")
			return
		}
		text, good := todoNormalizeText(p.Text)
		if !good {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "text must not be empty")
			return
		}
		items := ws.todoItems()
		if idx < 0 || idx >= len(items) {
			d.mu.Unlock()
			reply(false, nil, "not_found", "Checklist item not found")
			return
		}
		items[idx].text = text
		touched := items[idx]
		d.mu.Unlock()
		reply(true, d.todoMutationPayload(ws, &touched, 0), "", "")
		d.EmitEvent("workspace.moved", map[string]string{"workspace_id": ws.id})
	case "todo.remove":
		idx, ok := d.todoIndex(ws, p.ID, p.Index)
		if !ok {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "Missing id or index")
			return
		}
		items := ws.todoItems()
		if idx < 0 || idx >= len(items) {
			d.mu.Unlock()
			reply(false, nil, "not_found", "Checklist item not found")
			return
		}
		touched := items[idx]
		ws.todoItemsField = append(items[:idx:idx], items[idx+1:]...)
		d.mu.Unlock()
		reply(true, d.todoMutationPayload(ws, &touched, 1), "", "")
		d.EmitEvent("workspace.moved", map[string]string{"workspace_id": ws.id})
	case "todo.move":
		idx, ok := d.todoIndex(ws, p.ID, p.Index)
		if !ok || p.ToIndex == nil {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "Missing id or index")
			return
		}
		items := ws.todoItems()
		if idx < 0 || idx >= len(items) {
			d.mu.Unlock()
			reply(false, nil, "not_found", "Checklist item not found")
			return
		}
		moved := items[idx]
		// A move stays within its completion partition, as the Mac's storage path enforces.
		lo, hi := 0, len(items)-1
		if moved.state == "completed" {
			lo = d.todoFirstCompleted(items)
		} else {
			hi = d.todoFirstCompleted(items) - 1
		}
		to := *p.ToIndex
		if to < lo {
			to = lo
		}
		if to > hi {
			to = hi
		}
		if to != idx {
			without := append(append([]demoTodoItem{}, items[:idx]...), items[idx+1:]...)
			after := append([]demoTodoItem{}, without[to:]...)
			items = append(append([]demoTodoItem{}, without[:to]...), append([]demoTodoItem{moved}, after...)...)
			ws.todoItemsField = items
		}
		d.mu.Unlock()
		reply(true, d.todoMutationPayload(ws, &moved, 0), "", "")
		d.EmitEvent("workspace.moved", map[string]string{"workspace_id": ws.id})
	case "todo.clear":
		removed := len(ws.todoItems())
		ws.todoItemsField = []demoTodoItem{}
		d.mu.Unlock()
		reply(true, d.todoMutationPayload(ws, nil, removed), "", "")
		d.EmitEvent("workspace.moved", map[string]string{"workspace_id": ws.id})
	case "status.get":
		d.mu.Unlock()
		reply(true, d.todoStatusPayload(ws), "", "")
	case "status.set":
		raw := strings.ToLower(strings.TrimSpace(p.Status))
		if raw == "" {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "Missing or invalid status")
			return
		}
		if raw == "auto" {
			ws.todoOverride = ""
			d.mu.Unlock()
			reply(true, d.todoStatusPayload(ws), "", "")
			return
		}
		if !containsString(todoStatusLanes, raw) {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "status must be one of: todo, working, needs-attention, review, done, auto")
			return
		}
		ws.todoOverride = raw
		ws.todoOverrideAt = time.Now()
		d.mu.Unlock()
		reply(true, d.todoStatusPayload(ws), "", "")
	case "status.cycle":
		order := append([]string{"todo"}, todoStatusLanes[1:]...)
		effective, _ := d.todoStatusEffective(ws)
		next := order[0]
		for i, lane := range order {
			if lane == effective {
				next = order[(i+1)%len(order)]
				break
			}
		}
		ws.todoOverride = next
		ws.todoOverrideAt = time.Now()
		d.mu.Unlock()
		reply(true, d.todoStatusPayload(ws), "", "")
	default:
		d.mu.Unlock()
		reply(false, nil, "method_not_found", "unknown method "+req.Method)
	}
}

// todoIndex resolves the item selector: by id when given, else by index; ok
// is false when neither is present.
func (d *Demo) todoIndex(ws *demoWorkspace, id string, index *int) (int, bool) {
	if index != nil {
		return *index, true
	}
	if id == "" {
		return -1, false
	}
	for i, it := range ws.todoItems() {
		if it.id == id {
			return i, true
		}
	}
	return -1, true
}

// todoFirstCompleted is where the completed partition starts.
func (d *Demo) todoFirstCompleted(items []demoTodoItem) int {
	for i, it := range items {
		if it.state == "completed" {
			return i
		}
	}
	return len(items)
}

// --- notification.list / mark_read / dismiss ---

func (d *Demo) notificationList(_ Request, reply ReplyFunc) {
	d.mu.Lock()
	rows := make([]any, 0, len(d.notifications))
	for _, n := range d.notifications {
		rows = append(rows, d.notificationPayload(n, true))
	}
	d.mu.Unlock()
	reply(true, map[string]any{"notifications": rows}, "", "")
}

func (d *Demo) notificationPayload(n demoNotification, withReadState bool) map[string]any {
	out := map[string]any{
		"id": n.id, "workspace_id": n.workspace, "workspace_ref": d.workspaceRefOf(n.workspace),
		"surface_id": nil, "surface_ref": nil,
		"title": n.title, "subtitle": n.subtitle, "body": n.body,
		"created_at": n.createdAt.UTC().Format(time.RFC3339Nano), "tab_title": nil,
	}
	if n.surface != "" {
		out["surface_id"] = n.surface
		out["surface_ref"] = nil
	}
	if n.tabTitle != "" {
		out["tab_title"] = n.tabTitle
	}
	if withReadState {
		out["is_read"] = n.read
	}
	return out
}

// workspaceRefOf is the kind:N ref of a workspace, or nil.
func (d *Demo) workspaceRefOf(id string) any {
	if ws := d.workspaceByID(id); ws != nil {
		return fmt.Sprintf("workspace:%d", ws.ref)
	}
	return nil
}

func (d *Demo) notificationMarkRead(req Request, reply ReplyFunc) {
	var p struct {
		ID          string `json:"id"`
		WorkspaceID string `json:"workspace_id"`
		TabID       string `json:"tab_id"`
		SurfaceID   string `json:"surface_id"`
		All         *bool  `json:"all"`
	}
	_ = json.Unmarshal(req.Params, &p)
	selectors := 0
	if p.ID != "" {
		selectors++
	}
	if p.WorkspaceID != "" || p.TabID != "" {
		selectors++
	}
	if p.All != nil && *p.All {
		selectors++
	}
	if selectors != 1 {
		reply(false, nil, "invalid_params", "Select exactly one of id, workspace_id or all")
		return
	}
	d.mu.Lock()
	marked := 0
	result := map[string]any{}
	switch {
	case p.ID != "":
		found := false
		for i := range d.notifications {
			if d.notifications[i].id == p.ID {
				d.notifications[i].read = true
				marked++
				found = true
				break
			}
		}
		if !found {
			d.mu.Unlock()
			reply(false, nil, "not_found", "Notification not found")
			return
		}
		result["id"] = p.ID
	case p.WorkspaceID != "" || p.TabID != "":
		id := p.WorkspaceID
		if id == "" {
			id = p.TabID
		}
		for i := range d.notifications {
			if d.notifications[i].workspace == id && !d.notifications[i].read {
				d.notifications[i].read = true
				marked++
			}
		}
		result["workspace_id"] = id
		result["workspace_ref"] = d.workspaceRefOf(id)
	default:
		for i := range d.notifications {
			if !d.notifications[i].read {
				d.notifications[i].read = true
				marked++
			}
		}
		result["all"] = true
	}
	d.mu.Unlock()
	result["marked_read"] = marked
	reply(true, result, "", "")
}

func (d *Demo) notificationDismiss(req Request, reply ReplyFunc) {
	var p struct {
		ID      string `json:"id"`
		AllRead *bool  `json:"all_read"`
	}
	_ = json.Unmarshal(req.Params, &p)
	if (p.ID != "") == (p.AllRead != nil && *p.AllRead) {
		reply(false, nil, "invalid_params", "Select exactly one of id or all_read")
		return
	}
	d.mu.Lock()
	if p.AllRead != nil && *p.AllRead {
		kept := make([]demoNotification, 0, len(d.notifications))
		dismissed := 0
		for _, n := range d.notifications {
			if n.read {
				dismissed++
				continue
			}
			kept = append(kept, n)
		}
		d.notifications = kept
		d.mu.Unlock()
		reply(true, map[string]any{"dismissed": dismissed, "all_read": true}, "", "")
		return
	}
	at := -1
	for i := range d.notifications {
		if d.notifications[i].id == p.ID {
			at = i
			break
		}
	}
	if at < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Notification not found")
		return
	}
	payload := d.notificationPayload(d.notifications[at], true)
	d.notifications = append(d.notifications[:at:at], d.notifications[at+1:]...)
	d.mu.Unlock()
	payload["dismissed"] = 1
	reply(true, payload, "", "")
}

// seedTodoAndNotifications fills the demo's todo checklist and notification
// tray with rows the clients can act on.
func (d *Demo) seedTodoAndNotifications() {
	d.mu.Lock()
	defer d.mu.Unlock()
	if ws := d.workspaceByID("ws-api"); ws != nil {
		// The Mac's checklist keeps completed items at the end; the seed follows.
		ws.todoItemsField = []demoTodoItem{
			{id: "td-1", text: "给网关加重连退避的上限", state: "in_progress", origin: "agent"},
			{id: "td-2", text: "把 153 列终端的字号适配跑一遍", state: "pending", origin: "user"},
			{id: "td-3", text: "修掉 replay 的字节预算截断", state: "completed", origin: "agent"},
		}
		d.todoSeq = len(ws.todoItemsField)
	}
	now := time.Now()
	d.notifications = []demoNotification{
		{id: "notif-1", workspace: "ws-api", surface: "", title: "Claude Code", subtitle: "",
			body: "npm run build 通过了，等我确认下一步", tabTitle: "", createdAt: now.Add(-2 * time.Minute), read: false},
		{id: "notif-2", workspace: "ws-harmony", surface: "", title: "Claude Code", subtitle: "需要你的输入",
			body: "把导航结构定下来：单列还是分组", tabTitle: "", createdAt: now.Add(-40 * time.Minute), read: false},
		{id: "notif-3", workspace: "ws-docs", surface: "", title: "npm test", subtitle: "",
			body: "1 个用例失败：docs 渲染的快照过期", tabTitle: "", createdAt: now.Add(-5 * time.Hour), read: false},
		{id: "notif-4", workspace: "ws-wide", surface: "", title: "zsh", subtitle: "",
			body: "网关重构完成", tabTitle: "", createdAt: now.Add(-26 * time.Hour), read: true},
	}
}
