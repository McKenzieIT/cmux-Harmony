package cmuxtest

import (
	"encoding/json"
	"strings"
	"testing"
)

// TestDemoWorkspaceGroups: the workspace.group.* verbs answer in the shapes of
// the local control socket (cmux v0.65.2.2 ControlCommandCoordinator+WorkspaceGroup
// and +WorkspaceGroupRemoval), and the sidebar keeps its invariants after each
// change: members together behind their anchor, the pinned tier in front.
func TestDemoWorkspaceGroups(t *testing.T) {
	d := NewDemo()
	defer d.Close()
	list := d.handlers["mobile.workspace.list"]
	// The dispatcher reads the method off the request, as the real one does.
	call := func(verb string, params map[string]any) (bool, map[string]any, string) {
		t.Helper()
		encoded, err := json.Marshal(params)
		if err != nil {
			t.Fatal(err)
		}
		var ok bool
		var result map[string]any
		var code string
		d.handlers["workspace.group."+verb](Request{Method: "workspace.group." + verb, Params: encoded}, func(o bool, res any, c, _ string) {
			ok = o
			if res != nil {
				result, _ = res.(map[string]any)
			}
			code = c
		})
		return ok, result, code
	}
	must := func(verb string, params map[string]any) map[string]any {
		t.Helper()
		ok, res, code := call(verb, params)
		if !ok {
			t.Fatalf("workspace.group.%s %v failed: %s", verb, params, code)
		}
		return res
	}
	mustFail := func(verb string, params map[string]any, code string) {
		t.Helper()
		ok, _, got := call(verb, params)
		if ok || got != code {
			t.Fatalf("workspace.group.%s %v: got ok=%v code=%s, want %s", verb, params, ok, got, code)
		}
	}
	group := func(id string) map[string]any {
		t.Helper()
		for _, g := range demoList(t, list)["groups"].([]any) {
			if m := g.(map[string]any); m["id"] == id {
				return m
			}
		}
		t.Fatalf("group %s not listed", id)
		return nil
	}

	// Rename: {group_id, name}; the list shows the new name.
	if res := must("rename", map[string]any{"group_id": "grp-lab", "name": "实验室"}); res["name"] != "实验室" || res["group_id"] != "grp-lab" {
		t.Fatalf("rename result: %v", res)
	}
	if group("grp-lab")["name"] != "实验室" {
		t.Fatal("the renamed group should show its new name")
	}
	mustFail("rename", map[string]any{"group_id": "grp-lab"}, "invalid_params")
	mustFail("rename", map[string]any{"group_id": "nope", "name": "x"}, "not_found")

	// Collapse / expand set the Mac's own state; the mobile list carries it.
	if res := must("collapse", map[string]any{"group_id": "grp-harmony"}); res["is_collapsed"] != true {
		t.Fatalf("collapse result: %v", res)
	}
	if group("grp-harmony")["is_collapsed"] != true {
		t.Fatal("collapse should reach the list")
	}
	must("expand", map[string]any{"group_id": "grp-harmony"})

	// Unpinning the pinned group moves it behind the pinned rows, its members with it.
	if res := must("unpin", map[string]any{"group_id": "grp-work"}); res["is_pinned"] != false {
		t.Fatalf("unpin result: %v", res)
	}
	if titles := demoTitles(t, list); titles[0] != "临时" || titles[1] != "工作" {
		t.Fatalf("after the unpin the pinned ungrouped row should lead, got %v", titles)
	}
	if group("grp-work")["is_pinned"] != false {
		t.Fatal("unpin should reach the list")
	}
	must("pin", map[string]any{"group_id": "grp-work"})
	// Back in the pinned tier, behind the row that was already there (as moveToTier does for rows).
	if titles := demoTitles(t, list); titles[0] != "临时" || titles[1] != "工作" {
		t.Fatalf("pinning puts the group back in the pinned tier, got %v", titles)
	}

	// Adding a workspace to a group: the row moves under the group; an anchor of
	// another group cannot be added (invalid_state); a bad placement is invalid_params.
	if res := must("add", map[string]any{"group_id": "grp-harmony", "workspace_id": "ws-scratch"}); res["workspace_id"] != "ws-scratch" || res["group_id"] != "grp-harmony" {
		t.Fatalf("add result: %v", res)
	}
	if row := demoWorkspaceRow(t, list, "ws-scratch"); row["group_id"] != "grp-harmony" {
		t.Fatalf("the added workspace should be in the group, got %v", row["group_id"])
	}
	members := group("grp-harmony")["member_workspace_ids"].([]string)
	if len(members) != 3 || members[0] != "ws-harmony" {
		t.Fatalf("the group should list the anchor first then its members, got %v", members)
	}
	mustFail("add", map[string]any{"group_id": "grp-work", "workspace_id": "ws-harmony"}, "invalid_state")
	mustFail("add", map[string]any{"group_id": "grp-harmony", "workspace_id": "ws-wait", "placement": "middle"}, "invalid_params")
	mustFail("add", map[string]any{"group_id": "nope", "workspace_id": "ws-wait"}, "not_found")

	// Removing a member puts it back among the ungrouped rows; the anchor is
	// handed on when the anchor leaves.
	if res := must("remove", map[string]any{"workspace_id": "ws-scratch"}); res["workspace_id"] != "ws-scratch" {
		t.Fatalf("remove result: %v", res)
	}
	if row := demoWorkspaceRow(t, list, "ws-scratch"); row["group_id"] != nil {
		t.Fatalf("the removed workspace should be ungrouped, got %v", row["group_id"])
	}
	mustFail("remove", map[string]any{"workspace_id": "ws-scratch"}, "not_found")
	must("remove", map[string]any{"workspace_id": "ws-harmony"})
	if group("grp-harmony")["anchor_workspace_id"] != "ws-harmony-web" {
		t.Fatalf("after the anchor left, the first member should anchor the group, got %v", group("grp-harmony"))
	}

	// Setting the anchor: a member only; the provenance becomes the user's.
	must("add", map[string]any{"group_id": "grp-harmony", "workspace_id": "ws-wait"})
	if res := must("set_anchor", map[string]any{"group_id": "grp-harmony", "workspace_id": "ws-wait"}); res["anchor_workspace_id"] != "ws-wait" {
		t.Fatalf("set_anchor result: %v", res)
	}
	if g := group("grp-harmony"); g["anchor_workspace_id"] != "ws-wait" || g["anchor_workspace_provenance"] != "user" {
		t.Fatalf("the new anchor should be listed with user provenance, got %v", g)
	}
	mustFail("set_anchor", map[string]any{"group_id": "grp-harmony", "workspace_id": "ws-db"}, "not_found")

	// A new workspace in the group is listed as a member.
	res := must("new_workspace", map[string]any{"group_id": "grp-work"})
	created, _ := res["workspace_id"].(string)
	if created == "" || !strings.HasPrefix(res["workspace_ref"].(string), "workspace:") {
		t.Fatalf("new_workspace result: %v", res)
	}
	if row := demoWorkspaceRow(t, list, created); row["group_id"] != "grp-work" {
		t.Fatalf("the new workspace should be in the group, got %v", row["group_id"])
	}
	mustFail("new_workspace", map[string]any{"group_id": "nope"}, "not_found")

	// Ungroup dissolves the group and keeps its workspaces as ungrouped rows;
	// an empty pinned group cannot be ungrouped.
	if res := must("ungroup", map[string]any{"group_id": "grp-harmony"}); res["operation"] != "dissolved" || res["kept_workspace_count"] != 2 {
		t.Fatalf("ungroup result: %v", res)
	}
	if row := demoWorkspaceRow(t, list, "ws-wait"); row["group_id"] != nil {
		t.Fatal("an ungrouped member should be an ungrouped row")
	}
	must("pin", map[string]any{"group_id": "grp-archive"})
	mustFail("ungroup", map[string]any{"group_id": "grp-archive"}, "invalid_request")
	must("unpin", map[string]any{"group_id": "grp-archive"})

	// Create from children: the first child that is not another group's anchor
	// becomes the anchor; an external_id makes a repeat a no-op; unknown
	// children and all-anchor children are refused.
	res = must("create", map[string]any{"name": "临时组", "child_workspace_ids": []string{"ws-wait", "ws-db"}, "external_id": "ext-1"})
	g, _ := res["group"].(map[string]any)
	if res["created"] != true || g["id"] == "" || g["anchor_workspace_id"] != "ws-wait" || g["member_count"] != 2 {
		t.Fatalf("create result: %v", res)
	}
	createdGroup, _ := g["id"].(string)
	if row := demoWorkspaceRow(t, list, "ws-db"); row["group_id"] != createdGroup {
		t.Fatalf("the child should be in the new group, got %v", row["group_id"])
	}
	if res := must("create", map[string]any{"name": "临时组", "child_workspace_ids": []string{"ws-wait"}, "external_id": "ext-1"}); res["created"] != false {
		t.Fatalf("a repeated external_id should return the existing group, got %v", res)
	}
	mustFail("create", map[string]any{"name": "x", "child_workspace_ids": []string{"ws-nope"}}, "not_found")
	mustFail("create", map[string]any{"name": "x", "child_workspace_ids": []string{"ws-anchor-work"}}, "invalid_state")

	// List carries the full payload with refs and member_count, in sidebar order.
	ok, listed, code := call("list", nil)
	if !ok {
		t.Fatalf("list failed: %s", code)
	}
	groups := listed["groups"].([]any)
	if len(groups) == 0 {
		t.Fatal("list should carry the groups")
	}
	first := groups[0].(map[string]any)
	for _, key := range []string{"id", "ref", "name", "is_collapsed", "is_pinned", "anchor_workspace_id", "anchor_workspace_ref", "is_empty", "custom_color", "icon_symbol", "member_workspace_ids", "member_workspace_refs", "member_count", "anchor_workspace_provenance", "anchor_workspace_is_generated"} {
		if _, has := first[key]; !has {
			t.Fatalf("workspace.group.list rows lack %q: %v", key, first)
		}
	}

	// Color and icon: hex/color and symbol/icon keys, null clears.
	if res := must("set_color", map[string]any{"group_id": createdGroup, "hex": "ff8800"}); res["custom_color"] != "#FF8800" {
		t.Fatalf("set_color result: %v", res)
	}
	mustFail("set_color", map[string]any{"group_id": createdGroup, "color": "orange"}, "invalid_params")
	if res := must("set_icon", map[string]any{"group_id": createdGroup, "symbol": "star"}); res["icon_symbol"] != "star" {
		t.Fatalf("set_icon result: %v", res)
	}

	// Move: before another group (the pinned tier still leads); focus selects the anchor.
	if res := must("move", map[string]any{"group_id": createdGroup, "before_group_id": "grp-work"}); res["group_id"] != createdGroup {
		t.Fatalf("move result: %v", res)
	}
	if titles := demoTitles(t, list); titles[0] != "工作" {
		t.Fatalf("a pinned group still leads after another moved before it, got %v", titles)
	}
	mustFail("move", map[string]any{"group_id": createdGroup}, "invalid_params")
	if res := must("focus", map[string]any{"group_id": createdGroup}); res["anchor_workspace_id"] != "ws-wait" {
		t.Fatalf("focus result: %v", res)
	}
	if row := demoWorkspaceRow(t, list, "ws-wait"); row["is_selected"] != true {
		t.Fatal("focus should select the anchor")
	}

	// Delete without close_workspaces only dissolves; with it the members are closed.
	if res := must("delete", map[string]any{"group_id": "grp-lab"}); res["operation"] != "dissolved" || res["kept_workspace_count"] != 2 {
		t.Fatalf("delete without close_workspaces should dissolve, got %v", res)
	}
	if row := demoWorkspaceRow(t, list, "ws-play"); row == nil {
		t.Fatal("a dissolved group keeps its workspaces")
	}
	must("add", map[string]any{"group_id": "grp-work", "workspace_id": "ws-play"})
	if res := must("delete", map[string]any{"group_id": "grp-work", "close_workspaces": true}); res["operation"] != "closed_workspaces" || res["closed_workspace_count"] != 6 {
		t.Fatalf("delete with close_workspaces should close the members, got %v", res)
	}
	if demoWorkspaceRow(t, list, "ws-play") != nil || demoWorkspaceRow(t, list, "ws-api") != nil {
		t.Fatal("the closed members should be gone")
	}
	mustFail("delete", map[string]any{"group_id": "grp-work", "close_workspaces": true}, "not_found")
}
