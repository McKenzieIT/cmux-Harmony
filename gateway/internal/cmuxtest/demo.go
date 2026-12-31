package cmuxtest

import (
	"encoding/base64"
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
	// columns and rows are the terminal's own size when no client reports one
	// (0 means the demo default). Real Macs had 37, 76, 99 and 153 columns.
	columns, rows int
	// ticking draws a clock line that changes every second, like a busy
	// terminal; without it the screen only moves when something is typed, so
	// the clients' pollers can ease off.
	ticking bool
	// ready tells whether the terminal has a live surface right now, as the
	// real is_ready does; nil means always.
	ready func(now time.Time) bool
	// altScreen is the grid's active_screen: "alternate" while a full-screen
	// app (Claude Code, codex…) owns the terminal, which the clients flag.
	altScreen bool
	// scrollback is how many history rows the terminal has above its screen.
	// A replay that asks for max_scrollback_rows gets the newest of them, as the
	// real cmux does; the alternate screen has none.
	scrollback int
}

// size is the terminal's grid when no client report is in effect.
func (t *demoTerminal) size() (int, int) {
	cols, rows := t.columns, t.rows
	if cols <= 0 {
		cols = demoColumns
	}
	if rows <= 0 {
		rows = demoRows
	}
	return cols, rows
}

func (t *demoTerminal) isReady(now time.Time) bool {
	return t.ready == nil || t.ready(now)
}

// sometimesNotReady makes a terminal lose its live surface for the first
// seconds of every period, the way a workspace being restored does; the real
// cmux then answers a replay with ok and no render_grid.
func sometimesNotReady(period, down time.Duration) func(time.Time) bool {
	return func(now time.Time) bool { return now.UnixNano()%int64(period) >= int64(down) }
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
	/** Surfaces that are not terminals, in the Mac's surfaces[] order. */
	macSurfaces []demoSurface
	/** Group id, "" when the workspace is ungrouped. */
	group string
	/** Index into terminals of the one the Mac has focused. */
	focused int
	// ref is the workspace's number in `kind:N` refs, as the real answers carry.
	ref int
	// The workspace's todo checklist (what a todo surface syncs) and the
	// manual status override; todoItemsField nil means empty.
	todoItemsField []demoTodoItem
	todoOverride   string
	todoOverrideAt time.Time
	// todoHidden is the workspace opting out of the status lane.
	todoHidden bool
}

type demoFeedItem map[string]any

// demoSurface is a workspace surface that is not a terminal (a browser pane,
// a todo list): listed in surfaces[] with its kind, never in terminals[].
type demoSurface struct {
	surfaceID string
	kind      string
	title     string
	// focused is the surface's is_focused, which surface.focus sets.
	focused bool
}

// demoGroup is one group of the demo's sidebar. Its members and is_empty are
// derived from the workspaces when listed, so the two can never disagree.
type demoGroup struct {
	id   string
	name string
	// anchor is the anchor workspace's id; an empty group's anchor is a
	// placeholder equal to the group id, as a real cmux sends.
	anchor string
	// collapsed and pinned are the Mac sidebar's own states.
	collapsed bool
	pinned    bool
	// icon is an SF Symbol name, or nil.
	icon       any
	provenance string // generated | user | unknown
	generated  bool   // anchor_workspace_is_generated
	// color and iconSymbol are what workspace.group.set_color / set_icon set
	// (nil when unset); the mobile list carries the icon, the group list both.
	color      any
	iconSymbol any
	// externalID is what workspace.group.create takes to make a request idempotent.
	externalID string
}

// The demo's groups in sidebar order, shaped like a real Mac's (checked
// against cmux v0.65.2.2, TerminalController+MobileWorkspaceList.swift): a
// pinned group with a generated anchor, a group named after its user anchor
// beside a same-named member in another directory, a collapsed group, and an
// empty one.
var demoGroupSpecs = []demoGroup{
	{id: "grp-work", name: "工作", anchor: "ws-anchor-work", pinned: true, icon: "briefcase", provenance: "generated", generated: true},
	{id: "grp-harmony", name: "cmux-Harmony", anchor: "ws-harmony", icon: "shippingbox", provenance: "user"},
	{id: "grp-lab", name: "实验", anchor: "ws-lab", collapsed: true, icon: "flask", provenance: "generated", generated: true},
	{id: "grp-archive", name: "归档", icon: nil, provenance: "unknown"},
}

// group tells whether a group is pinned in the sidebar. Call with the lock held.
func (d *Demo) groupPinned(id string) bool {
	for i := range d.groups {
		if d.groups[i].id == id {
			return d.groups[i].pinned
		}
	}
	return false
}

// inPinnedTier tells whether a workspace is a pinned top-level row of the
// sidebar: a pinned ungrouped workspace, or a member of a pinned group (a
// member's pin follows its group). Call with the lock held.
func (d *Demo) inPinnedTier(ws *demoWorkspace) bool {
	return ws.group == "" && ws.pinned || ws.group != "" && d.groupPinned(ws.group)
}

// Demo is a fake cmux with realistic data: workspaces, terminal grids that
// change every second and pending approvals. It backs manual testing of the
// clients; NewDemo wires it up.
type Demo struct {
	*Fake

	mu            sync.Mutex
	workspaces    []*demoWorkspace
	groups        []demoGroup
	terminals     map[string]*demoTerminal
	feed          []demoFeedItem
	notifications []demoNotification
	selected      string
	created       int
	nextRef       int
	todoSeq       int
}

const demoColumns = 100
const demoRows = 30

