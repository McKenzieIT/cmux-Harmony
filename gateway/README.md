# cmux-harmony-gateway

A small Go program that runs on the Mac and lets phones talk to
[cmux](https://github.com/manaflow-ai/cmux) over the LAN. It serves two
clients:

- the **web client**, a page built into the gateway that any phone browser can
  open (scan the QR code), and
- the **cmux Harmony** native HarmonyOS app.

cmux's local control socket only accepts connections from the Mac itself, and
the official mobile channel (used by the iOS app) needs a cmux account and
cmux's relays. The gateway is the thin bridge in between: it keeps two
connections to the control socket and exposes them over WebSocket and HTTP.

```
phone  ── ws:// + token ──►  gateway  ── unix socket, JSON lines ──►  cmux
   └── http://mac:9477/  ──►  (web client)
```

## Requirements

- macOS 14 or later, cmux 0.65.x (stable channel)
- In cmux: **Settings → Automation → Socket control mode → Automation mode**
  (the default, "cmux processes only", refuses every other process)

## Install

Download the binary for your Mac from the repository's Releases
(`…-darwin-arm64` for Apple silicon, `…-darwin-amd64` for Intel), or:

```sh
curl -fsSL https://raw.githubusercontent.com/McKenzieIT/cmux-Harmony/main/gateway/install.sh | sh
```

Binaries are not notarized. If macOS complains when you start it, run
`xattr -d com.apple.quarantine ./cmux-harmony-gateway` once.

## Use

```sh
cmux-harmony-gateway run          # serve phones and print the pairing QR code
cmux-harmony-gateway pair         # print the QR code again (also --json)
cmux-harmony-gateway status       # is the socket there, does cmux answer?
cmux-harmony-gateway token        # show the pairing token (--rotate replaces it)
cmux-harmony-gateway service install | restart | status | uninstall   # launchd
```

`run` prints a QR code. Scan it with any phone camera: the browser opens the
web client at `http://<mac>:9477/`, reads the token from the link and pairs.
The native app accepts the same code. The same screen shows the address, port
and token for typing them in by hand, plus the app-only link
(`cmux-harmony://pair?…`).

Settings live in `~/Library/Application Support/cmux-harmony/gateway.json`
(the token is generated on first run). Flags override the file:

| flag | meaning |
| --- | --- |
| `--listen host:port` | where to serve, default `0.0.0.0:9477` |
| `--cmux-socket PATH` | explicit control socket instead of auto-detection |
| `--cmux-password PW` | password for cmux's Password mode (or `CMUX_HARMONY_CMUX_PASSWORD`) |
| `--advertise-host IP` | address phones are told to use, when several exist |
| `--name NAME` | Mac name shown on the phone |
| `--no-qr` | skip the QR code |
| `--log-level` | `debug`, `info`, `warn`, `error` |

## How it works

- Two connections to cmux: one for requests (multiplexed by id, so several
  phones can share it), one for `events.stream`, which monopolises its socket.
- Both reconnect with backoff. The event stream resumes after the last seq it
  saw.
- On every connect it calls `mobile.host.status`. If cmux refuses (wrong socket
  mode), the gateway says so in its log and in the frames it sends to phones.
- Requests from phones are relayed untouched; responses come back with the
  phone's own request id. Requests that arrive while cmux is down are answered
  immediately with `gateway_upstream_down` instead of hanging.
- Phones authenticate with the token. Native apps send
  `Authorization: Bearer <token>`; browsers cannot set headers on a WebSocket
  handshake, so the web client passes `?token=` on the socket URL. Either way
  the comparison is constant-time. Traffic on the LAN is **not encrypted** (see
  the main README).

### The web client

`GET /` serves a static single-page app from files embedded in the binary
(`internal/web/static`): connection, workspace list, terminal canvas, approvals.
The pairing link carries the token in the URL fragment
(`http://mac:9477/#v=1&t=…&n=…`), which browsers never send with the page
request; the page stores it in `localStorage` and removes it from the address
bar. A manifest and icons are included so the page can be added to the home
screen. The page and the native app share the same design; the DOM-free logic
lives in `proto.js` and has unit tests under `js_tests/`.

### Frames between phone and gateway

Text frames, one JSON object each.

| direction | frame |
| --- | --- |
| phone → gateway | `{"id":7,"method":"mobile.workspace.list","params":{}}` |
| gateway → phone | `{"id":7,"ok":true,"result":{…}}` or `{"id":7,"ok":false,"error":{"code","message"}}` |
| gateway → phone | `{"type":"gateway","event":"hello","data":{status}}` — first frame after connecting |
| gateway → phone | `{"type":"gateway","event":"upstream_state","data":{"rpc_connected","events_connected","refused","hint",…}}` |
| gateway → phone | `{"type":"event",…}` — cmux `events.stream` lines, forwarded verbatim |

Gateway-internal methods: `gateway.status` (version, protocol, upstream state,
raw host status) and `gateway.ping`.

Error codes added by the gateway: `gateway_bad_request`, `gateway_unknown_method`,
`gateway_upstream_down`, `gateway_upstream_closed`, `gateway_timeout`,
`gateway_shutdown`. Everything else is cmux's own error.

## Build and test

```sh
go test ./...      # Go tests + the web client's JavaScript tests (needs Node; skipped otherwise)
./build.sh         # dist/cmux-harmony-gateway-darwin-{arm64,amd64}
./checksums.sh     # dist/SHA256SUMS
```

Cross-compiling needs only Go (1.23 or later); no cgo, no macOS SDK. The Go
tests run against an in-process fake cmux (`internal/cmuxtest`), so no Mac is
needed.

To try the clients by hand without a Mac, run the gateway against the demo
fake, then open the address it prints in a browser:

```sh
go test -count=1 -tags manual -run TestManualServe ./internal/relay -v -timeout 30m
# OPEN http://127.0.0.1:9477/#v=1&t=demo-token-0123456789abcdef&n=Demo+Mac
```

It stops after 25 minutes, or when the file named by `CMUX_DEMO_STOP_FILE`
appears.

To check the clients against a **real** cmux (the gateway running on a Mac,
this machine on the same LAN), use the read-only probe from the repository
root; it never types, selects, resizes or answers anything:

```sh
CMUX_HARMONY_HOST=<mac> CMUX_HARMONY_PORT=9477 CMUX_HARMONY_TOKEN=<token> \
  node tools/live-probe.js --capture /tmp/capture.json
node tools/run-native-tests.js --capture /tmp/capture.json   # the native app's decoders on the same frames
```

## License

GPL-3.0-or-later, see the repository's LICENSE.
