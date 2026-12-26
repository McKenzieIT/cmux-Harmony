# cmux Harmony

[中文](README.md)

An unofficial native **HarmonyOS** companion for **cmux**: see the workspaces and terminal screens of the cmux on your Mac, answer your coding agents' approval prompts, and type into their terminals — from your phone.

> Not affiliated with the cmux team (Manaflow). Protocol definitions are ported from the open-source [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux).

**Status: work in progress.** The first version (pairing, workspaces, terminal, approvals) is written and unit-tested, but has not been run on a device yet — DevEco Studio is not installed on the development machine. See "Current state" below.

## How it works

```
HarmonyOS phone                 LAN                    Mac
┌──────────────────┐  WebSocket + token   ┌──────────────────────┐             ┌──────────────┐
│  cmux Harmony    │ ───────────────────► │ cmux-harmony-gateway │ Unix socket │     cmux     │
│  (ArkTS / ArkUI) │ ◄─────────────────── │  (single Go binary)  │ ◄─────────► │ control socket│
└──────────────────┘                      └──────────────────────┘             └──────────────┘
```

cmux's iOS app connects through a cmux account, cloud-issued pairing grants and relay servers. The control socket cmux exposes to its own machine cannot be reached from other devices. So a tiny gateway runs on the Mac and relays that socket over the LAN. It does not modify cmux and does not depend on cmux's cloud. Details in [docs/architecture.md](docs/architecture.md) (Chinese).

## Features

**First version (implemented, not yet verified on a device)**

- Pair by scanning a QR code, or by typing the address and token
- Workspace list: title, unread count, pinned, last activity, preview; pull to refresh
- Terminal screen rendered from the character grid cmux returns, including CJK and emoji; zoom; switch between terminals
- Send text (bracketed paste + submit) and keys such as Esc / Ctrl-C / Tab / arrows
- Approvals: permission requests (allow once / always / all / deny), answer questions, exit plan mode

**Planned**

- Switch, create, close, rename and pin workspaces; todo lists and notifications
- `wss://` encryption, mDNS auto-discovery of the gateway
- Adapter for cmux 2.0 (cmux-next)

**Not supported**: background notifications (HarmonyOS restricts background connections heavily), remote access, chat history, change summaries, attachment uploads. Reasons in [docs/protocol.md](docs/protocol.md) (Chinese).

## Requirements

| | |
| --- | --- |
| Mac | macOS 14 or later; cmux **stable 0.65.x** (checked against the v0.65.2.2 source; 2.0 / cmux-next uses a different interface and is not supported yet) |
| Phone | HarmonyOS **7.0** (API 26); other versions are not targeted yet |
| Development | DevEco Studio 26.0.1; Go 1.23 or later to build the gateway |

## Quick start

### 1. On the Mac

1. In cmux: Settings → Automation → **Socket control mode** → **Automation mode**. The default, "cmux processes only", refuses the gateway.
2. Get the gateway from this repository's [Releases](../../releases) (`cmux-harmony-gateway-darwin-arm64` for Apple silicon, `…-amd64` for Intel), or:
   ```sh
   curl -fsSL https://raw.githubusercontent.com/McKenzieIT/cmux-Harmony/main/gateway/install.sh | sh
   ```
3. Run it:
   ```sh
   ./cmux-harmony-gateway run
   ```
   It prints a pairing QR code. If macOS asks whether to allow incoming network connections, say yes.
4. (Optional) start it at login: `cmux-harmony-gateway service install`

Other commands: `status` checks that cmux answers, `pair` prints the QR code again, `token --rotate` replaces the token. Full reference: [gateway/README.md](gateway/README.md).

### 2. On the phone

1. Open the **repository root** in DevEco Studio 26.0.1, sign in with your Huawei developer account and let DevEco generate the debug signature (a signature is required to install on a device).
2. Enable USB debugging on the phone, connect it, and run `entry`.
3. In the app, tap the scan button and scan the QR code on the Mac.

## Security

- In this first version the phone↔gateway link is **cleartext on the LAN** (`ws://`) protected by a bearer token. Anyone on the same Wi-Fi can see the terminal traffic and the token. **Use it only on a trusted home network.** On an untrusted network, bind the gateway to `127.0.0.1:9477` and reach it through an encrypted tunnel you trust.
- The token is full control over cmux. Keep it private; if in doubt run `cmux-harmony-gateway token --rotate`.
- The gateway binary is not notarized by Apple.

## Building from source

**Gateway** (cross-compiles from any OS; no Mac needed):

```sh
cd gateway
go test ./...     # uses an in-process fake cmux
./build.sh        # dist/cmux-harmony-gateway-darwin-{arm64,amd64}
```

**App**: open the repository root in DevEco Studio and run. Local unit tests live in `entry/src/test` (character widths, clustering, grid model, protocol decoding, pairing link, poller).

## Known limitations

- The terminal screen is **polled**, not pushed: cmux's local socket does not stream terminal content. It refreshes about every 0.35 s while things change and backs off to 2.5 s when idle.
- The terminal defaults to "fit width", so a wide Mac terminal gives small text on the phone; pinch or use A−/A+ to zoom.
- No background notifications: the app disconnects in the background and resumes in the foreground.

## License

[GPL-3.0-or-later](LICENSE).

## Acknowledgements

- [cmux](https://github.com/manaflow-ai/cmux) — the reason this exists, and the source of the protocol definitions.
- [cmux-pocket](https://github.com/shiquda/cmux-pocket) and [Telecmux](https://github.com/silvery5d/Telecmux) — proved that bridging the local socket works.
- [HiSH](https://github.com/harmoninux/HiSH), [pocket-harness-ohos](https://github.com/snoworwind/pocket-harness-ohos), [Termony](https://github.com/TermonyHQ/Termony) — open-source HarmonyOS terminal apps, consulted for soft-keyboard input handling.
