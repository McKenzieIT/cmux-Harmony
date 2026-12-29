package cmuxtest

import (
	"encoding/json"
	"fmt"
	"strings"
	"sync"
	"time"
)

// demoStyle is one entry of the render grid's style table.
type demoStyle struct {
	id    int
	extra map[string]any
}

var demoStyles = []demoStyle{
	{id: 0},
	{id: 1, extra: map[string]any{"foreground": "#7EE787", "bold": true}},            // prompt, pass
	{id: 2, extra: map[string]any{"foreground": "#8B949E", "faint": true}},           // dim
	{id: 3, extra: map[string]any{"foreground": "#F2C14E"}},                          // warning
	{id: 4, extra: map[string]any{"foreground": "#79C0FF", "bold": true}},            // heading
	{id: 5, extra: map[string]any{"foreground": "#FFFFFF", "background": "#1F6FEB"}}, // status bar
	{id: 6, extra: map[string]any{"foreground": "#FF7B72"}},                          // error
	{id: 7, extra: map[string]any{"foreground": "#79C0FF"}},                          // path
	{id: 8, extra: map[string]any{"bold": true}},
	{id: 9, extra: map[string]any{"underline": true}},
	{id: 10, extra: map[string]any{"inverse": true}},
}

type demoSpan struct {
	text  string
	style int
}

type demoLine []demoSpan

type demoTerminal struct {
	surfaceID string
	title     string
	heading   string
	body      []demoLine
	// typed is the text after the prompt; history holds lines produced by input.
	typed   string
	history []demoLine
	// choice is a pending multiple-choice prompt, moved with the arrow keys;
	// choiceAgain is when an answered prompt comes back.
	choice      *demoChoice
	choiceAgain time.Time
	// cursor is the insertion point inside typed, counted in runes.
	cursor int
	// reported is the last size report from a client and when it arrived.
	reported   viewport
	reportedAt time.Time
	// captures counts grids sent, like a real cmux's render_revision: it moves
	// on every fetch, idle or not.
	captures int64
	// workspaceID is echoed in replay answers, as the real cmux does.
	workspaceID string
}

type demoChoice struct {
	question  string
	options   []string
	selected  int
	cancelled bool
}

type demoWorkspace struct {
	id         string
	title      string
	directory  string
	preview    string
	unread     int
	pinned     bool
	lastActive time.Time
	terminals  []*demoTerminal
	/** Group id, "" when the workspace is ungrouped. */
	group string
	/** Index into terminals of the one the Mac has focused. */
	focused int
}

type demoFeedItem map[string]any

// The demo's groups, as mobile.workspace.list reports them beside the workspaces.
var demoGroups = []map[string]any{
	{"id": "grp-work", "name": "工作", "is_collapsed": false, "member_workspace_ids": []string{"ws-api", "ws-docs"}, "is_pinned": false, "is_empty": false},
}

// Demo is a fake cmux with realistic data: workspaces, terminal grids that
// change every second and pending approvals. It backs manual testing of the
// clients; NewDemo wires it up.
type Demo struct {
	*Fake

	mu         sync.Mutex
	workspaces []*demoWorkspace
	terminals  map[string]*demoTerminal
	feed       []demoFeedItem
	selected   string
	created    int
}

const demoColumns = 100
const demoRows = 30

