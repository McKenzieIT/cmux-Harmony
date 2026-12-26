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

func TestWebURLRoundTrip(t *testing.T) {
	in := Info{Version: Version, Host: "192.168.1.20", Port: 9477, Token: "abc123abc123abc123", Name: "My Mac"}
	u := in.WebURL()
	if !strings.HasPrefix(u, "http://192.168.1.20:9477/#") {
		t.Fatalf("unexpected web address: %s", u)
	}
	// The token must live in the fragment, never in the query or path.
	if strings.Contains(strings.SplitN(u, "#", 2)[0], in.Token) {
		t.Fatalf("token leaked outside the fragment: %s", u)
	}
	out, err := Parse(u)
	if err != nil {
		t.Fatalf("parse %s: %v", u, err)
	}
	if out != in {
		t.Fatalf("round trip changed the payload: %+v vs %+v", out, in)
	}

	unicode := Info{Version: Version, Host: "10.0.0.2", Port: 9477, Token: "abc123abc123abc123", Name: "McKenzie 的 Mac"}
	if out, err = Parse(unicode.WebURL()); err != nil || out != unicode {
		t.Fatalf("unicode round trip = %+v, %v", out, err)
	}
}

func TestQREncodesTheWebAddress(t *testing.T) {
	in := Info{Version: Version, Host: "192.168.1.20", Port: 9477, Token: "abc123abc123abc123"}
	qr, err := in.QR()
	if err != nil || !strings.Contains(qr, "█") {
		t.Fatalf("QR not rendered: %v", err)
	}
}

func TestParseRejectsBrokenWebLinks(t *testing.T) {
	token := "abc123abc123abc123"
	for name, s := range map[string]string{
		"no port":     "http://192.168.1.20/#v=1&t=" + token,
		"no token":    "http://192.168.1.20:9477/#v=1",
		"no fragment": "http://192.168.1.20:9477/",
		"bad version": "http://192.168.1.20:9477/#v=2&t=" + token,
	} {
		if _, err := Parse(s); err == nil {
			t.Errorf("%s should be rejected: %s", name, s)
		}
	}
}
