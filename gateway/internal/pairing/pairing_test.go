package pairing

import (
	"strings"
	"testing"
)

func TestURIRoundTrip(t *testing.T) {
	in := Info{Version: Version, Host: "192.168.1.20", Port: 9477, Token: "abc123abc123abc123", Name: "McKenzie 的 Mac"}
	uri := in.URI()
	if !strings.HasPrefix(uri, "cmux-harmony://pair?") {
		t.Fatalf("unexpected link: %s", uri)
	}
	out, err := Parse(uri)
	if err != nil {
		t.Fatalf("parse %s: %v", uri, err)
	}
	if out != in {
		t.Fatalf("round trip changed the payload: %+v vs %+v", out, in)
	}
}

func TestWebSocketURL(t *testing.T) {
	in := Info{Host: "192.168.1.20", Port: 9477}
	if got := in.WebSocketURL(); got != "ws://192.168.1.20:9477/ws" {
		t.Fatalf("WebSocketURL = %s", got)
	}
}

func TestParseRejectsBadLinks(t *testing.T) {
	cases := map[string]string{
		"other scheme":  "https://example.com/pair?v=1&h=1.2.3.4&p=1&t=abcdefghijklmnop",
		"other host":    "cmux-harmony://other?v=1&h=1.2.3.4&p=1&t=abcdefghijklmnop",
		"bad version":   "cmux-harmony://pair?v=2&h=1.2.3.4&p=1&t=abcdefghijklmnop",
		"missing host":  "cmux-harmony://pair?v=1&p=1&t=abcdefghijklmnop",
		"bad port":      "cmux-harmony://pair?v=1&h=1.2.3.4&p=x&t=abcdefghijklmnop",
		"short token":   "cmux-harmony://pair?v=1&h=1.2.3.4&p=1&t=short",
		"missing token": "cmux-harmony://pair?v=1&h=1.2.3.4&p=1",
		"not a link":    "hello there",
	}
	for name, s := range cases {
		if _, err := Parse(s); err == nil {
			t.Errorf("%s should be rejected: %s", name, s)
		}
	}
}

func TestQRIsRendered(t *testing.T) {
	qr, err := Info{Version: Version, Host: "192.168.1.20", Port: 9477, Token: "abc123abc123abc123"}.QR()
	if err != nil || !strings.Contains(qr, "█") {
		t.Fatalf("QR not rendered: %v\n%s", err, qr)
	}
}

func TestLANHosts(t *testing.T) {
	hosts, err := LANHosts()
	if err != nil {
		t.Fatal(err)
	}
	for _, h := range hosts {
		if strings.HasPrefix(h, "127.") {
			t.Fatalf("loopback must not be advertised: %v", hosts)
		}
	}
}
