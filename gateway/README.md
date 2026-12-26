# cmux-harmony-gateway

A small Go program that runs on the Mac and lets the **cmux Harmony** phone app
talk to [cmux](https://github.com/manaflow-ai/cmux) over the LAN.

cmux's local control socket only accepts connections from the Mac itself, and
the official mobile channel (used by the iOS app) needs a cmux account and
cmux's relays. The gateway is the thin bridge in between: it keeps two
connections to the control socket and exposes them as one WebSocket.

```
phone  ── ws:// + bearer token ──►  gateway  ── unix socket, JSON lines ──►  cmux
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

`run` prints a QR code. Open cmux Harmony on the phone and scan it. The same
screen shows the address, port and token for typing them in by hand.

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
- Phones authenticate with `Authorization: Bearer <token>`; the token is
  compared in constant time. Traffic on the LAN is **not encrypted** (see the
  main README).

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

## Build

```sh
go test ./...      # needs no Mac: an in-process fake cmux is used
./build.sh         # dist/cmux-harmony-gateway-darwin-{arm64,amd64}
./checksums.sh     # dist/SHA256SUMS
```

Cross-compiling needs only Go (1.23 or later); no cgo, no macOS SDK.

## License

GPL-3.0-or-later, see the repository's LICENSE.