// NewDemo starts the demo fake on a loopback port.
func NewDemo() *Demo {
	d := &Demo{
		Fake:      New(),
		terminals: map[string]*demoTerminal{},
		selected:  "ws-api",
	}
	now := time.Now()
	apiTerm := &demoTerminal{surfaceID: "surf-api", title: "zsh", heading: "api-server", body: zshBody(), workspaceID: "ws-api"}
	docsTerm := &demoTerminal{surfaceID: "surf-docs", title: "zsh", heading: "docs-site", body: docsBody(), choice: docsChoice(), workspaceID: "ws-docs"}
	dbTerm := &demoTerminal{surfaceID: "surf-db", title: "psql", heading: "迁移", body: dbBody(), workspaceID: "ws-db"}
	shTerm := &demoTerminal{surfaceID: "surf-db-sh", title: "zsh", heading: "数据迁移", body: zshBody(), workspaceID: "ws-db"}
	for _, t := range []*demoTerminal{apiTerm, docsTerm, dbTerm, shTerm} {
		d.terminals[t.surfaceID] = t
	}
	d.workspaces = []*demoWorkspace{
		{id: "ws-api", title: "api-server", directory: "~/work/api-server", preview: "✔ 15 passed, 1 failed", lastActive: now.Add(-20 * time.Second), pinned: true, terminals: []*demoTerminal{apiTerm}, group: "grp-work"},
		{id: "ws-docs", title: "docs-site", directory: "~/work/docs-site", preview: "Waiting for approval: npm run build", unread: 3, lastActive: now.Add(-5 * time.Second), terminals: []*demoTerminal{docsTerm}, group: "grp-work"},
		// A quiet workspace: no preview yet, and the Mac has its second terminal focused.
		{id: "ws-db", title: "数据迁移", directory: "~/work/migration", lastActive: now.Add(-3 * time.Hour), terminals: []*demoTerminal{dbTerm, shTerm}, focused: 1},
	}
	d.feed = []demoFeedItem{
		{
			"id": "feed-1", "kind": "permissionRequest", "status": "pending", "title": "Bash 命令需要批准",
			"request_id": "req-1", "tool_name": "Bash", "tool_input": "rm -rf ./build && npm run build",
			"workspace_id": "ws-api", "surface_id": "surf-api", "workspace_title": "api-server", "surface_title": "zsh",
			"created_at": now.Add(-2 * time.Minute).Format(time.RFC3339),
		},
		{
			"id": "feed-2", "kind": "question", "status": "pending", "title": "要启用哪些 lint 工具？",
			"request_id": "req-2", "workspace_id": "ws-docs", "surface_id": "surf-docs",
			"workspace_title": "docs-site", "surface_title": "zsh",
			"question_prompt": "选择所有适用的选项。", "question_multi_select": true,
			"questions": []any{map[string]any{
				"id": "q1", "multi_select": true, "header": "Lint", "prompt": "选择所有适用的选项。",
				"options": []any{
					map[string]any{"id": "eslint", "label": "ESLint", "description": "TypeScript 静态检查"},
					map[string]any{"id": "prettier", "label": "Prettier", "description": "代码格式化"},
					map[string]any{"id": "stylelint", "label": "Stylelint", "description": "CSS 检查"},
				},
			}},
			"created_at": now.Add(-40 * time.Second).Format(time.RFC3339),
		},
		{
			"id": "feed-3", "kind": "exitPlan", "status": "pending", "title": "计划已完成，准备开始",
			"request_id": "req-3", "workspace_id": "ws-db", "surface_id": "surf-db", "workspace_title": "数据迁移", "surface_title": "psql",
			"plan_summary": "1. 导出旧表  2. 转换编码  3. 导入新表并校验行数", "default_mode": "autoAccept",
			"created_at": now.Add(-10 * time.Second).Format(time.RFC3339),
		},
	}
	// The local socket's mobile.host.status, in the shape a real cmux sends:
	// no app version (only the official channel has one), and the live count.
	d.On("mobile.host.status", func(_ Request, reply ReplyFunc) { reply(true, d.hostStatus(), "", "") })
	d.On("mobile.workspace.list", func(_ Request, reply ReplyFunc) { reply(true, d.workspaceList(), "", "") })
	d.On("mobile.terminal.replay", d.replay)
	d.On("mobile.terminal.input", d.input)
	d.On("mobile.terminal.paste", d.paste)
	d.On("workspace.select", d.selectWorkspace)
	d.On("workspace.create", d.createWorkspace)
	d.On("workspace.close", d.closeWorkspace)
	d.On("workspace.rename", d.renameWorkspace)
	d.On("workspace.action", d.workspaceAction)
	d.On("feed.list", func(_ Request, reply ReplyFunc) { reply(true, d.feedList(), "", "") })
	d.On("feed.permission.reply", func(req Request, reply ReplyFunc) { d.resolve(req, reply) })
	d.On("feed.question.reply", func(req Request, reply ReplyFunc) { d.resolve(req, reply) })
	d.On("feed.exit_plan.reply", func(req Request, reply ReplyFunc) { d.resolve(req, reply) })
	return d
}

