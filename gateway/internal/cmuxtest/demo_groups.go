package cmuxtest

import (
	"encoding/json"
	"fmt"
	"strings"
	"time"
)

// The workspace.group.* verbs of the local control socket (cmux v0.65.2.2
// ControlCommandCoordinator+WorkspaceGroup.swift and +WorkspaceGroupRemoval.swift):
// list, create, rename, collapse, expand, pin, unpin, add, remove, set_anchor,
// new_workspace, set_color, set_icon, move, focus, ungroup and delete. The
// parameters, results and error codes follow the source; the demo keeps the
// sidebar invariants after every change (members contiguous behind their
// anchor, the pinned tier first), as a real Mac's sidebar does.

// groupParams carries every parameter any group verb takes; each verb reads its own.
type groupParams struct {
	GroupID               string   `json:"group_id"`
	WorkspaceID           string   `json:"workspace_id"`
	Name                  string   `json:"name"`
	Cwd                   string   `json:"cwd"`
	ChildWorkspaceIDs     []string `json:"child_workspace_ids"`
	ExternalID            string   `json:"external_id"`
	IdempotencyKey        string   `json:"idempotency_key"`
	Placement             string   `json:"placement"`
	ReferenceWorkspaceID  string   `json:"reference_workspace_id"`
	RemoveGeneratedAnchor *bool    `json:"remove_generated_anchor"`
	CloseWorkspaces       *bool    `json:"close_workspaces"`
	ToIndex               *int     `json:"to_index"`
	BeforeGroupID         string   `json:"before_group_id"`
	AfterGroupID          string   `json:"after_group_id"`
	Hex                   *string  `json:"hex"`
	Color                 *string  `json:"color"`
	Symbol                *string  `json:"symbol"`
	Icon                  *string  `json:"icon"`
}

// groupPlacements are the values workspace.group.add / new_workspace accept for
// placement (WorkspaceGroupNewPlacement); the empty placement means "at the end".
var groupPlacements = []string{"afterCurrent", "top", "end"}

func (d *Demo) workspaceGroup(req Request, reply ReplyFunc) {
	var p groupParams
	_ = json.Unmarshal(req.Params, &p)
	verb := strings.TrimPrefix(req.Method, "workspace.group.")
	switch verb {
	case "list":
		d.groupList(p, reply)
	case "create":
		d.groupCreate(p, reply)
	case "rename":
		d.groupRename(p, reply)
	case "collapse":
		d.groupSetCollapsed(p, true, reply)
	case "expand":
		d.groupSetCollapsed(p, false, reply)
	case "pin":
		d.groupSetPinned(p, true, reply)
	case "unpin":
		d.groupSetPinned(p, false, reply)
	case "ungroup":
		d.groupUngroup(p, reply)
	case "delete":
		d.groupDelete(p, reply)
	case "add":
		d.groupAdd(p, reply)
	case "remove":
		d.groupRemove(p, reply)
	case "set_anchor":
		d.groupSetAnchor(p, reply)
	case "new_workspace":
		d.groupNewWorkspace(p, reply)
	case "set_color":
		d.groupSetColor(p, reply)
	case "set_icon":
		d.groupSetIcon(p, reply)
	case "move":
		d.groupMove(p, reply)
	case "focus":
		d.groupFocus(p, reply)
	default:
		reply(false, nil, "method_not_found", "unknown method "+req.Method)
	}
}

// ---------------------------------------------------------------------------
// Lookups and the sidebar's order (all with the lock held)
// ---------------------------------------------------------------------------

// groupIndex is where a group stands in d.groups, or -1.
func (d *Demo) groupIndex(id string) int {
	for i := range d.groups {
		if d.groups[i].id == id {
			return i
		}
	}
	return -1
}

