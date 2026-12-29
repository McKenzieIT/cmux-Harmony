package cmuxtest

import (
	"os"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

var arkPair = regexp.MustCompile(`lo:\s*(0x[0-9A-Fa-f]+),\s*hi:\s*(0x[0-9A-Fa-f]+)`)

// nativeTable reads one range table out of the native app's CharWidth.ets.
func nativeTable(t *testing.T, source, name string) []widthRange {
	t.Helper()
	start := strings.Index(source, "const "+name+": Range[] = [")
	if start < 0 {
		t.Fatalf("table %s not found", name)
	}
	end := strings.Index(source[start:], "\n];")
	if end < 0 {
		t.Fatalf("table %s does not end", name)
	}
	var out []widthRange
	for _, m := range arkPair.FindAllStringSubmatch(source[start:start+end], -1) {
		lo, err := strconv.ParseInt(strings.TrimPrefix(m[1], "0x"), 16, 32)
		if err != nil {
			t.Fatal(err)
		}
		hi, err := strconv.ParseInt(strings.TrimPrefix(m[2], "0x"), 16, 32)
		if err != nil {
			t.Fatal(err)
		}
		out = append(out, widthRange{rune(lo), rune(hi)})
	}
	if len(out) == 0 {
		t.Fatalf("no ranges in table %s", name)
	}
	return out
}

// TestWidthTablesMatchNativeApp fails when widths_gen.go was not regenerated
// after the native app's tables changed. Run gateway/internal/web/tools/gen-width-tables.js.
func TestWidthTablesMatchNativeApp(t *testing.T) {
	raw, err := os.ReadFile(`../../../entry/src/main/ets/core/terminal/CharWidth.ets`)
	if err != nil {
		t.Skip("native app sources are not available here:", err)
	}
	source := string(raw)
	for _, tc := range []struct {
		name string
		have []widthRange
	}{
		{"ZERO_WIDTH", zeroWidthRanges[:]},
		{"WIDE", wideRanges[:]},
	} {
		want := nativeTable(t, source, tc.name)
		if len(want) != len(tc.have) {
			t.Fatalf("%s: fake cmux has %d ranges, native app has %d; run gen-width-tables.js", tc.name, len(tc.have), len(want))
		}
		for i := range want {
			if want[i] != tc.have[i] {
				t.Fatalf("%s range %d differs: fake cmux %v, native app %v; run gen-width-tables.js", tc.name, i, tc.have[i], want[i])
			}
		}
	}
}

// The same spot checks the clients' unit tests make: the fake cmux and the
// clients must agree on every character the demo grids use.
func TestCharWidthAgreesWithTheClients(t *testing.T) {
	for _, tc := range []struct {
		r    rune
		want int
	}{
		{'a', 1}, {'中', 2}, {'　', 2}, {0x1F600, 2}, {0x0301, 0}, {0xFE0F, 0}, {0x200D, 0},
		{'│', 1}, {'─', 1}, {'❯', 1}, {'✔', 1}, {'✖', 1}, {'⚠', 1}, {'⏱', 1}, {'🚀', 2}, {'✅', 2},
	} {
		if got := charWidth(tc.r); got != tc.want {
			t.Errorf("U+%04X: width %d, clients say %d", tc.r, got, tc.want)
		}
	}
	if w := demoWidth("中文"); w != 4 {
		t.Errorf("中文 = %d cells, want 4", w)
	}
	if s := demoTruncate("a中文b", 3); s != "a中" {
		t.Errorf("demoTruncate(a中文b, 3) = %q, want %q", s, "a中")
	}
}