func zshBody() []demoLine {
	return []demoLine{
		{},
		{{"> cmux-harmony-gateway@0.1.0 test", 8}},
		{{"> node --test", 8}},
		{},
		{{"✔ charWidth tables are sorted and widths follow wcwidth rules ", 1}, {"(0.287ms)", 2}},
		{{"✔ layoutSpan keeps combining marks and joined sequences together ", 1}, {"(0.3ms)", 2}},
		{{"✔ GridModel applies full frames and detects unchanged ones ", 1}, {"(0.571ms)", 2}},
		{{"✔ PeriodicPoller kick runs at once ", 1}, {"(62ms)", 2}},
		{{"⚠ PeriodicPoller runs on schedule, kicks and stops is slow ", 3}, {"(171ms)", 2}},
		{{"✖ decodeFeedList keeps only actionable items", 6}},
		{{"  expected 2, got 3", 2}},
		{},
		{{"文件", 4}, {"        ", 0}, {"tests", 7}, {"      ", 0}, {"pass", 7}, {"      ", 0}, {"fail", 7}},
		{{"proto.js        16          15          1", 0}},
		{},
		{{"中文输出测试：终端网格渲染正常，标点「，。」和全角字符ＡＢＣ。", 0}},
		{{"🚀 构建完成 — 用时 1.2 秒 👨‍👩‍👧‍👦 ✓ ⚠ ✖", 0}},
		{{"https://github.com/McKenzieIT/cmux-Harmony", 9}},
		{{" NORMAL ", 10}, {" ", 0}, {"app.js", 8}, {"   ", 0}, {"utf-8", 2}, {"   ", 0}, {"100% ", 2}, {"☰", 0}},
		{},
	}
}

func docsBody() []demoLine {
	return []demoLine{
		{},
		{{"> vite build", 8}},
		{{"vite v5.4.2 building for production…", 2}},
		{{"✓ 42 modules transformed.", 1}},
		{},
		{{"dist/index.html  ", 0}, {"1.84 kB", 2}, {" │ gzip:  0.64 kB", 2}},
		{{"dist/app.js     ", 0}, {"84.21 kB", 2}, {" │ gzip: 27.93 kB", 2}},
		{},
		{{"Claude Code wants to run:", 0}},
		{{"npm run deploy -- --prod", 8}},
		{},
	}
}

// docsChoice is the approval prompt shown in the docs-site terminal.
func docsChoice() *demoChoice {
	return &demoChoice{
		question: "Do you want to proceed?",
		options:  []string{"Yes", "Yes, and don't ask again for this session", "No (esc)"},
	}
}

// choiceReturns is how long the demo waits before asking again, so the
// prompt can be tried more than once.
const choiceReturns = 6 * time.Second

func dbBody() []demoLine {
	return []demoLine{
		{},
		{{"migration=# SELECT status, count(*) FROM legacy.users GROUP BY status ORDER BY 1;", 8}},
		{},
		{{"   status    ", 4}, {"│", 0}, {" count ", 4}},
		{{"─────────────┼────────", 0}},
		{{"   active    │  42117", 0}},
		{{"   pending   │    318", 0}},
		{{"   banned    │     27", 0}},
		{{"(3 rows)", 2}},
		{},
		{{"Time: 1841.552 ms", 2}},
		{},
		{{"migration=# ", 1}},
	}
}