// workspaceByID finds a workspace by id, or by its kind:N ref (workspace:3).
func (d *Demo) workspaceByID(id string) *demoWorkspace {
	if strings.HasPrefix(id, "workspace:") {
		for _, ws := range d.workspaces {
			if fmt.Sprintf("workspace:%d", ws.ref) == id {
				return ws
			}
		}
		return nil
	}
	for _, ws := range d.workspaces {
		if ws.id == id {
			return ws
		}
	}
	return nil
}

// members lists a group's workspaces in sidebar order.
func (d *Demo) members(groupID string) []*demoWorkspace {
	out := []*demoWorkspace{}
	for _, ws := range d.workspaces {
		if ws.group == groupID {
			out = append(out, ws)
		}
	}
	return out
}

// isAnchor tells whether a workspace is some group's anchor.
func (d *Demo) isAnchor(ws *demoWorkspace) bool {
	for _, g := range d.groups {
		if g.anchor == ws.id && len(d.members(g.id)) > 0 {
			return true
		}
	}
	return false
}

// sortSidebar lays the workspaces out the way the Mac sidebar does after a
// change: a group's members stand together where the group's first member
// stood, the anchor first and the rest in their order; ungrouped rows stay
// where they are; then the pinned tier (pinned groups' blocks and pinned
// ungrouped rows) moves in front of the rest, both stable.
func (d *Demo) sortSidebar() {
	type block struct{ members []*demoWorkspace }
	var blocks []block
	at := map[string]int{}
	for _, ws := range d.workspaces {
		key := ws.id
		if ws.group != "" {
			key = ws.group
		}
		if bi, ok := at[key]; ok {
			blocks[bi].members = append(blocks[bi].members, ws)
		} else {
			blocks = append(blocks, block{[]*demoWorkspace{ws}})
			at[key] = len(blocks) - 1
		}
	}
	for b := range blocks {
		ms := blocks[b].members
		if ms[0].group == "" || len(ms) < 2 {
			continue
		}
		if gi := d.groupIndex(ms[0].group); gi >= 0 {
			for i, m := range ms {
				if i > 0 && m.id == d.groups[gi].anchor {
					blocks[b].members = append([]*demoWorkspace{m}, append(ms[:i:i], ms[i+1:]...)...)
					break
				}
			}
		}
	}
	ordered := make([]*demoWorkspace, 0, len(d.workspaces))
	for _, pinned := range []bool{true, false} {
		for _, b := range blocks {
			if d.inPinnedTier(b.members[0]) == pinned {
				ordered = append(ordered, b.members...)
			}
		}
	}
	d.workspaces = ordered
}

// groupPayload is one group's row in workspace.group.list: the fields the
// mobile list carries plus the refs, member_count and custom_color.
func (d *Demo) groupPayload(g demoGroup) map[string]any {
	members := d.members(g.id)
	anchor := g.anchor
	if !containsWorkspace(d.workspaces, anchor) {
		anchor = g.id
		if len(members) > 0 {
			anchor = members[0].id
		}
	}
	ids := make([]string, 0, len(members))
	refs := make([]any, 0, len(members))
	for _, m := range members {
		ids = append(ids, m.id)
		refs = append(refs, fmt.Sprintf("workspace:%d", m.ref))
	}
	var anchorRef any
	if a := d.workspaceByID(anchor); a != nil {
		anchorRef = fmt.Sprintf("workspace:%d", a.ref)
	}
	out := map[string]any{
		"id": g.id, "ref": "workspace_group:" + g.id, "name": g.name,
		"is_collapsed": g.collapsed, "is_pinned": g.pinned,
		"anchor_workspace_id": anchor, "anchor_workspace_ref": anchorRef,
		"is_empty": len(members) == 0, "custom_color": g.color, "icon_symbol": g.iconSymbol,
		"member_workspace_ids": ids, "member_workspace_refs": refs, "member_count": len(members),
		"anchor_workspace_provenance": g.provenance, "anchor_workspace_is_generated": g.generated && len(members) > 0,
	}
	if g.externalID != "" {
		out["external_id"] = g.externalID
		out["idempotency_key"] = g.externalID
	}
	return out
}

