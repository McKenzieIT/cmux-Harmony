package web

import (
	"os/exec"
	"path/filepath"
	"testing"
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
	cmd := exec.Command(node, "--test", files[0])
	cmd.Args = append([]string{node, "--test"}, files...)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("node --test failed: %v\n%s", err, out)
	}
}
