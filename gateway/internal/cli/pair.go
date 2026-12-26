package cli

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/config"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/pairing"
)

type pairOutput struct {
	WebURL       string   `json:"web_url"`
	URI          string   `json:"uri"`
	WebSocketURL string   `json:"ws_url"`
	Host         string   `json:"host"`
	Port         int      `json:"port"`
	Token        string   `json:"token"`
	Name         string   `json:"name"`
	Hosts        []string `json:"hosts"`
}

func (e *env) pairCmd(args []string) error {
	fs := e.flagSet("pair")
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	listen := fs.String("listen", cfg.Listen, "host:port the gateway serves on (only the port is used)")
	advertise := fs.String("advertise-host", cfg.AdvertiseHost, "IP or host name phones should connect to")
	name := fs.String("name", cfg.Name, "Mac name shown on the phone")
	asJSON := fs.Bool("json", false, "print machine-readable JSON")
	if err := parse(fs, args); err != nil {
		return err
	}
	token, err := cfg.EnsureToken()
	if err != nil {
		return err
	}
	_, port, err := splitListen(*listen)
	if err != nil {
		return err
	}
	host, hosts, err := pickHost(*advertise)
	if err != nil {
		return err
	}
	if *name == "" {
		*name = hostName()
	}
	info := pairing.Info{Version: pairing.Version, Host: host, Port: port, Token: token, Name: *name}

	if *asJSON {
		return json.NewEncoder(e.stdout).Encode(pairOutput{
			WebURL:       info.WebURL(),
			URI:          info.URI(),
			WebSocketURL: info.WebSocketURL(),
			Host:         info.Host,
			Port:         info.Port,
			Token:        info.Token,
			Name:         info.Name,
			Hosts:        hosts,
		})
	}
	e.printPairing(info, hosts)
	fmt.Fprintln(e.stdout, "Anyone with this token can drive cmux on this Mac. Keep it private.")
	fmt.Fprintln(e.stdout, "Make sure the gateway is running: cmux-harmony-gateway run")
	return nil
}

func (e *env) printPairing(info pairing.Info, hosts []string) {
	fmt.Fprintln(e.stdout)
	fmt.Fprintln(e.stdout, "Scan this code with any phone camera to open the web client,")
	fmt.Fprintln(e.stdout, "or with the cmux Harmony app:")
	fmt.Fprintln(e.stdout)
	if qr, err := info.QR(); err == nil {
		fmt.Fprintln(e.stdout, qr)
	} else {
		fmt.Fprintln(e.stdout, "  (cannot render the QR code:", err, ")")
	}
	fmt.Fprintf(e.stdout, "  Web address    %s\n", info.WebURL())
	fmt.Fprintf(e.stdout, "  App link       %s\n", info.URI())
	fmt.Fprintf(e.stdout, "  Manual entry   %s:%d\n", info.Host, info.Port)
	fmt.Fprintf(e.stdout, "                 token %s\n", info.Token)
	if len(hosts) > 1 {
		fmt.Fprintf(e.stdout, "  Other addresses on this Mac: %s\n", strings.Join(hosts[1:], ", "))
	}
	fmt.Fprintln(e.stdout)
}

func (e *env) tokenCmd(args []string) error {
	fs := e.flagSet("token")
	rotate := fs.Bool("rotate", false, "replace the token (paired phones must pair again)")
	if err := parse(fs, args); err != nil {
		return err
	}
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	if *rotate {
		cfg.Token = config.NewToken()
		if err := cfg.Save(); err != nil {
			return err
		}
		fmt.Fprintln(e.stderr, "token replaced; restart the gateway if it is running")
	} else if _, err := cfg.EnsureToken(); err != nil {
		return err
	}
	fmt.Fprintln(e.stdout, cfg.Token)
	return nil
}

var errNoServiceArg = errors.New("usage: service install | uninstall | restart | status")
