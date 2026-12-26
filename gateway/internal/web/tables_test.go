package web

import (
	"os"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

// TestWidthTablesMatchNativeApp fails when the web client's character-width
// tables were not regenerated after the native app's tables changed. Run
// tools/gen-width-tables.js to regenerate them.
func TestWidthTablesMatchNativeApp(t *testing.T) {
	const nativeTables = `..\..\..\entry\src\main\ets\core\terminal\CharWidth.ets`
	native, err := os.ReadFile(nativeTables)
	if err != nil {
		t.Skip("native app sources are not available here:", err)
	}
	web, err := files.ReadFile("static/proto.js")
	if err != nil {
		t.Fatal(err)
	}

	arkPair := regexp.MustCompile(`lo:\s*(0x[0-9A-Fa-f]+),\s*hi:\s*(0x[0-9A-Fa-f]+)`)
	jsPair := regexp.MustCompile(`\[(\d+), (\d+)\]`)
	var want, got [][2]int
	for _, m := range arkPair.FindAllStringSubmatch(string(native), -1) {
		lo, _ := strconv.ParseInt(strings.TrimPrefix(m[1], "0x"), 16, 32)
		hi, _ := strconv.ParseInt(strings.TrimPrefix(m[2], "0x"), 16, 32)
		want = append(want, [2]int{int(lo), int(hi)})
	}
	begin := strings.Index(string(web), "// BEGIN WIDTH TABLES")
	end := strings.Index(string(web), "// END WIDTH TABLES")
	if begin < 0 || end < begin {
		t.Fatal("generated table markers are missing from proto.js")
	}
	for _, m := range jsPair.FindAllStringSubmatch(string(web[begin:end]), -1) {
		lo, _ := strconv.Atoi(m[1])
		hi, _ := strconv.Atoi(m[2])
		got = append(got, [2]int{lo, hi})
	}
	if len(want) == 0 {
		t.Fatal("no ranges found in the native tables")
	}
	if len(got) != len(want) {
		t.Fatalf("web client has %d ranges, native app has %d; run tools/gen-width-tables.js", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("range %d differs: web %v, native %v; run tools/gen-width-tables.js", i, got[i], want[i])
		}
	}
}