func containsWorkspace(list []*demoWorkspace, id string) bool {
	for _, ws := range list {
		if ws.id == id {
			return true
		}
	}
	return false
}

// makeWorkspace builds a workspace with one zsh terminal, as workspace.create does.
// Call with the lock held.
func (d *Demo) makeWorkspace(title, directory, group string) *demoWorkspace {
	d.created++
	d.nextRef++
	id := fmt.Sprintf("ws-created-%d", d.created)
	term := &demoTerminal{
		surfaceID: fmt.Sprintf("surf-created-%d", d.created), workspaceID: id,
		title: "zsh", heading: "new", body: zshBody(),
	}
	if title != "" {
		term.heading = title
	}
	d.terminals[term.surfaceID] = term
	ws := &demoWorkspace{
		id: id, ref: d.nextRef, title: title, directory: directory, group: group,
		lastActive: time.Now(), terminals: []*demoTerminal{term},
	}
	return ws
}

// ---------------------------------------------------------------------------
// The verbs
// ---------------------------------------------------------------------------

func (d *Demo) groupList(_ groupParams, reply ReplyFunc) {
	d.mu.Lock()
	defer d.mu.Unlock()
	groups := make([]any, 0, len(d.groups))
	for _, g := range d.orderedGroups() {
		groups = append(groups, d.groupPayload(g))
	}
	reply(true, map[string]any{"window_id": "win-1", "window_ref": "window:1", "groups": groups}, "", "")
}

func (d *Demo) groupRename(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" || p.Name == "" {
		reply(false, nil, "invalid_params", "Missing group_id or name")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	d.groups[gi].name = p.Name
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, "name": p.Name}, "", "")
	d.EmitEvent("workspace.renamed", map[string]string{"group_id": p.GroupID, "title": p.Name})
}

func (d *Demo) groupSetCollapsed(p groupParams, collapsed bool, reply ReplyFunc) {
	d.groupSetFlag(p, "is_collapsed", collapsed, reply)
}

func (d *Demo) groupSetPinned(p groupParams, pinned bool, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	d.groups[gi].pinned = pinned
	d.sortSidebar()
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, "is_pinned": pinned}, "", "")
	d.EmitEvent("workspace.action", map[string]string{"group_id": p.GroupID, "action": map[bool]string{true: "pin", false: "unpin"}[pinned]})
}

// groupSetFlag is the body collapse/expand share.
func (d *Demo) groupSetFlag(p groupParams, field string, value bool, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	d.groups[gi].collapsed = value
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, field: value}, "", "")
	d.EmitEvent("sidebar.changed", map[string]string{"group_id": p.GroupID})
}

func (d *Demo) groupAdd(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" || p.WorkspaceID == "" {
		reply(false, nil, "invalid_params", "Missing group_id or workspace_id")
		return
	}
	placement := p.Placement
	if placement != "" && !containsString(groupPlacements, placement) {
		reply(false, nil, "invalid_params", "Invalid placement")
		return
	}
	identity := map[string]any{"group_id": p.GroupID, "workspace_id": p.WorkspaceID}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	ws := d.workspaceByID(p.WorkspaceID)
	if gi < 0 || ws == nil {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group or workspace not found")
		return
	}
	// A reference, when given, must be a member of the group.
	if p.ReferenceWorkspaceID != "" {
		ref := d.workspaceByID(p.ReferenceWorkspaceID)
		if ref == nil || ref.group != p.GroupID {
			d.mu.Unlock()
			reply(false, nil, "invalid_params", "Reference workspace is not in the group")
			return
		}
	}
	if d.isAnchor(ws) {
		d.mu.Unlock()
		reply(false, nil, "invalid_state", "Workspace is another group's anchor")
		return
	}
	ws.group = p.GroupID
	ws.pinned = false
	d.sortSidebar()
	// placement: where among the group's other members (the anchor always leads).
	if placement != "" && placement != "end" {
		ms := d.members(p.GroupID)
		rest := make([]*demoWorkspace, 0, len(ms))
		for _, m := range ms {
			if m != ws {
				rest = append(rest, m)
			}
		}
		at := len(rest)
		switch {
		case placement == "top":
			at = 1
		case p.ReferenceWorkspaceID != "":
			for i, m := range rest {
				if m.id == p.ReferenceWorkspaceID {
					at = i + 1
				}
			}
		default: // afterCurrent: right behind the anchor
			at = 1
		}
		if at > len(rest) {
			at = len(rest)
		}
		d.placeInGroup(p.GroupID, append(append(rest[:at:at], ws), rest[at:]...)...)
	}
	d.mu.Unlock()
	reply(true, identity, "", "")
	d.EmitEvent("workspace.moved", map[string]string{"workspace_id": p.WorkspaceID, "group_id": p.GroupID})
}

