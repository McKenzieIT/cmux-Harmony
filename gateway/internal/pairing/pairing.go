// Package pairing encodes the information a phone needs to reach the gateway.
package pairing

import (
	"errors"
	"fmt"
	"net"
	"net/url"
	"sort"
	"strconv"
	"strings"

	qrcode "github.com/skip2/go-qrcode"
)

// Scheme is the custom URL scheme handled by the native phone app.
const Scheme = "cmux-harmony"

// Version is the pairing payload version this gateway emits.
const Version = 1

// Info is the content of a pairing link and QR code.
type Info struct {
	Version int    `json:"v"`
	Host    string `json:"h"`
	Port    int    `json:"p"`
	Token   string `json:"t"`
	Name    string `json:"n,omitempty"`
}

func (i Info) query() url.Values {
	q := url.Values{}
	q.Set("v", strconv.Itoa(i.Version))
	q.Set("t", i.Token)
	if i.Name != "" {
		q.Set("n", i.Name)
	}
	return q
}

// URI renders the native app's pairing link, e.g. cmux-harmony://pair?v=1&h=...&p=...&t=...
func (i Info) URI() string {
	q := url.Values{}
	q.Set("v", strconv.Itoa(i.Version))
	q.Set("h", i.Host)
	q.Set("p", strconv.Itoa(i.Port))
	q.Set("t", i.Token)
	if i.Name != "" {
		q.Set("n", i.Name)
	}
	return (&url.URL{Scheme: Scheme, Host: "pair", RawQuery: q.Encode()}).String()
}

// WebURL is the address that opens the browser client. The token travels in
// the fragment, which browsers never send along with the page request.
func (i Info) WebURL() string {
	u := url.URL{Scheme: "http", Host: net.JoinHostPort(i.Host, strconv.Itoa(i.Port)), Path: "/", Fragment: i.query().Encode()}
	return u.String()
}

// WebSocketURL returns the relay endpoint the phone connects to.
func (i Info) WebSocketURL() string {
	return (&url.URL{Scheme: "ws", Host: net.JoinHostPort(i.Host, strconv.Itoa(i.Port)), Path: "/ws"}).String()
}

// Parse decodes either pairing link: the native app's cmux-harmony://pair?...
// or the browser client's http://host:port/#...
func Parse(s string) (Info, error) {
	u, err := url.Parse(strings.TrimSpace(s))
	if err != nil {
		return Info{}, err
	}
	var q url.Values
	var host, portText string
	switch u.Scheme {
	case Scheme:
		if u.Host != "pair" {
			return Info{}, fmt.Errorf("not a %s pairing link", Scheme)
		}
		q = u.Query()
		host, portText = q.Get("h"), q.Get("p")
	case "http", "https":
		host, portText, err = net.SplitHostPort(u.Host)
		if err != nil {
			return Info{}, errors.New("web pairing link must include the port")
		}
		q, err = url.ParseQuery(u.Fragment)
		if err != nil {
			return Info{}, err
		}
	default:
		return Info{}, fmt.Errorf("not a %s pairing link", Scheme)
	}
	v, err := strconv.Atoi(q.Get("v"))
	if err != nil || v != Version {
		return Info{}, fmt.Errorf("unsupported pairing version %q", q.Get("v"))
	}
	port, err := strconv.Atoi(portText)
	if err != nil || port < 1 || port > 65535 {
		return Info{}, fmt.Errorf("invalid port %q", portText)
	}
	if host == "" {
		return Info{}, errors.New("missing host")
	}
	token := q.Get("t")
	if len(token) < 16 {
		return Info{}, errors.New("token is missing or too short")
	}
	return Info{Version: Version, Host: host, Port: port, Token: token, Name: q.Get("n")}, nil
}

// QR renders the web address as a compact QR code for terminals. Any phone
// camera opens it; the native app accepts the same link.
func (i Info) QR() (string, error) {
	q, err := qrcode.New(i.WebURL(), qrcode.Medium)
	if err != nil {
		return "", err
	}
	return q.ToSmallString(false), nil
}

// LANHosts lists the IPv4 addresses of active non-loopback interfaces, best
// candidate first: private ranges before public, and wired/wireless LAN
// interfaces (en*) before tunnels and virtual adapters.
func LANHosts() ([]string, error) {
	type candidate struct {
		ip     string
		ifName string
		rank   int
	}
	var found []candidate
	ifs, err := net.Interfaces()
	if err != nil {
		return nil, err
	}
	for _, ifi := range ifs {
		if ifi.Flags&net.FlagUp == 0 || ifi.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := ifi.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			netaddr, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			ip := netaddr.IP.To4()
			if ip == nil || ip.IsLoopback() || ip.IsLinkLocalUnicast() {
				continue
			}
			rank := 0
			if !ip.IsPrivate() {
				rank += 10
			}
			if !strings.HasPrefix(ifi.Name, "en") {
				rank++
			}
			found = append(found, candidate{ip: ip.String(), ifName: ifi.Name, rank: rank})
		}
	}
	sort.SliceStable(found, func(x, y int) bool { return found[x].rank < found[y].rank })
	seen := map[string]bool{}
	var hosts []string
	for _, c := range found {
		if !seen[c.ip] {
			seen[c.ip] = true
			hosts = append(hosts, c.ip)
		}
	}
	return hosts, nil
}