func (d *Demo) hostStatus() map[string]any {
	d.mu.Lock()
	count := len(d.workspaces)
	d.mu.Unlock()
	return map[string]any{
		"host_service":      map[string]any{"routes": []any{}, "port": nil, "is_running": false, "active_connection_count": 0, "configured_port": 58465, "last_error": nil, "pending_port_change": false, "uses_ephemeral_fallback": false},
		"mac_display_name":  "McKenzie 的 Mac",
		"mac_device_id":     "0B7F3C2A-5D1E-4C8B-9A6F-2E3D4C5B6A78",
		"capabilities":      []string{"terminal.replay.v1", "terminal.render_grid.v1", "terminal.render_grid.screen_anchor.v1", "terminal.shared_sizing.v1", "feed.v1", "events.v1", "workspace.actions.v1", "workspace.metadata.v1", "workspace.close.v1", "workspace.groups.v1", "workspace.read_state.v1"},
		"workspace_count":   count,
		"terminal_fidelity": "render_grid",
	}
}

// workspaceList answers mobile.workspace.list the way the local socket does
// (checked against a real cmux, v0.65.2.2): a terminal's id is "id", the
// surfaces list calls it "surface_id", groups travel beside the workspaces,
// and there is no host_status.
func (d *Demo) workspaceList() map[string]any {
	d.mu.Lock()
	defer d.mu.Unlock()
	list := make([]any, 0, len(d.workspaces))
	for _, ws := range d.workspaces {
		terms := make([]any, 0, len(ws.terminals))
		surfaces := make([]any, 0, len(ws.terminals))
		for i, t := range ws.terminals {
			focused := i == ws.focused
			terms = append(terms, map[string]any{
				"id": t.surfaceID, "title": t.title, "current_directory": ws.directory,
				"is_ready": true, "is_focused": focused, "agent_source": nil, "agent_state": nil,
			})
			surfaces = append(surfaces, map[string]any{
				"surface_id": t.surfaceID, "kind": "terminal", "title": t.title, "is_focused": focused, "file_path": nil,
			})
		}
		var preview any
		if ws.preview != "" {
			preview = ws.preview
		}
		var group any
		if ws.group != "" {
			group = ws.group
		}
		list = append(list, map[string]any{
			"id": ws.id, "window_id": "win-1", "title": ws.title,
			"description": nil, "description_truncated": false, "custom_color": nil,
			"current_directory": ws.directory, "is_selected": ws.id == d.selected, "is_pinned": ws.pinned,
			"group_id": group, "preview": preview, "preview_at": nil,
			"last_activity_at": float64(ws.lastActive.UnixNano()) / 1e9,
			"has_unread":       ws.unread > 0, "unread_count": ws.unread,
			"terminals": terms, "surfaces": surfaces, "simulators": []any{},
		})
	}
	return map[string]any{"workspaces": list, "groups": demoGroups}
}

func (d *Demo) feedList() map[string]any {
	d.mu.Lock()
	defer d.mu.Unlock()
	items := make([]any, 0, len(d.feed))
	for _, it := range d.feed {
		items = append(items, it)
	}
	return map[string]any{"items": items}
}