// NewDemo starts the demo fake on a loopback port.
func NewDemo() *Demo {
	d := &Demo{
		Fake:      New(),
		terminals: map[string]*demoTerminal{},
		selected:  "ws-anchor-work",
		// Each demo starts from the spec table; group management then works on its own copy.
		groups: append([]demoGroup(nil), demoGroupSpecs...),
	}
	now := time.Now()
	// The sidebar in order, pinned tier first: a pinned group with a generated
	// anchor, a pinned ungrouped workspace, then the unpinned groups and rows
	// interleaved (11 workspaces, 3 groups with members and an empty one).
	anchorWorkTerm := &demoTerminal{surfaceID: "surf-anchor-work", title: "zsh", heading: "工作", body: zshBody(), workspaceID: "ws-anchor-work"}
	apiTerm := &demoTerminal{surfaceID: "surf-api", title: "zsh", heading: "api-server", body: zshBody(), workspaceID: "ws-api", ticking: true, scrollback: 1200}
	docsTerm := &demoTerminal{surfaceID: "surf-docs", title: "zsh", heading: "docs-site", body: docsBody(), choice: docsChoice(), workspaceID: "ws-docs", ticking: true}
	dbTerm := &demoTerminal{surfaceID: "surf-db", title: "psql", heading: "迁移", body: dbBody(), workspaceID: "ws-db", ticking: true, scrollback: 300}
	shTerm := &demoTerminal{surfaceID: "surf-db-sh", title: "zsh", heading: "数据迁移", body: zshBody(), workspaceID: "ws-db", ticking: true}
	// A wide, CJK-heavy agent transcript at the largest size seen on a real Mac.
	wideTerm := &demoTerminal{surfaceID: "surf-wide", title: "claude", heading: "网关重构", body: wideBody(), workspaceID: "ws-wide", columns: 153, rows: 52, ticking: true, altScreen: true}
	// A quiet terminal whose surface comes and goes: no clock line, so an idle
	// screen really is idle, and for 5 s of every 30 it has nothing to show.
	waitTerm := &demoTerminal{surfaceID: "surf-wait", title: "zsh", heading: "等待恢复", body: zshBody(), workspaceID: "ws-wait", ready: sometimesNotReady(30*time.Second, 5*time.Second)}
	// scratchTerm has just been opened: nothing to look back through.
	scratchTerm := &demoTerminal{surfaceID: "surf-scratch", title: "zsh", heading: "scratch", body: zshBody(), workspaceID: "ws-scratch", scrollback: 0}
	harmonyTerm := &demoTerminal{surfaceID: "surf-harmony", title: "claude", heading: "cmux-Harmony", body: zshBody(), workspaceID: "ws-harmony", altScreen: true}
	harmonyWebTerm := &demoTerminal{surfaceID: "surf-harmony-web", title: "zsh", heading: "cmux-Harmony-web", body: docsBody(), workspaceID: "ws-harmony-web"}
	labTerm := &demoTerminal{surfaceID: "surf-lab", title: "zsh", heading: "实验", body: zshBody(), workspaceID: "ws-lab"}
	// playground is a tall primary-screen terminal (100×48) with a long history: on a
	// phone it scrolls, so reaching its top continues into the history.
	playTerm := &demoTerminal{surfaceID: "surf-play", title: "zsh", heading: "playground", body: zshBody(), workspaceID: "ws-play", ticking: true, scrollback: 9000, columns: 100, rows: 48}
	for _, t := range []*demoTerminal{anchorWorkTerm, apiTerm, docsTerm, dbTerm, shTerm, wideTerm, waitTerm, scratchTerm, harmonyTerm, harmonyWebTerm, labTerm, playTerm} {
		d.terminals[t.surfaceID] = t
	}
	d.workspaces = []*demoWorkspace{
		{id: "ws-anchor-work", title: "工作", directory: "~/work", preview: "3 个 agent 在运行", lastActive: now.Add(-time.Minute), pinned: true, terminals: []*demoTerminal{anchorWorkTerm}, group: "grp-work"},
		// A browser pane and a todo list beside the terminal, as a real Mac lists them under surfaces[].
		{id: "ws-api", title: "api-server", directory: "~/work/api-server", preview: "✔ 15 passed, 1 failed", lastActive: now.Add(-20 * time.Second), terminals: []*demoTerminal{apiTerm}, group: "grp-work",
			macSurfaces: []demoSurface{
				{surfaceID: "surf-api-docs", kind: "browser", title: "localhost:5173/docs"},
				{surfaceID: "surf-api-todo", kind: "todo", title: "待办"},
			}},
		{id: "ws-docs", title: "docs-site", directory: "~/work/docs-site", preview: "Waiting for approval: npm run build", unread: 3, lastActive: now.Add(-5 * time.Second), terminals: []*demoTerminal{docsTerm}, group: "grp-work"},
		{id: "ws-wide", title: "网关重构", directory: "~/work/cmux-Harmony/gateway", preview: "✅ 49 passed, 0 failed · 用时 1.2 秒", lastActive: now.Add(-40 * time.Second), terminals: []*demoTerminal{wideTerm}, group: "grp-work"},
		{id: "ws-scratch", title: "临时", directory: "~/temp", lastActive: now.Add(-2 * time.Hour), pinned: true, terminals: []*demoTerminal{scratchTerm}},
		// Two workspaces called cmux-Harmony in different directories: the clients
		// tell the row apart by showing its directory.
		{id: "ws-harmony", title: "cmux-Harmony", directory: "~/work/cmux-Harmony", preview: "● Claude 正在等待", lastActive: now.Add(-90 * time.Second), terminals: []*demoTerminal{harmonyTerm}, group: "grp-harmony"},
		{id: "ws-harmony-web", title: "cmux-Harmony", directory: "~/forks/cmux-Harmony-web", lastActive: now.Add(-30 * time.Minute), terminals: []*demoTerminal{harmonyWebTerm}, group: "grp-harmony"},
		// A quiet workspace: no preview yet, and the Mac has its second terminal focused.
		{id: "ws-db", title: "数据迁移", directory: "~/work/migration", lastActive: now.Add(-3 * time.Hour), terminals: []*demoTerminal{dbTerm, shTerm}, focused: 1},
		{id: "ws-wait", title: "等待恢复", directory: "~/work/waiting", lastActive: now.Add(-time.Hour), terminals: []*demoTerminal{waitTerm}},
		{id: "ws-lab", title: "实验", directory: "~/experiments", lastActive: now.Add(-10 * time.Minute), terminals: []*demoTerminal{labTerm}, group: "grp-lab"},
		{id: "ws-play", title: "playground", directory: "~/experiments/playground", preview: "待处理：选择 HTTP 客户端库", unread: 2, lastActive: now.Add(-12 * time.Second), terminals: []*demoTerminal{playTerm}, group: "grp-lab"},
	}
	for i, ws := range d.workspaces {
		ws.ref = i + 1
	}
	d.nextRef = len(d.workspaces)
	d.feed = []demoFeedItem{
		// Shapes checked against cmux v0.65.2.2 (research/feed-item-shapes): UUID
		// ids with event_id aliasing them, workstream_id and source always present,
		// tool_input as the tool's input as JSON text, ISO-8601 timestamps in UTC.
		// The oldest two are settled, so the approvals timeline has rows with a
		// conclusion from the start: a resolved row carries decision (the
		// WorkstreamDecision encoding, FeedCoordinator.swift decisionDict) and
		// resolved_at; an expired one resolved_at only.
		{
			"id": "C4D5E6F7-A8B9-4012-B3C4-D5E6F7082930", "event_id": "C4D5E6F7-A8B9-4012-B3C4-D5E6F7082930",
			"workstream_id": "ws-stream-api", "source": "claude", "kind": "permissionRequest", "status": "resolved",
			"title": "Bash 命令需要批准", "request_id": "req-old-1", "tool_name": "Bash",
			"tool_input":   "{\"command\": \"npm test\"}",
			"workspace_id": "ws-api", "surface_id": "surf-api", "workspace_title": "api-server", "surface_title": "zsh",
			"decision":    map[string]any{"kind": "permission", "mode": "always"},
			"created_at":  now.Add(-50 * time.Minute).UTC().Format("2006-01-02T15:04:05.000Z"),
			"updated_at":  now.Add(-49 * time.Minute).UTC().Format("2006-01-02T15:04:05.000Z"),
			"resolved_at": now.Add(-49 * time.Minute).UTC().Format("2006-01-02T15:04:05.000Z"),
		},
		{
			"id": "D5E6F7A8-B9C4-5023-C4D5-E6F708293041", "event_id": "D5E6F7A8-B9C4-5023-C4D5-E6F708293041",
			"workstream_id": "ws-stream-docs", "source": "claude", "kind": "question", "status": "expired",
			"title": "部署到哪个环境？", "request_id": "req-old-2", "workspace_id": "ws-docs", "surface_id": "surf-docs",
			"workspace_title": "docs-site", "surface_title": "zsh",
			"question_prompt": "选择部署目标。", "question_multi_select": false,
			"questions": []any{
				map[string]any{
					"id": "q1", "multi_select": false, "header": "Deploy", "prompt": "选择部署目标。",
					"options": []any{
						map[string]any{"id": "staging", "label": "Staging"},
						map[string]any{"id": "prod", "label": "Production"},
					},
				},
			},
			"created_at":  now.Add(-30 * time.Minute).UTC().Format("2006-01-02T15:04:05.000Z"),
			"updated_at":  now.Add(-28 * time.Minute).UTC().Format("2006-01-02T15:04:05.000Z"),
			"resolved_at": now.Add(-28 * time.Minute).UTC().Format("2006-01-02T15:04:05.000Z"),
		},
		{
			"id": "6F1C2A1E-3B4D-4C5E-9F60-7A8B9C0D1E2F", "event_id": "6F1C2A1E-3B4D-4C5E-9F60-7A8B9C0D1E2F",
			"workstream_id": "ws-stream-api", "source": "claude", "kind": "permissionRequest", "status": "pending",
			"title": "Bash 命令需要批准", "request_id": "req-1", "tool_name": "Bash",
			"tool_input":   "{\"command\": \"rm -rf ./build && npm run build\", \"description\": \"Rebuild the package\"}",
			"workspace_id": "ws-api", "surface_id": "surf-api", "workspace_title": "api-server", "surface_title": "zsh",
			"created_at": now.Add(-2 * time.Minute).UTC().Format("2006-01-02T15:04:05Z"),
			"updated_at": now.Add(-2 * time.Minute).UTC().Format("2006-01-02T15:04:05Z"),
		},
		{
			"id": "A2B3C4D5-E6F7-4890-A1B2-C3D4E5F60718", "event_id": "A2B3C4D5-E6F7-4890-A1B2-C3D4E5F60718",
			"workstream_id": "ws-stream-docs", "source": "claude", "kind": "question", "status": "pending",
			"title": "要启用哪些 lint 工具？", "request_id": "req-2", "workspace_id": "ws-docs", "surface_id": "surf-docs",
			"workspace_title": "docs-site", "surface_title": "zsh",
			"question_prompt": "选择所有适用的选项。", "question_multi_select": true,
			"question_options": []any{
				map[string]any{"id": "eslint", "label": "ESLint", "description": "TypeScript 静态检查"},
				map[string]any{"id": "prettier", "label": "Prettier", "description": "代码格式化"},
				map[string]any{"id": "stylelint", "label": "Stylelint", "description": "CSS 检查"},
			},
			"questions": []any{
				map[string]any{
					"id": "q1", "multi_select": true, "header": "Lint", "prompt": "选择所有适用的选项。",
					"options": []any{
						map[string]any{"id": "eslint", "label": "ESLint", "description": "TypeScript 静态检查"},
						map[string]any{"id": "prettier", "label": "Prettier", "description": "代码格式化"},
						map[string]any{"id": "stylelint", "label": "Stylelint", "description": "CSS 检查"},
					},
				},
				// A single-select question, so clients can show the exclusive shape too.
				map[string]any{
					"id": "q2", "multi_select": false, "header": "Git", "prompt": "用哪种方式合并？",
					"options": []any{
						map[string]any{"id": "rebase", "label": "Rebase", "description": "线性历史"},
						map[string]any{"id": "merge", "label": "Merge", "description": "保留合并节点"},
					},
				},
			},
			"created_at": now.Add(-40 * time.Second).UTC().Format("2006-01-02T15:04:05Z"),
			"updated_at": now.Add(-40 * time.Second).UTC().Format("2006-01-02T15:04:05Z"),
		},
		{
			"id": "B3C4D5E6-F7A8-4901-B2C3-D4E5F6071829", "event_id": "B3C4D5E6-F7A8-4901-B2C3-D4E5F6071829",
			"workstream_id": "ws-stream-db", "source": "codex", "kind": "exitPlan", "status": "pending",
			"title": "计划已完成，准备开始", "request_id": "req-3", "workspace_id": "ws-db", "surface_id": "surf-db",
			"workspace_title": "数据迁移", "surface_title": "psql",
			"plan_summary": "1. 导出旧表  2. 转换编码  3. 导入新表并校验行数", "default_mode": "manual",
			"plan":       "1. 导出旧表\n   - pg_dump legacy.users > users.sql\n2. 转换编码\n   - iconv -f GBK -t UTF-8\n3. 导入新表并校验行数\n   - 对照 count(*)",
			"created_at": now.Add(-10 * time.Second).UTC().Format("2006-01-02T15:04:05Z"),
			"updated_at": now.Add(-10 * time.Second).UTC().Format("2006-01-02T15:04:05Z"),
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
	for _, verb := range []string{"list", "create", "rename", "collapse", "expand", "pin", "unpin", "ungroup", "delete",
		"add", "remove", "set_anchor", "new_workspace", "set_color", "set_icon", "move", "focus"} {
		d.On("workspace.group."+verb, d.workspaceGroup)
	}
	d.On("surface.split", d.splitSurface)
	d.On("surface.read_text", d.readSurfaceText)
	d.On("surface.focus", d.focusSurface)
	d.On("feed.list", func(req Request, reply ReplyFunc) { reply(true, d.feedList(req), "", "") })
	d.On("feed.permission.reply", func(req Request, reply ReplyFunc) { d.resolve(req, reply) })
	d.On("feed.question.reply", func(req Request, reply ReplyFunc) { d.resolve(req, reply) })
	d.On("feed.exit_plan.reply", func(req Request, reply ReplyFunc) { d.resolve(req, reply) })
	for _, verb := range []string{"todo.list", "todo.add", "todo.set_state", "todo.edit", "todo.remove", "todo.move", "todo.clear", "status.get", "status.set", "status.cycle"} {
		d.On("workspace."+verb, d.workspaceTodo)
	}
	d.On("notification.list", d.notificationList)
	d.On("notification.mark_read", d.notificationMarkRead)
	d.On("notification.dismiss", d.notificationDismiss)
	d.seedTodoAndNotifications()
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

// wideBody is an agent transcript at the largest size seen on a real Mac:
// CJK-heavy, long lines that run past 153 columns and get clipped, box
// drawing, emoji and syntax-highlighted code, so the grid carries as many
// spans per screen as a real one.
func wideBody() []demoLine {
	line := func(spans ...demoSpan) demoLine { return demoLine(spans) }
	bar := strings.Repeat("─", 70)
	return []demoLine{
		line(demoSpan{" ✻ Welcome to Claude Code", 2}, demoSpan{" " + strings.Repeat(" ", 40) + "v2.1.14", 2}),
		line(demoSpan{"   /help all commands", 2}, demoSpan{"      ", 0}, demoSpan{"ctrl+r to expand", 2}),
		{},
		line(demoSpan{"> 把网关的测试跑一遍，然后对照真实 cmux 的数据，总结还有哪些地方需要打磨。", 8}),
		{},
		line(demoSpan{"● 我先看一下仓库结构，然后运行 go test ./...。", 0}),
		line(demoSpan{"  ⎿  Read  ", 2}, demoSpan{"gateway/internal/cmuxtest/demo.go", 7}, demoSpan{" lines 300-320 ", 2}, demoSpan{"of 800", 2}),
		line(demoSpan{"    ", 2}, demoSpan{"300", 2}, demoSpan{"  ", 0}, demoSpan{"func", 6}, demoSpan{" primaryTerminal", 0}, demoSpan{"(ws ", 0}, demoSpan{"Workspace", 7}, demoSpan{") ", 0}, demoSpan{"WorkspaceTerminal", 7}, demoSpan{" {", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"301", 2}, demoSpan{"  ", 0}, demoSpan{"    ", 0}, demoSpan{"if", 6}, demoSpan{" ws == ", 0}, demoSpan{"nil", 3}, demoSpan{" || ", 0}, demoSpan{"len", 4}, demoSpan{"(ws.terminals) == ", 0}, demoSpan{"0", 3}, demoSpan{" {", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"302", 2}, demoSpan{"  ", 0}, demoSpan{"        ", 0}, demoSpan{"return", 6}, demoSpan{" ", 0}, demoSpan{"nil", 3}),
		line(demoSpan{"    ", 2}, demoSpan{"303", 2}, demoSpan{"  ", 0}, demoSpan{"    ", 0}, demoSpan{"}", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"304", 2}, demoSpan{"  ", 0}, demoSpan{"    ", 0}, demoSpan{"for", 6}, demoSpan{" _, t := ", 0}, demoSpan{"range", 6}, demoSpan{" ws.terminals {", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"305", 2}, demoSpan{"  ", 0}, demoSpan{"        ", 0}, demoSpan{"if", 6}, demoSpan{" t.isFocused {", 0}, demoSpan{" // the Mac has this one focused", 2}),
		line(demoSpan{"    ", 2}, demoSpan{"306", 2}, demoSpan{"  ", 0}, demoSpan{"            ", 0}, demoSpan{"return", 6}, demoSpan{" t", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"307", 2}, demoSpan{"  ", 0}, demoSpan{"        ", 0}, demoSpan{"}", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"308", 2}, demoSpan{"  ", 0}, demoSpan{"    ", 0}, demoSpan{"}", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"309", 2}, demoSpan{"  ", 0}, demoSpan{"    ", 0}, demoSpan{"return", 6}, demoSpan{" ws.terminals[", 0}, demoSpan{"0", 3}, demoSpan{"]", 0}),
		line(demoSpan{"    ", 2}, demoSpan{"310", 2}, demoSpan{"  ", 0}, demoSpan{"}", 0}),
		{},
		line(demoSpan{"● 运行全部测试：", 0}),
		line(demoSpan{"  ╭" + bar + "╮", 2}),
		line(demoSpan{"  │ ", 2}, demoSpan{"│ go test ./...", 0}, demoSpan{strings.Repeat(" ", 52), 0}, demoSpan{"│", 2}),
		line(demoSpan{"  │ ", 2}, demoSpan{"│ ok   " + pkgPath("cli") + strings.Repeat(" ", 15), 1}, demoSpan{"1.216s", 2}, demoSpan{"  │", 2}),
		line(demoSpan{"  │ ", 2}, demoSpan{"│ ok   " + pkgPath("cmux") + strings.Repeat(" ", 14), 1}, demoSpan{"8.867s", 2}, demoSpan{"  │", 2}),
		line(demoSpan{"  │ ", 2}, demoSpan{"│ ok   " + pkgPath("cmuxtest") + strings.Repeat(" ", 10), 1}, demoSpan{"0.617s", 2}, demoSpan{"  │", 2}),
		line(demoSpan{"  │ ", 2}, demoSpan{"│ ok   " + pkgPath("relay") + strings.Repeat(" ", 13), 1}, demoSpan{"13.560s", 2}, demoSpan{" │", 2}),
		line(demoSpan{"  │ ", 2}, demoSpan{"│ ok   " + pkgPath("web") + strings.Repeat(" ", 15), 1}, demoSpan{"1.014s", 2}, demoSpan{"  │", 2}),
		line(demoSpan{"  ╰" + bar + "╯", 2}),
		line(demoSpan{"● 全部通过 ✅ 7 个包、51 个测试，用时 14 秒。接着我核对了协议文档和两端解码器，发现四处与真实数据不一致的地方（工作区列表里终端的 id 字段、回滚载荷的大小、画面是否变化的判断、未就绪的终端），已经修掉并补了测试，接下来看一下还有哪些地方值得打磨。", 0}),
		{},
		line(demoSpan{"● 顺便看了一下工作区状态：", 0}),
		line(demoSpan{"  On branch ", 2}, demoSpan{"main", 1}, demoSpan{"   Your branch is up to date with ", 2}, demoSpan{"origin/main", 1}, demoSpan{".", 2}),
		line(demoSpan{"  Changes to be committed:", 2}),
		line(demoSpan{"    modified:   ", 2}, demoSpan{"gateway/internal/cmuxtest/demo.go", 7}, demoSpan{"  ", 0}, demoSpan{"+56", 1}, demoSpan{" ", 0}, demoSpan{"−12", 6}),
		line(demoSpan{"    modified:   ", 2}, demoSpan{"gateway/internal/web/static/app.js", 7}, demoSpan{"  ", 0}, demoSpan{"+31", 1}, demoSpan{" ", 0}, demoSpan{"−4", 6}),
		line(demoSpan{"    new file:   ", 2}, demoSpan{"tools/live-probe.js", 7}, demoSpan{"  ", 0}, demoSpan{"+412", 1}),
		line(demoSpan{"  Untracked files:", 2}, demoSpan{"   research/", 6}),
		line(demoSpan{"  包", 4}, demoSpan{"          ", 0}, demoSpan{"测试", 4}, demoSpan{"   ", 0}, demoSpan{"通过", 4}, demoSpan{"   ", 0}, demoSpan{"失败", 4}, demoSpan{"   ", 0}, demoSpan{"耗时", 4}),
		line(demoSpan{"  cli", 0}, demoSpan{"           ", 0}, demoSpan{"7", 0}, demoSpan{"      ", 0}, demoSpan{"7", 1}, demoSpan{"      ", 0}, demoSpan{"0", 1}, demoSpan{"   ", 0}, demoSpan{"1.2s", 2}),
		line(demoSpan{"  cmux", 0}, demoSpan{"         ", 0}, demoSpan{"14", 0}, demoSpan{"     ", 0}, demoSpan{"14", 1}, demoSpan{"     ", 0}, demoSpan{"0", 1}, demoSpan{"   ", 0}, demoSpan{"8.9s", 2}),
		line(demoSpan{"  cmuxtest", 0}, demoSpan{"     ", 0}, demoSpan{"6", 0}, demoSpan{"      ", 0}, demoSpan{"6", 1}, demoSpan{"      ", 0}, demoSpan{"0", 1}, demoSpan{"   ", 0}, demoSpan{"0.6s", 2}),
		line(demoSpan{"  relay", 0}, demoSpan{"         ", 0}, demoSpan{"19", 0}, demoSpan{"     ", 0}, demoSpan{"19", 1}, demoSpan{"     ", 0}, demoSpan{"0", 1}, demoSpan{"   ", 0}, demoSpan{"13.6s", 2}),
		line(demoSpan{"  web", 0}, demoSpan{"          ", 0}, demoSpan{"5", 0}, demoSpan{"      ", 0}, demoSpan{"5", 1}, demoSpan{"      ", 0}, demoSpan{"0", 1}, demoSpan{"   ", 0}, demoSpan{"1.0s", 2}),
		{},
		line(demoSpan{"  Update(", 3}, demoSpan{"docs/protocol.md", 7}, demoSpan{")", 3}),
		line(demoSpan{"  + ", 1}, demoSpan{"mobile.workspace.list", 0}, demoSpan{" 返回 {workspaces, groups}，本地接口不带 host_status。", 0}),
		line(demoSpan{"  + ", 1}, demoSpan{"terminals[] 里终端的 id 字段叫 id，不是 surface_id；每个工作区恰有一个聚焦的终端。", 0}),
		line(demoSpan{"  + ", 1}, demoSpan{"replay 必须带 max_scrollback_rows: 0，否则一次拉取 1.5 MB、占用 Mac 主线程 144 ms。", 0}),
		line(demoSpan{"  - ", 6}, demoSpan{"render_revision 是抓取计数器，不能用来判断画面没变；改为比较帧内容。", 0}),
		{},
		line(demoSpan{"● 总结：对照真实数据之后，还有三处值得打磨：", 0}),
		line(demoSpan{"  1. 终端页在 153 列的网格上默认固定字号、需要左右滑动；「按手机宽度」能解决，但入口藏得深。", 0}),
		line(demoSpan{"  2. 工作区列表没有按分组显示——真实的 Mac 上有 3 个分组、11 个工作区，其中两个同名。", 0}),
		line(demoSpan{"  3. 审批页在只读模式下只是禁用了按钮，没有说明为什么不能操作。", 0}),
		{},
		line(demoSpan{"  ⏵⏵ bypass permissions on (shift+tab to cycle)", 2}),
		{},
	}
}

// pkgPath is a Go import path under the gateway.
func pkgPath(pkg string) string {
	p := "github.com/McKenzieIT/cmux-Harmony/gateway"
	if pkg != "" {
		p += "/internal/" + pkg
	}
	return p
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
		"capabilities":      []string{"terminal.replay.v1", "terminal.render_grid.v1", "terminal.render_grid.screen_anchor.v1", "terminal.shared_sizing.v1", "feed.v1", "events.v1", "workspace.actions.v1", "workspace.metadata.v1", "workspace.close.v1", "workspace.groups.v1", "workspace.read_state.v1", "surface.focus.v1"},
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
				"is_ready": t.isReady(time.Now()), "is_focused": focused, "agent_source": nil, "agent_state": nil,
			})
			surfaces = append(surfaces, map[string]any{
				"surface_id": t.surfaceID, "kind": "terminal", "title": t.title, "is_focused": focused, "file_path": nil,
			})
		}
		for _, s := range ws.macSurfaces {
			var todo any
			if s.kind == "todo" {
				todo = d.todoSnapshotPayload(ws)
			}
			surfaces = append(surfaces, map[string]any{
				"surface_id": s.surfaceID, "kind": s.kind, "title": s.title, "is_focused": s.focused, "file_path": nil,
				"todo": todo,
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
	return map[string]any{"workspaces": list, "groups": d.groupsOf()}
}

// groupsOf reports the demo's groups beside the workspaces the way the local
// socket does: members in sidebar order with the anchor first, is_empty derived
// from the members, and an empty group's anchor a placeholder equal to the
// group id that must not be used as a workspace id.
func (d *Demo) groupsOf() []any {
	out := make([]any, 0, len(d.groups))
	for _, spec := range d.orderedGroups() {
		members := []string{}
		for _, ws := range d.workspaces {
			if ws.group == spec.id {
				members = append(members, ws.id)
			}
		}
		anchor := spec.anchor
		if !containsString(members, anchor) {
			// The anchor was closed: the first member takes over, or the group is empty.
			anchor = spec.id
			if len(members) > 0 {
				anchor = members[0]
			}
		}
		out = append(out, map[string]any{
			"id": spec.id, "name": spec.name, "is_collapsed": spec.collapsed, "is_pinned": spec.pinned,
			"icon_symbol": spec.icon, "is_empty": len(members) == 0, "anchor_workspace_id": anchor,
			"member_workspace_ids": members, "anchor_workspace_provenance": spec.provenance,
			"anchor_workspace_is_generated": spec.generated && len(members) > 0,
		})
	}
	return out
}

// orderedGroups lists the groups the way the sidebar has them: each where its
// first member stands among the workspaces; a group without members stays
// where it was, behind the group that preceded it. Call with the lock held.
func (d *Demo) orderedGroups() []demoGroup {
	at := func(id string) int {
		for i, ws := range d.workspaces {
			if ws.group == id {
				return i
			}
		}
		return -1
	}
	type entry struct {
		group demoGroup
		pos   float64
	}
	entries := make([]entry, 0, len(d.groups))
	last := -0.5
	for _, g := range d.groups {
		p := float64(at(g.id))
		if at(g.id) < 0 {
			p = last + 0.5
		} else {
			last = p
		}
		entries = append(entries, entry{g, p})
	}
	// Stable: equal positions keep their order.
	for i := 1; i < len(entries); i++ {
		for j := i; j > 0 && entries[j].pos < entries[j-1].pos; j-- {
			entries[j], entries[j-1] = entries[j-1], entries[j]
		}
	}
	out := make([]demoGroup, 0, len(entries))
	for _, e := range entries {
		out = append(out, e.group)
	}
	return out
}

func containsString(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

// feedList answers feed.list. The real envelope is {revision, items} with the
// newest item first and pending_only honoured (TerminalController+MobileFeed.swift).
func (d *Demo) feedList(req Request) map[string]any {
	var p struct {
		PendingOnly *bool `json:"pending_only"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	defer d.mu.Unlock()
	items := make([]any, 0, len(d.feed))
	for i := len(d.feed) - 1; i >= 0; i-- {
		if p.PendingOnly != nil && !*p.PendingOnly || d.feed[i]["status"] == "pending" {
			items = append(items, d.feed[i])
		}
	}
	return map[string]any{"revision": len(d.feed), "items": items}
}

func (d *Demo) resolve(req Request, reply ReplyFunc) {
	// Like the real handlers (TerminalController.swift, v2 feed replies): the
	// parameters are validated, the registry is not consulted.
	var p struct {
		RequestID  string   `json:"request_id"`
		Mode       string   `json:"mode"`
		Selections []string `json:"selections"`
		Feedback   string   `json:"feedback"`
	}
	_ = json.Unmarshal(req.Params, &p)
	if p.RequestID == "" {
		reply(false, nil, "invalid_params", "reply requires request_id")
		return
	}
	d.mu.Lock()
	var item demoFeedItem
	for _, it := range d.feed {
		if it["request_id"] == p.RequestID {
			item = it
		}
	}
	d.mu.Unlock()
	if req.Method == "feed.question.reply" {
		// The real handler wants selections: [string] (TerminalController.swift,
		// v2FeedQuestionReply), and a real client sends one string per question:
		// the picked options' labels joined with ", ", or the custom answer's text
		// (FeedPanelView.composedAnswers, AgentFeedQuestionAnswerBuilder). The
		// demo checks that shape, so a client sending option ids is caught here.
		if p.Selections == nil {
			reply(false, nil, "invalid_params", "feed.question.reply requires selections: [string]")
			return
		}
		if err := demoCheckQuestionAnswer(item, p.Selections); err != nil {
			reply(false, nil, "invalid_params", err.Error())
			return
		}
	}
	d.mu.Lock()
	found := false
	for _, it := range d.feed {
		if it["request_id"] != p.RequestID || it["status"] != "pending" {
			continue
		}
		// Like the real store, the row stays with what it was decided
		// (WorkstreamItem.status .resolved(decision, at), encoded by the control
		// socket as status "resolved" + decision + resolved_at), so a timeline
		// keeps it with its conclusion; pending_only then leaves it out.
		found = true
		it["status"] = "resolved"
		it["updated_at"] = time.Now().UTC().Format("2006-01-02T15:04:05.000Z")
		it["resolved_at"] = it["updated_at"]
		switch req.Method {
		case "feed.permission.reply":
			it["decision"] = map[string]any{"kind": "permission", "mode": p.Mode}
		case "feed.exit_plan.reply":
			decision := map[string]any{"kind": "exit_plan", "mode": p.Mode}
			if p.Feedback != "" {
				decision["feedback"] = p.Feedback
			}
			it["decision"] = decision
		default:
			it["decision"] = map[string]any{"kind": "question", "selections": p.Selections}
		}
	}
	d.mu.Unlock()
	if !found {
		// The real handlers do not consult the registry: an unknown or stale
		// request_id is still "delivered" (TerminalController.swift, v2 feed replies).
		reply(true, map[string]bool{"delivered": true}, "", "")
		return
	}
	reply(true, map[string]bool{"delivered": true}, "", "")
	d.EmitEvent("feed.item.resolved", map[string]string{"request_id": p.RequestID})
}

// demoCheckQuestionAnswer tells whether a question reply is shaped as the Mac
// expects: one string per question, each either a custom answer (anything that
// is not an option label) or the picked labels joined with ", " in the
// options' order. An unknown request has nothing to check against.
func demoCheckQuestionAnswer(item demoFeedItem, selections []string) error {
	if item == nil {
		return nil
	}
	questions, _ := item["questions"].([]any)
	if len(selections) != len(questions) {
		return fmt.Errorf("feed.question.reply wants one answer per question: %d questions, %d answers", len(questions), len(selections))
	}
	for i, answer := range selections {
		if answer == "" {
			return fmt.Errorf("answer %d is empty", i+1)
		}
		q := questions[i].(map[string]any)
		options, _ := q["options"].([]any)
		labels := map[string]bool{}
		for _, o := range options {
			labels[o.(map[string]any)["label"].(string)] = true
		}
		// An option id is never an answer: the Mac wants the label or free text.
		for _, o := range options {
			if o.(map[string]any)["id"] == answer {
				return fmt.Errorf("answer %d is an option id; the Mac expects the option's label or free text", i+1)
			}
		}
		if labels[answer] {
			continue
		}
		if q["multi_select"] == true && len(options) > 0 {
			// A multi-select answer may be several labels joined; each part must be one.
			all := true
			for _, part := range strings.Split(answer, ", ") {
				if !labels[part] {
					all = false
				}
			}
			if all {
				continue
			}
		}
		// Anything else is the custom answer's free text.
	}
	return nil
}

// workspaceRef is what the real workspace verbs answer with (TerminalController+
// ControlCommandCoordinator+Workspace*.swift): ids and `kind:N` refs, no booleans.
func workspaceRef(ws *demoWorkspace) map[string]any {
	return map[string]any{
		"window_id": "win-1", "window_ref": "window:1",
		"workspace_id": ws.id, "workspace_ref": fmt.Sprintf("workspace:%d", ws.ref),
	}
}

func (d *Demo) selectWorkspace(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
	}
	_ = json.Unmarshal(req.Params, &p)
	d.mu.Lock()
	d.selected = p.WorkspaceID
	var target *demoWorkspace
	for _, ws := range d.workspaces {
		if ws.id == p.WorkspaceID {
			ws.lastActive = time.Now()
			ws.unread = 0
			target = ws
		}
	}
	d.mu.Unlock()
	if target == nil {
		reply(false, nil, "not_found", "no such workspace")
		return
	}
	reply(true, workspaceRef(target), "", "")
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
	if p.Title == "" {
		reply(false, nil, "invalid_params", "workspace.create requires title")
		return
	}
	directory := p.WorkingDirectory
	if directory == "" {
		directory = p.Cwd
	}
	d.mu.Lock()
	d.created++
	d.nextRef++
	id := fmt.Sprintf("ws-created-%d", d.created)
	term := &demoTerminal{
		surfaceID: fmt.Sprintf("surf-created-%d", d.created), workspaceID: id,
		title: "zsh", heading: p.Title, body: zshBody(),
	}
	d.terminals[term.surfaceID] = term
	ws := &demoWorkspace{
		id: id, ref: d.nextRef, title: p.Title, directory: directory,
		lastActive: time.Now(),
		terminals:  []*demoTerminal{term},
	}
	d.workspaces = append(d.workspaces, ws)
	if p.Focus {
		d.selected = id
	}
	d.mu.Unlock()
	// Eight fields and no title, like the real answer.
	result := workspaceRef(ws)
	result["group_id"] = nil
	result["group_ref"] = nil
	result["surface_id"] = term.surfaceID
	result["surface_ref"] = fmt.Sprintf("surface:%d", d.nextRef)
	reply(true, result, "", "")
	d.EmitEvent("workspace.created", map[string]string{"workspace_id": id})
}

// splitSurface handles surface.split (checked against cmux v0.65.2.2,
// ControlCommandCoordinator+Surface.swift): direction is required; surface_id
// names the terminal to split and defaults to the workspace's focused one;
// workspace_id picks the workspace; focus makes the new terminal the focused
// one. The answer carries the new terminal's surface_id, which is what the
// clients open next.
func (d *Demo) splitSurface(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
		SurfaceID   string `json:"surface_id"`
		Direction   string `json:"direction"`
		Focus       bool   `json:"focus"`
	}
	_ = json.Unmarshal(req.Params, &p)
	switch strings.ToLower(p.Direction) {
	case "right", "r", "left", "l", "up", "u", "down", "d":
	default:
		reply(false, nil, "invalid_params", "Missing or invalid direction (left|right|up|down)")
		return
	}
	d.mu.Lock()
	var ws *demoWorkspace
	for _, candidate := range d.workspaces {
		if candidate.id == p.WorkspaceID {
			ws = candidate
		}
	}
	if ws == nil {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Workspace not found")
		return
	}
	if len(ws.terminals) == 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "No focused surface")
		return
	}
	d.created++
	term := &demoTerminal{
		surfaceID: fmt.Sprintf("surf-split-%d", d.created), workspaceID: ws.id,
		title: "zsh", heading: ws.title, body: zshBody(), ticking: true,
	}
	d.terminals[term.surfaceID] = term
	ws.terminals = append(ws.terminals, term)
	if p.Focus {
		ws.focused = len(ws.terminals) - 1
	}
	d.nextRef += 2
	result := workspaceRef(ws)
	result["pane_id"] = fmt.Sprintf("pane-%d", d.created)
	result["pane_ref"] = fmt.Sprintf("pane:%d", d.nextRef-1)
	result["surface_id"] = term.surfaceID
	result["surface_ref"] = fmt.Sprintf("surface:%d", d.nextRef)
	result["type"] = nil
	d.mu.Unlock()
	reply(true, result, "", "")
}

// readSurfaceText handles surface.read_text: the terminal as plain text, one
// line per row, in the real answer's shape ({text, base64, workspace_id,
// surface_id, …}). The demo keeps no scrollback, so scrollback and lines
// change nothing. The text is laid out like the grid: a span starts at its
// column, and a wide character counts as the two cells it fills.
func (d *Demo) readSurfaceText(req Request, reply ReplyFunc) {
	t := d.terminal(req)
	if t == nil {
		reply(false, nil, "not_found", "Surface not found for the given surface_id")
		return
	}
	now := time.Now()
	d.mu.Lock()
	cols, rows := t.size()
	if !t.reportedAt.IsZero() && now.Sub(t.reportedAt) <= reportTTL {
		cols, rows = t.reported.Columns, t.reported.Rows
	}
	spans := t.grid(now, cols, rows)
	workspaceRefName := ""
	for _, ws := range d.workspaces {
		if ws.id == t.workspaceID {
			workspaceRefName = fmt.Sprintf("workspace:%d", ws.ref)
		}
	}
	d.mu.Unlock()
	lines := make([]string, rows)
	for _, s := range spans {
		span := s.(map[string]any)
		row, column := span["row"].(int), span["column"].(int)
		if row < 0 || row >= rows {
			continue
		}
		line := []rune(lines[row])
		for demoWidth(string(line)) < column {
			line = append(line, ' ')
		}
		lines[row] = string(line) + span["text"].(string)
	}
	for i, line := range lines {
		lines[i] = strings.TrimRight(line, " ")
	}
	text := strings.Join(lines, "\n")
	reply(true, map[string]any{
		"text": text, "base64": base64.StdEncoding.EncodeToString([]byte(text)),
		"workspace_id": t.workspaceID, "workspace_ref": workspaceRefName,
		"surface_id": t.surfaceID, "surface_ref": "",
		"window_id": "win-1", "window_ref": "window:1",
	}, "", "")
}

// focusSurface handles surface.focus (checked against cmux v0.65.2.2,
// ControlCommandCoordinator+Surface.swift and +SurfaceJumpToLastPrompt.swift):
// workspace_id picks the workspace, surface_id the surface, and the Mac ends up
// with that workspace selected and the surface focused; the answer names both.
// The official app sends this for surfaces the phone cannot draw ("Open on Mac").
func (d *Demo) focusSurface(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
		SurfaceID   string `json:"surface_id"`
	}
	_ = json.Unmarshal(req.Params, &p)
	if p.SurfaceID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid surface_id")
		return
	}
	d.mu.Lock()
	var target *demoWorkspace
	for _, ws := range d.workspaces {
		if ws.id == p.WorkspaceID {
			target = ws
		}
	}
	if target == nil {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Workspace not found")
		return
	}
	found := false
	for i, t := range target.terminals {
		if t.surfaceID == p.SurfaceID {
			target.focused = i
			found = true
		}
	}
	for i := range target.macSurfaces {
		target.macSurfaces[i].focused = target.macSurfaces[i].surfaceID == p.SurfaceID
		if target.macSurfaces[i].focused {
			found = true
		}
	}
	if !found {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Surface not found")
		return
	}
	d.selected = target.id
	result := map[string]any{
		"window_id": "win-1", "window_ref": "window:1",
		"workspace_id": target.id, "workspace_ref": fmt.Sprintf("workspace:%d", target.ref),
		"surface_id": p.SurfaceID, "surface_ref": "",
	}
	d.mu.Unlock()
	reply(true, result, "", "")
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
	var closed *demoWorkspace
	for _, ws := range d.workspaces {
		if ws.id == p.WorkspaceID {
			closed = ws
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
	if closed == nil {
		reply(false, nil, "not_found", "no such workspace")
		return
	}
	reply(true, workspaceRef(closed), "", "")
	d.EmitEvent("workspace.closed", map[string]string{"workspace_id": p.WorkspaceID})
}

// renameWorkspace handles workspace.rename.
func (d *Demo) renameWorkspace(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
		Title       string `json:"title"`
	}
	_ = json.Unmarshal(req.Params, &p)
	if p.Title == "" {
		reply(false, nil, "invalid_params", "workspace.rename requires title")
		return
	}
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
	result := workspaceRef(target)
	result["title"] = p.Title
	reply(true, result, "", "")
	d.EmitEvent("workspace.renamed", map[string]string{"workspace_id": p.WorkspaceID, "title": p.Title})
}

// demoWorkspaceActions are the workspace.action verbs the demo understands; the
// real ones are pin, unpin, rename, clear_name, set_description, clear_description,
// move_up, move_down, move_top, close_others, close_above, close_below, mark_read,
// mark_unread, set_color, clear_color and mobile_connect.
var demoWorkspaceActions = []string{"pin", "unpin", "mark_read", "mark_unread"}

// workspaceAction handles workspace.action with the actions the clients use.
func (d *Demo) workspaceAction(req Request, reply ReplyFunc) {
	var p struct {
		WorkspaceID string `json:"workspace_id"`
		Action      string `json:"action"`
	}
	_ = json.Unmarshal(req.Params, &p)
	known := ""
	for _, a := range demoWorkspaceActions {
		if a == p.Action {
			known = a
		}
	}
	if known == "" {
		// The real answer is invalid_params with data.supported_actions; the
		// fake's reply channel carries no data, so the list rides in the message.
		reply(false, nil, "invalid_params", fmt.Sprintf("Unsupported action %q; supported: %s", p.Action, strings.Join(demoWorkspaceActions, ", ")))
		return
	}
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
	switch known {
	case "pin":
		target.pinned = true
	case "unpin":
		target.pinned = false
	case "mark_read":
		target.unread = 0
	case "mark_unread":
		if target.unread == 0 {
			target.unread = 1
		}
	}
	if known == "pin" || known == "unpin" {
		d.moveToTier(target)
	}
	d.mu.Unlock()
	result := workspaceRef(target)
	result["action"] = known
	reply(true, result, "", "")
	d.EmitEvent("workspace.action", map[string]string{"workspace_id": p.WorkspaceID, "action": known})
}

// moveToTier keeps the sidebar's order after a pin change, the way a real Mac
// keeps pinned rows in front: a pinned ungrouped workspace moves up behind the
// pinned rows, an unpinned one down in front of the rest. A member's pin
// follows its group, so members stay put. Call with the lock held.
func (d *Demo) moveToTier(ws *demoWorkspace) {
	if ws.group != "" {
		return
	}
	rest := make([]*demoWorkspace, 0, len(d.workspaces))
	for _, w := range d.workspaces {
		if w != ws {
			rest = append(rest, w)
		}
	}
	// Behind the pinned tier is also in front of the unpinned one.
	at := len(rest)
	for i, w := range rest {
		if !d.inPinnedTier(w) {
			at = i
			break
		}
	}
	ordered := make([]*demoWorkspace, 0, len(rest)+1)
	ordered = append(ordered, rest[:at]...)
	ordered = append(ordered, ws)
	ordered = append(ordered, rest[at:]...)
	d.workspaces = ordered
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
	// MaxScrollbackRows is how many history rows above the screen a replay asks
	// for; the live polls send 0, a "look back" fetch a positive number.
	MaxScrollbackRows int `json:"max_scrollback_rows"`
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
	if t.ticking {
		put(rows-3, demoLine{{fmt.Sprintf("⏱ %s   rev %d", now.Format("15:04:05"), 1000+now.Unix()), 2}})
	}
	put(rows-2, append(append(demoLine{}, prompt...), demoLine{{t.typed, 0}}...))
	put(rows-1, demoLine{{fmt.Sprintf(" %s ", t.heading), 5}, {fmt.Sprintf("  %d cols × %d rows ", cols, rows), 5}})
	return spans
}

// scrollbackSpans is the newest n history rows above the screen, oldest first.
// A row is drawn from its number in the terminal's history alone, so a deeper
// fetch returns the same rows with older ones above them: the picture a client
// froze stays where the user left it when it reaches further back.
func (t *demoTerminal) scrollbackSpans(n, cols int) []any {
	spans := make([]any, 0, n)
	for i := 0; i < n; i++ {
		k := t.scrollback - n + i
		var line demoLine
		switch k % 6 {
		case 0:
			line = demoLine{{fmt.Sprintf("mcken@studio %s %% ", t.heading), 1}, {fmt.Sprintf("npm run check --step %d", k/6+1), 0}}
		case 1:
			line = demoLine{{"  " + strings.Repeat("·", 4+k%24), 2}}
		case 2:
			line = demoLine{{"  ✔ ", 1}, {fmt.Sprintf("step %d passed", k/6+1), 0}, {fmt.Sprintf("   (%d)", k), 2}}
		case 3:
			line = demoLine{{"  ⚠ ", 3}, {fmt.Sprintf("lint: unused variable in module %d", k%17), 0}}
		case 4:
			line = demoLine{{"", 0}}
		default:
			line = demoLine{{"  → ", 7}, {fmt.Sprintf("~/work/%s/src/module%02d.go", t.heading, k%9), 7}}
		}
		col := 0
		for _, sp := range line {
			if sp.text == "" || col >= cols {
				continue
			}
			width := demoWidth(sp.text)
			if col+width > cols {
				sp.text = demoTruncate(sp.text, cols-col)
			}
			spans = append(spans, map[string]any{"row": i, "column": col, "style_id": sp.style, "text": sp.text})
			col += width
		}
	}
	return spans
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
	if !t.isReady(now) {
		// No live surface (a workspace being restored): the real cmux answers
		// ok with no grid at all, and the clients show "not ready" and retry.
		d.mu.Unlock()
		reply(true, map[string]any{"surface_id": t.surfaceID, "workspace_id": t.workspaceID, "seq": 0, "host_elapsed_ms": 1}, "", "")
		return
	}
	cols, rows := t.size()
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
	activeScreen := "primary"
	if t.altScreen {
		activeScreen = "alternate"
	}
	// anchor "screen" with max_scrollback_rows: the newest N history rows above
	// the screen, oldest first, indexed 0..<scrollback_rows> as in the real
	// scrollback_spans (MobileTerminalRenderGrid); a live poll asks for 0 and
	// gets none. The alternate screen has no scrollback.
	n := 0
	if p.MaxScrollbackRows > 0 && !t.altScreen {
		n = min(p.MaxScrollbackRows, t.scrollback)
	}
	grid := map[string]any{
		"format": "cmux.render-grid.v1", "surface_id": t.surfaceID, "state_seq": 0,
		"render_epoch": "demo-epoch", "render_revision": revision, "columns": cols, "rows": rows,
		"row_space_revision": 1, "terminal_theme_revision": 1,
		"cursor": map[string]any{"row": rows - 2, "column": t.cursorColumn(), "visible": true, "style": "block", "blinking": false},
		"full":   true, "cleared_rows": []int{},
		"styles":    demoStyleTable(),
		"row_spans": spans, "active_screen": activeScreen,
		"terminal_foreground": "#D4D4D4", "terminal_background": "#1E1E1E",
		"scrollback_rows": n, "scrollback_spans": t.scrollbackSpans(n, cols), "anchor": "screen", "scrolled_rows": 0, "history_rows": t.scrollback,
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
	if p.Text == "" {
		// The real handler rejects an empty write (TerminalController.swift, mobile.terminal.input).
		reply(false, nil, "invalid_params", "Missing text")
		return
	}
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
	// The real answer (TerminalController.swift, mobile.terminal.input).
	reply(true, map[string]any{"workspace_id": t.workspaceID, "surface_id": t.surfaceID, "queued": true, "terminal_seq": t.captures}, "", "")
}

func (d *Demo) paste(req Request, reply ReplyFunc) {
	var p struct {
		SurfaceID string `json:"surface_id"`
		Text      string `json:"text"`
		SubmitKey string `json:"submit_key"`
	}
	_ = json.Unmarshal(req.Params, &p)
	switch p.SubmitKey {
	case "", "return", "enter", "ctrl+enter", "none":
	default:
		// The real handler rejects anything else (TerminalController.swift, mobile.terminal.paste).
		reply(false, nil, "invalid_params", "submit_key must be one of return, enter, ctrl+enter, none")
		return
	}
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
	// A failed submit is not an RPC error but submitted:false with submit_error.
	reply(true, map[string]any{
		"workspace_id": t.workspaceID, "surface_id": t.surfaceID, "delivery": "delivered",
		"submitted": p.SubmitKey != "none", "terminal_seq": t.captures,
	}, "", "")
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
