package web

import (
	"context"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

// TestJavaScriptLogic runs the browser client's DOM-free unit tests with
// Node's built-in test runner, so `go test ./...` covers the web client too.
func TestJavaScriptLogic(t *testing.T) {
	node, err := exec.LookPath("node")
	if err != nil {
		t.Skip("node is not installed; skipping the JavaScript unit tests")
	}
	files, err := filepath.Glob(filepath.Join("js_tests", "*.test.js"))
	if err != nil || len(files) == 0 {
		t.Fatalf("no JavaScript test files found: %v", err)
	}
	// The suite takes a second; a node that hangs (seen once right after a
	// reboot) must not hold the whole run until the package timeout.
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, node, "--test", files[0])
	cmd.Args = append([]string{node, "--test"}, files...)
	out, err := cmd.CombinedOutput()
	if ctx.Err() != nil {
		t.Fatalf("node --test did not finish in two minutes:\n%s", out)
	}
	if err != nil {
		t.Fatalf("node --test failed: %v\n%s", err, out)
	}
}