// placeInGroup rewrites the group's block in the sidebar with the given member order.
// Call with the lock held.
func (d *Demo) placeInGroup(groupID string, order ...*demoWorkspace) {
	out := make([]*demoWorkspace, 0, len(d.workspaces))
	inserted := false
	for _, ws := range d.workspaces {
		if ws.group == groupID {
			if !inserted {
				out = append(out, order...)
				inserted = true
			}
			continue
		}
		out = append(out, ws)
	}
	if !inserted {
		out = append(out, order...)
	}
	d.workspaces = out
}

func (d *Demo) groupRemove(p groupParams, reply ReplyFunc) {
	if p.WorkspaceID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid workspace_id")
		return
	}
	d.mu.Lock()
	ws := d.workspaceByID(p.WorkspaceID)
	if ws == nil || ws.group == "" {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Workspace not in a group")
		return
	}
	ws.group = ""
	d.sortSidebar()
	d.mu.Unlock()
	reply(true, map[string]any{"workspace_id": p.WorkspaceID}, "", "")
	d.EmitEvent("workspace.moved", map[string]string{"workspace_id": p.WorkspaceID})
}

func (d *Demo) groupSetAnchor(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" || p.WorkspaceID == "" {
		reply(false, nil, "invalid_params", "Missing group_id or workspace_id")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	ws := d.workspaceByID(p.WorkspaceID)
	if gi < 0 || ws == nil || ws.group != p.GroupID {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found or workspace not a member")
		return
	}
	d.groups[gi].anchor = ws.id
	d.groups[gi].provenance = "user"
	d.groups[gi].generated = false
	d.sortSidebar()
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, "anchor_workspace_id": ws.id}, "", "")
	d.EmitEvent("workspace.moved", map[string]string{"workspace_id": ws.id, "group_id": p.GroupID})
}

func (d *Demo) groupNewWorkspace(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	if p.Placement != "" && !containsString(groupPlacements, p.Placement) {
		reply(false, nil, "invalid_params", "placement must be one of: afterCurrent, top, end")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	// Like a fresh terminal: no title, the home directory; the clients name it by its directory.
	ws := d.makeWorkspace("", "~", p.GroupID)
	d.workspaces = append(d.workspaces, ws)
	d.sortSidebar()
	if p.Placement == "top" {
		ms := d.members(p.GroupID)
		rest := make([]*demoWorkspace, 0, len(ms))
		for _, m := range ms {
			if m != ws {
				rest = append(rest, m)
			}
		}
		d.placeInGroup(p.GroupID, append(append(rest[:1:1], ws), rest[1:]...)...)
	}
	ref := fmt.Sprintf("workspace:%d", ws.ref)
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, "workspace_id": ws.id, "workspace_ref": ref}, "", "")
	d.EmitEvent("workspace.created", map[string]string{"workspace_id": ws.id, "group_id": p.GroupID})
}