func (d *Demo) resolve(req Request, reply ReplyFunc) {
	var p struct {
		RequestID string `json:"request_id"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	kept := d.feed[:0]
	found := false
	for _, it := range d.feed {
		if it["request_id"] == p.RequestID {
			found = true
			continue
		}
		kept = append(kept, it)
	}
	d.feed = kept
	d.mu.Unlock()
	if !found {
		reply(false, nil, "not_found", "no such pending request")
		return
	}
	reply(true, map[string]bool{"delivered": true}, "", "")
	d.EmitEvent("feed.item.resolved", map[string]string{"request_id": p.RequestID})
}

func (d *Demo) selectWorkspace(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	d.selected = p.WorkspaceID
	for _, ws := range d.workspaces {
		if ws.id == p.WorkspaceID {
			ws.lastActive = time.Now()
			ws.unread = 0
		}
	}
	d.mu.Unlock()
	reply(true, map[string]bool{"selected": true}, "", "")
}

// createWorkspace handles workspace.create: params title, working_directory
// (or cwd) and focus, as in cmux v0.65.2.2. The new workspace gets one zsh
// terminal; with focus it is also selected, the way cmux would focus it.
func (d *Demo) createWorkspace(req Request, reply ReplyFunc) {
	var p struct {
		Title            string `json:"title"`
		WorkingDirectory string `json:"working_directory"`
		Cwd              string `json:"cwd"`
		Focus            bool   `json:"focus"`
	}
	_ = json.Unmarshal(req.Params, &p)
	directory := p.WorkingDirectory
	if directory == "" {
		directory = p.Cwd
	}
	d.mu.Lock()
	d.created++
	id := fmt.Sprintf("ws-created-%d", d.created)
	term := &demoTerminal{
		surfaceID: fmt.Sprintf("surf-created-%d", d.created), workspaceID: id,
		title: "zsh", heading: p.Title, body: zshBody(),
	}
	d.terminals[term.surfaceID] = term
	ws := &demoWorkspace{
		id: id, title: p.Title, directory: directory,
		lastActive: time.Now(),
		terminals:  []*demoTerminal{term},
	}
	d.workspaces = append(d.workspaces, ws)
	if p.Focus {
		d.selected = id
	}
	d.mu.Unlock()
	reply(true, map[string]any{"workspace_id": id, "title": p.Title}, "", "")
	d.EmitEvent("workspace.created", map[string]string{"workspace_id": id})
}

// closeWorkspace handles workspace.close: the workspace and its terminals are
// gone from the list afterwards.
func (d *Demo) closeWorkspace(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	kept := d.workspaces[:0]
	found := false
	for _, ws := range d.workspaces {
		if ws.id == p.WorkspaceID {
			found = true
			for _, t := range ws.terminals {
				delete(d.terminals, t.surfaceID)
			}
			continue
		}
		kept = append(kept, ws)
	}
	d.workspaces = kept
	if d.selected == p.WorkspaceID {
		d.selected = ""
		if len(d.workspaces) > 0 {
			d.selected = d.workspaces[0].id
		}
	}
	d.mu.Unlock()
	if !found {
		reply(false, nil, "not_found", "no such workspace")
		return
	}
	reply(true, map[string]bool{"closed": true}, "", "")
	d.EmitEvent("workspace.closed", map[string]string{"workspace_id": p.WorkspaceID})
}

// renameWorkspace handles workspace.rename.
func (d *Demo) renameWorkspace(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
		Title       string `json:"title"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	var target *demoWorkspace
	for _, ws := range d.workspaces {
		if ws.id == p.WorkspaceID {
			target = ws
		}
	}
	if target == nil {
		d.mu.Unlock()
		reply(false, nil, "not_found", "no such workspace")
		return
	}
	target.title = p.Title
	d.mu.Unlock()
	reply(true, map[string]any{"workspace_id": p.WorkspaceID, "title": p.Title}, "", "")
	d.EmitEvent("workspace.renamed", map[string]string{"workspace_id": p.WorkspaceID, "title": p.Title})
}

// workspaceAction handles workspace.action with the actions the clients use.
func (d *Demo) workspaceAction(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
		Action      string `json:"action"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	var target *demoWorkspace
	for _, ws := range d.workspaces {
		if ws.id == p.WorkspaceID {
			target = ws
		}
	}
	if target == nil {
		d.mu.Unlock()
		reply(false, nil, "not_found", "no such workspace")
		return
	}
	switch p.Action {
	case "pin":
		target.pinned = true
	case "unpin":
		target.pinned = false
	case "mark_read":
		target.unread = 0
	default:
		d.mu.Unlock()
		reply(false, nil, "unknown_action", fmt.Sprintf("action %q is not supported", p.Action))
		return
	}
	d.mu.Unlock()
	reply(true, map[string]any{"workspace_id": p.WorkspaceID, "action": p.Action}, "", "")
	d.EmitEvent("workspace.action", map[string]string{"workspace_id": p.WorkspaceID, "action": p.Action})
}

func (d *Demo) terminal(req Request) *demoTerminal {
	var p struct {
		SurfaceID string `json:"surface_id"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.terminals[p.SurfaceID]
}

// viewport is the size report a client attaches to replay, the way the real
// cmux takes part in "shared sizing": while a client reports a smaller grid,
// the terminal is laid out at that size and text reflows to fit it.
type viewport struct {
	ClientID string `json:"client_id"`
	Columns  int    `json:"viewport_columns"`
	Rows     int    `json:"viewport_rows"`
}

// clamp applies cmux's limits on reported sizes (20-300 columns, 5-120 rows).
func (v viewport) clamp() viewport {
	v.Columns = min(max(v.Columns, 20), 300)
	v.Rows = min(max(v.Rows, 5), 120)
	return v
}

func (t *demoTerminal) grid(now time.Time, cols, rows int) []any {
	spans := make([]any, 0, 96)
	put := func(row int, line demoLine) {
		if row < 0 || row >= rows {
			return
		}
		// Clip the line to the grid width, as a terminal does.
		col := 0
		for _, s := range line {
			if s.text == "" {
				continue
			}
			width := demoWidth(s.text)
			if col >= cols {
				break
			}
			if col+width > cols {
				s.text = demoTruncate(s.text, cols-col)
			}
			spans = append(spans, map[string]any{"row": row, "column": col, "style_id": s.style, "text": s.text})
			col += width
		}
	}
	prompt := t.prompt()
	row := 0
	put(row, append(append(demoLine{}, prompt...), demoLine{{"npm test", 0}}...))
	row++
	for _, line := range t.body {
		if row >= rows-4 {
			break
		}
		put(row, line)
		row++
	}
	if t.choice != nil {
		// A pending multiple-choice prompt; the highlighted option moves
		// with the arrow keys and Enter confirms it.
		if row < rows-4 {
			put(row, demoLine{{t.choice.question, 3}})
			row++
		}
		for i, opt := range t.choice.options {
			if row >= rows-4 {
				break
			}
			marker, style := "  ", 0
			if i == t.choice.selected {
				marker, style = "❯ ", 4
			}
			put(row, demoLine{{marker, style}, {fmt.Sprintf("%d. %s", i+1, opt), style}})
			row++
		}
	}
	for _, line := range t.history {
		if row >= rows-4 {
			break
		}
		put(row, line)
		row++
	}
	put(rows-3, demoLine{{fmt.Sprintf("⏱ %s   rev %d", now.Format("15:04:05"), 1000+now.Unix()), 2}})
	put(rows-2, append(append(demoLine{}, prompt...), demoLine{{t.typed, 0}}...))
	put(rows-1, demoLine{{fmt.Sprintf(" %s ", t.heading), 5}, {fmt.Sprintf("  %d cols × %d rows ", cols, rows), 5}})
	return spans
}

// demoTruncate shortens text to at most cols cells, keeping whole characters.
func demoTruncate(text string, cols int) string {
	if cols <= 0 {
		return ""
	}
	var b strings.Builder
	width := 0
	for _, r := range text {
		w := 2
		if r < 0x1100 {
			w = 1
		}
		if width+w > cols {
			break
		}
		b.WriteRune(r)
		width += w
	}
	return b.String()
}

// reportTTL is how long a size report stays in effect after the client stops
// refreshing it, matching the real cmux.
const reportTTL = 5 * time.Second

func (d *Demo) replay(req Request, reply ReplyFunc) {
	t := d.terminal(req)
	if t == nil {
		reply(false, nil, "not_found", "no such surface")
		return
	}
	now := time.Now()
	var p viewport
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	if t.choice == nil && !t.choiceAgain.IsZero() && now.After(t.choiceAgain) {
		t.choice, t.choiceAgain = docsChoice(), time.Time{}
	}
	cols, rows := demoColumns, demoRows
	if p.ClientID != "" && p.Columns > 0 && p.Rows > 0 {
		t.reported = p.clamp()
		t.reportedAt = now
	}
	if !t.reportedAt.IsZero() && now.Sub(t.reportedAt) <= reportTTL {
		cols, rows = t.reported.Columns, t.reported.Rows
	}
	t.captures++
	revision := t.captures
	spans := t.grid(now, cols, rows)
	d.mu.Unlock()
	// The demo keeps no scrollback, whatever max_scrollback_rows asked for.
	grid := map[string]any{
		"format": "cmux.render-grid.v1", "surface_id": t.surfaceID, "state_seq": 0,
		"render_epoch": "demo-epoch", "render_revision": revision, "columns": cols, "rows": rows,
		"row_space_revision": 1, "terminal_theme_revision": 1,
		"cursor": map[string]any{"row": rows - 2, "column": t.cursorColumn(), "visible": true, "style": "block", "blinking": false},
		"full":   true, "cleared_rows": []int{},
		"styles":    demoStyleTable(),
		"row_spans": spans, "active_screen": "primary",
		"terminal_foreground": "#D4D4D4", "terminal_background": "#1E1E1E",
		"scrollback_rows": 0, "scrollback_spans": []any{}, "anchor": "screen", "scrolled_rows": 0, "history_rows": 0,
	}
	result := map[string]any{
		"surface_id": t.surfaceID, "workspace_id": t.workspaceID, "render_grid": grid, "seq": 0, "columns": cols, "rows": rows,
		"host_elapsed_ms": 1.8,
	}
	// The sizing fields only appear for a client that takes part in shared sizing.
	if p.ClientID != "" {
		result["size_state"] = map[string]any{"stable": true}
		result["self_participant_id"] = "mobile:" + p.ClientID
	}
	reply(true, result, "", "")
}

func (d *Demo) input(req Request, reply ReplyFunc) {
	var p struct {
		SurfaceID string `json:"surface_id"`
		Text      string `json:"text"`
	}
	_ = json.Unmarshal(req.Params, &p)
	t := d.terminal(req)
	if t == nil {
		reply(false, nil, "not_found", "no such surface")
		return
	}
	if p.Text == "\n" {
		p.Text = "\r"
	}
	d.mu.Lock()
	switch {
	case p.Text == "\r":
		if t.choice != nil {
			// Enter confirms the highlighted option, the way a TUI prompt does.
			opt := t.choice.options[t.choice.selected]
			style := 1
			note := "[demo] answered: "
			if t.choice.cancelled {
				style, note = 6, "[demo] cancelled: "
			}
			t.history = append(t.history, demoLine{{note + opt, style}})
			t.choice, t.choiceAgain = nil, time.Now().Add(choiceReturns)
		} else {
			t.history = append(t.history, demoLine{{"[demo] ran: " + t.typed, 3}})
			t.clearLine()
		}
	case p.Text == "\u0003": // ctrl-c abandons the line
		line := append(append(demoLine{}, t.prompt()...), demoSpan{t.typed + "^C", 6})
		t.history = append(t.history, line)
		t.clearLine()
	case p.Text == "\u001b[A": // up
		if t.choice != nil && t.choice.selected > 0 {
			t.choice.selected--
		}
	case p.Text == "\u001b[B": // down
		if t.choice != nil && t.choice.selected < len(t.choice.options)-1 {
			t.choice.selected++
		}
	case p.Text == "\u001b[D": // left
		if t.cursor > 0 {
			t.cursor--
		}
	case p.Text == "\u001b[C": // right
		if t.cursor < len([]rune(t.typed)) {
			t.cursor++
		}
	case p.Text == "\u001b[H", p.Text == "\u0001": // home, ctrl-a
		t.cursor = 0
	case p.Text == "\u001b[F", p.Text == "\u0005": // end, ctrl-e
		t.cursor = len([]rune(t.typed))
	case p.Text == "\u007f": // backspace
		t.deleteAt(t.cursor - 1)
	case p.Text == "\u001b[3~": // delete
		t.deleteAt(t.cursor)
	case p.Text == "\u001b": // esc
		if t.choice != nil {
			t.choice.cancelled = true
			t.choice.selected = len(t.choice.options) - 1
		}
	case strings.HasPrefix(p.Text, "\u001b"), p.Text == "\t", p.Text < " ":
		// Other control sequences have no effect here; they are never echoed.
	default:
		t.insert(p.Text)
	}
	d.mu.Unlock()
	reply(true, map[string]any{"input_ack": map[string]any{"status": 1}}, "", "")
}

func (d *Demo) paste(req Request, reply ReplyFunc) {
	var p struct {
		SurfaceID string `json:"surface_id"`
		Text      string `json:"text"`
		SubmitKey string `json:"submit_key"`
	}
	_ = json.Unmarshal(req.Params, &p)
	t := d.terminal(req)
	if t == nil {
		reply(false, nil, "not_found", "no such surface")
		return
	}
	d.mu.Lock()
	t.insert(p.Text)
	if p.SubmitKey != "none" {
		t.history = append(t.history, demoLine{{"[demo] sent: " + t.typed, 3}})
		t.clearLine()
	}
	d.mu.Unlock()
	reply(true, map[string]bool{"submitted": p.SubmitKey != "none"}, "", "")
}

func demoStyleTable() []map[string]any {
	out := make([]map[string]any, 0, len(demoStyles))
	for _, s := range demoStyles {
		m := map[string]any{"id": s.id}
		for k, v := range s.extra {
			m[k] = v
		}
		out = append(out, m)
	}
	return out
}

// demoWidth counts terminal cells the way the clients do: CJK and emoji take two.
func demoWidth(text string) int {
	w := 0
	for _, r := range text {
		if r >= 0x1100 {
			w += 2
		} else {
			w++
		}
	}
	return w
}

// cursorColumn is where the terminal cursor is drawn on the command line.
func (t *demoTerminal) cursorColumn() int {
	return demoWidth("mcken@studio " + t.heading + " % " + t.beforeCursor())
}

func (t *demoTerminal) beforeCursor() string {
	runes := []rune(t.typed)
	at := t.cursor
	if at < 0 {
		at = 0
	} else if at > len(runes) {
		at = len(runes)
	}
	return string(runes[:at])
}

// prompt is the shell prompt in front of the command line.
func (t *demoTerminal) prompt() demoLine {
	return demoLine{{"mcken@studio ", 1}, {t.heading + " ", 4}, {"% ", 2}}
}

// insert adds text at the cursor, the way a line editor does.
func (t *demoTerminal) insert(text string) {
	runes := []rune(t.typed)
	at := len(runes)
	if t.cursor >= 0 && t.cursor < at {
		at = t.cursor
	}
	inserted := []rune(text)
	out := make([]rune, 0, len(runes)+len(inserted))
	out = append(out, runes[:at]...)
	out = append(out, inserted...)
	out = append(out, runes[at:]...)
	t.typed = string(out)
	t.cursor = at + len(inserted)
}

// deleteAt removes the rune at index, if there is one.
func (t *demoTerminal) deleteAt(index int) {
	runes := []rune(t.typed)
	if index < 0 || index >= len(runes) {
		return
	}
	out := make([]rune, 0, len(runes)-1)
	out = append(out, runes[:index]...)
	out = append(out, runes[index+1:]...)
	t.typed = string(out)
	if t.cursor > index {
		t.cursor--
	}
}

// clearLine empties the command line.
func (t *demoTerminal) clearLine() {
	t.typed, t.cursor = "", 0
}
