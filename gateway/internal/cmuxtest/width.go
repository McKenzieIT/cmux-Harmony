package cmuxtest

import (
	"sort"
	"strings"
)

// charWidth is how many terminal cells a code point takes, by the same rules
// the clients use (the native app's CharWidth.ets, mirrored in widths_gen.go):
// 0 for combining marks and joiners that attach to the previous cell, 2 for
// East Asian wide and fullwidth characters, 1 otherwise. The fake cmux places
// spans with it so a grid's columns line up with what the clients measure.
func charWidth(r rune) int {
	if inRanges(zeroWidthRanges[:], r) {
		return 0
	}
	if inRanges(wideRanges[:], r) {
		return 2
	}
	return 1
}

func inRanges(table []widthRange, r rune) bool {
	i := sort.Search(len(table), func(i int) bool { return table[i].hi >= r })
	return i < len(table) && table[i].lo <= r
}

// demoWidth counts the terminal cells a string takes.
func demoWidth(text string) int {
	w := 0
	for _, r := range text {
		w += charWidth(r)
	}
	return w
}

// demoTruncate shortens text to at most cols cells, keeping whole characters.
func demoTruncate(text string, cols int) string {
	if cols <= 0 {
		return ""
	}
	var b strings.Builder
	width := 0
	for _, r := range text {
		w := charWidth(r)
		if width+w > cols {
			break
		}
		b.WriteRune(r)
		width += w
	}
	return b.String()
}