func (d *Demo) groupUngroup(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	g := d.groups[gi]
	members := d.members(g.id)
	if len(members) == 0 && g.pinned {
		d.mu.Unlock()
		reply(false, nil, "invalid_request", "An empty pinned group cannot be ungrouped")
		return
	}
	removed := ""
	if p.RemoveGeneratedAnchor != nil && *p.RemoveGeneratedAnchor && g.generated && len(members) == 1 && members[0].id == g.anchor {
		// The generated anchor was only the group's head: it goes with the group.
		removed = members[0].id
		d.closeLocked(members[0])
		members = nil
	}
	for _, m := range members {
		m.group = ""
	}
	d.groups = append(d.groups[:gi:gi], d.groups[gi+1:]...)
	d.sortSidebar()
	d.mu.Unlock()
	result := map[string]any{"group_id": g.id, "operation": "dissolved", "kept_workspace_count": len(members)}
	if removed != "" {
		result["removed_anchor_workspace_id"] = removed
	}
	reply(true, result, "", "")
	d.EmitEvent("workspace.moved", map[string]string{"group_id": g.id})
}

// closeLocked removes a workspace and its terminals. Call with the lock held.
func (d *Demo) closeLocked(ws *demoWorkspace) {
	kept := make([]*demoWorkspace, 0, len(d.workspaces))
	for _, w := range d.workspaces {
		if w != ws {
			kept = append(kept, w)
		}
	}
	d.workspaces = kept
	for _, t := range ws.terminals {
		delete(d.terminals, t.surfaceID)
	}
	if d.selected == ws.id {
		d.selected = ""
		if len(d.workspaces) > 0 {
			d.selected = d.workspaces[0].id
		}
	}
}

func (d *Demo) groupDelete(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	// Without close_workspaces a delete only dissolves the group, as on the real Mac.
	if p.CloseWorkspaces == nil || !*p.CloseWorkspaces {
		d.groupUngroup(p, reply)
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	g := d.groups[gi]
	members := d.members(g.id)
	for _, m := range members {
		d.closeLocked(m)
	}
	d.groups = append(d.groups[:gi:gi], d.groups[gi+1:]...)
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": g.id, "operation": "closed_workspaces", "closed_workspace_count": len(members)}, "", "")
	d.EmitEvent("workspace.closed", map[string]string{"group_id": g.id})
}

func (d *Demo) groupCreate(p groupParams, reply ReplyFunc) {
	external := p.ExternalID
	if external == "" {
		external = p.IdempotencyKey
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if external != "" {
		for _, g := range d.groups {
			if g.externalID == external {
				reply(true, map[string]any{"group": d.groupPayload(g), "created": false}, "", "")
				return
			}
		}
	}
	children := make([]*demoWorkspace, 0, len(p.ChildWorkspaceIDs))
	var unknown []string
	for _, raw := range p.ChildWorkspaceIDs {
		raw = strings.TrimSpace(raw)
		if raw == "" {
			continue
		}
		ws := d.workspaceByID(raw)
		if ws == nil {
			unknown = append(unknown, raw)
			continue
		}
		children = append(children, ws)
	}
	if len(unknown) > 0 {
		reply(false, nil, "not_found", "Child workspace not found in target window: "+strings.Join(unknown, ", "))
		return
	}
	if len(children) > 0 {
		allAnchors := true
		for _, c := range children {
			if !d.isAnchor(c) {
				allAnchors = false
			}
		}
		if allAnchors {
			reply(false, nil, "invalid_state", "All children are group anchors")
			return
		}
	}
	// The first child that is not another group's anchor becomes the group's (user) anchor.
	anchor := ""
	for _, c := range children {
		if !d.isAnchor(c) {
			anchor = c.id
			break
		}
	}
	g := demoGroup{id: fmt.Sprintf("grp-created-%d", d.created+1), name: p.Name, anchor: anchor, provenance: "user", externalID: external}
	if anchor == "" && len(children) > 0 {
		anchor = children[0].id
		g.anchor = anchor
	}
	d.groups = append(d.groups, g)
	for _, c := range children {
		c.group = g.id
		c.pinned = false
	}
	d.sortSidebar()
	reply(true, map[string]any{"group": d.groupPayload(g), "created": true}, "", "")
	d.EmitEvent("workspace.moved", map[string]string{"group_id": g.id})
}

func (d *Demo) groupSetColor(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	// hex is the key, color its alias; null or absent clears.
	var raw *string
	if p.Hex != nil {
		raw = p.Hex
	} else if p.Color != nil {
		raw = p.Color
	}
	var normalized any
	if raw != nil {
		body := strings.TrimPrefix(strings.TrimSpace(*raw), "#")
		if len(body) != 6 || !isHex(body) {
			reply(false, nil, "invalid_params", "Color must be a 6-digit hex value")
			return
		}
		normalized = "#" + strings.ToUpper(body)
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	d.groups[gi].color = normalized
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, "custom_color": normalized}, "", "")
}

func (d *Demo) groupSetIcon(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	var raw *string
	if p.Symbol != nil {
		raw = p.Symbol
	} else if p.Icon != nil {
		raw = p.Icon
	}
	var normalized any
	if raw != nil && strings.TrimSpace(*raw) != "" {
		normalized = strings.TrimSpace(*raw)
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group not found")
		return
	}
	d.groups[gi].iconSymbol = normalized
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, "icon_symbol": normalized}, "", "")
}

func isHex(s string) bool {
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F') {
			return false
		}
	}
	return true
}

// groupMove puts a group's block before or after another group's, or at a
// position among the groups of its own tier.
func (d *Demo) groupMove(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 || p.BeforeGroupID == "" && p.AfterGroupID == "" && p.ToIndex == nil {
		d.mu.Unlock()
		reply(false, nil, "invalid_params", "Missing or unresolvable target position")
		return
	}
	// Take the block out, then put it back next to the target.
	block := d.members(p.GroupID)
	if len(block) == 0 {
		d.mu.Unlock()
		reply(false, nil, "invalid_params", "Missing or unresolvable target position")
		return
	}
	rest := make([]*demoWorkspace, 0, len(d.workspaces))
	for _, ws := range d.workspaces {
		if ws.group != p.GroupID {
			rest = append(rest, ws)
		}
	}
	target := p.BeforeGroupID
	if target == "" {
		target = p.AfterGroupID
	}
	at := -1
	if target != "" {
		after := p.AfterGroupID != ""
		for i, ws := range rest {
			if ws.group == target {
				at = i
				if after {
					for j := i; j < len(rest) && rest[j].group == target; j++ {
						at = j + 1
					}
				}
				break
			}
		}
	}
	if at < 0 {
		d.mu.Unlock()
		reply(false, nil, "invalid_params", "Missing or unresolvable target position")
		return
	}
	ordered := append(append(append([]*demoWorkspace{}, rest[:at]...), block...), rest[at:]...)
	d.workspaces = ordered
	// The pinned tier still leads, whatever was asked.
	d.sortSidebar()
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID}, "", "")
	d.EmitEvent("workspace.moved", map[string]string{"group_id": p.GroupID})
}

func (d *Demo) groupFocus(p groupParams, reply ReplyFunc) {
	if p.GroupID == "" {
		reply(false, nil, "invalid_params", "Missing or invalid group_id")
		return
	}
	d.mu.Lock()
	gi := d.groupIndex(p.GroupID)
	if gi < 0 {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group or anchor not found")
		return
	}
	anchor := d.workspaceByID(d.groups[gi].anchor)
	if anchor == nil {
		d.mu.Unlock()
		reply(false, nil, "not_found", "Group or anchor not found")
		return
	}
	d.selected = anchor.id
	ref := fmt.Sprintf("workspace:%d", anchor.ref)
	d.mu.Unlock()
	reply(true, map[string]any{"group_id": p.GroupID, "anchor_workspace_id": anchor.id, "anchor_workspace_ref": ref}, "", "")
}
