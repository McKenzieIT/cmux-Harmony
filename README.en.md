# cmux Harmony

[中文](README.md)

An unofficial mobile client for **cmux**, usable in two ways:

- **Web client**: the gateway on the Mac serves a web page. Any phone's camera opens it from the QR code; nothing to install.
- **Native HarmonyOS app**: written in ArkTS / ArkUI, feels like a system app, needs HarmonyOS 7.0.

Both do the same thing: see the workspaces and terminal screens of the cmux on your Mac, answer your coding agents' approval prompts, and type into their terminals.

> Not affiliated with the cmux team (Manaflow). Protocol definitions are ported from the open-source [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux).

**Current state (2026-12-29)**

| Part | State |
| --- | --- |
| Gateway on the Mac (Go) | All automated tests pass; **has talked to a real cmux** (a read-only probe over the LAN checked both clients' decoders and surfaced four problems only a real cmux shows) |
| Web client | Verified feature by feature in a browser against a fake cmux, in both dark and light mode: pairing (including read-only pairing), workspace list (groups, search, unread filter, group management), workspace management (create, rename, pin, mark read/unread, close), terminal screen, input, key bar, switching and creating terminals, scrolling back through history, the approvals timeline, todo lists, the notifications page, phone-width mode, read-only mode |
| Native HarmonyOS app | Verified feature by feature on a HarmonyOS 7.0 emulator against a fake cmux: pairing (typed in, a link with the read-only flag, kept across relaunches), workspace list, workspace management (create, rename, pin, close, with the action sheet gated by capabilities), terminal screen (opens the focused terminal), keys, input with the soft keyboard, switching terminals, approvals, phone-width mode, read-only mode (no input, approvals disabled, no management entries, badge toggles), unpairing, the scan screen; 75 unit tests pass (the web client's logic has its own JS tests). The small interactions of the feed cards and the list (exclusive single-select questions with submit gated on every question being answered, an Allow-once primary button with an overflow sheet for permissions, a plan exit led by the default mode plus Revise feedback, mark read/unread in the row menu, grouped list with per-phone collapse, a loading state distinct from empty, reopening on the terminal last looked at, a font HUD while pinching, clipboard paste in the key bar) were each verified on the emulator too, as was the batch aligned with the official iOS app: search and the unread filter, the terminal menu (new terminal, view as text, Mac surfaces), the key bar (sticky modifiers, configurable), scrolling back through history, the full-screen-app notice, the approvals timeline, the unread count on the back button, group management, todo lists and the notifications page. On a HarmonyOS 7.0 phone (HUAWEI Pura 80 Ultra, reaching the fake cmux on this computer through a reverse USB port forward) these were checked item by item: install and pairing (typed in, read-only switch, kept across a killed process), the workspace list, a 153-column terminal (fixed font, sideways panning, phone-width re-lay to 46 columns), a not-ready terminal recovering, the approvals page and action sheet, every page in dark mode, disconnect in the background and resume in the foreground, and the polling rhythm (2.5 s idle, about twice a second while changing, 3 ms after input) |

Checked against a real cmux: connecting and pairing, the workspace list (with groups), terminal grids (real, CJK-heavy content), the approval list, the event stream, error codes. **Not yet checked on a real cmux**: writes — sending input, answering approvals, creating / closing / renaming workspaces — because they change the Mac's workspaces: they need you present, and touch only the cmux-Harmony workspace plus a throwaway test workspace. The checklist is [docs/real-cmux-test.md](docs/real-cmux-test.md) (Chinese).

The native app goes from source to installed in one command, `scripts/ci.sh` (see "Building from source"). It needs a person in one place only: Huawei's emulator license, and the Huawei account login used for signing.

## How it works

```
phone                                        LAN                  Mac
┌────────────────────────────┐  WebSocket + token   ┌──────────────────────┐             ┌──────────────┐
│ any phone browser (web)    │ ───────────────────► │ cmux-harmony-gateway │ Unix socket │     cmux     │
│ or the native HarmonyOS app│ ◄─────────────────── │  (single Go binary)  │ ◄─────────► │ control socket│
└────────────────────────────┘                      └──────────────────────┘             └──────────────┘
```

cmux's iOS app connects through a cmux account, cloud-issued pairing grants and relay servers. The control socket cmux exposes to its own machine cannot be reached from other devices. So a tiny gateway runs on the Mac and relays that socket over the LAN. It does not modify cmux and does not depend on cmux's cloud. Details in [docs/architecture.md](docs/architecture.md) (Chinese).

## Features

**First version (web client verified in a browser, native app on a HarmonyOS 7.0 emulator and a real phone; the read-only path has met a real cmux)**

- Pair by scanning a QR code, or by typing the token
- **Read-only pairing**: watch without changing anything on the Mac — no selecting workspaces, no input, no answering approvals; the connection layer refuses such requests outright. For checking on agents while someone is working at the Mac
- Workspace list: grouped like the Mac sidebar (a header per group standing for its anchor workspace, member rows indented under it, ungrouped rows in between, in the Mac's order), collapsed per phone; search and an "unread" filter (flat, pinned first, while filtering); title, unread count (the whole group's while collapsed), pinned, last activity, preview; same-named workspaces show their directory
- Workspace management: create, rename, pin, mark read/unread, close (entries shown per cmux's capabilities, the same gates the official iOS client uses)
- Group management: pin, rename, create a workspace in a group, ungroup (keeping the workspaces) or delete it (closing them, with a confirmation); move a workspace to another group, out of its group, make it the group's header, or start a new group with it
- Terminal screen rendered from the character grid cmux returns, including CJK and emoji; zoom; the terminal menu switches and creates terminals (a split) and offers "view as text"; opening a workspace shows the terminal last looked at, else the one the Mac has focused
- Scrollback: scroll up or tap ↑ to read what scrolled off the screen, fetched from the Mac on demand (500 → 4000 rows step by step); the picture stays still while you read and the live screen returns at the bottom
- Key bar: ⌃ ⌥ ⌘ ⇧ sticky modifiers, Esc / Tab / ⏎ / Ctrl-C / Ctrl-D / arrows / Home / End / PgUp / PgDn / symbols / paste, each key showable, hideable and reorderable (native app and web client alike)
- "Phone width": have cmux re-lay the terminal out for the phone's width, so whole lines are visible at a readable size
- Send text (bracketed paste + submit) and keys; a notice with the way out while a full-screen app (Claude Code, codex…) owns the terminal
- Approvals timeline: pending permission requests (allow once / always / deny, with allow all / bypass under More), questions (exclusive single choice, custom answers, submit once every question is answered), plan exits (the agent's default mode leads, with a Revise field); answered rows stay in place with their outcome, and an offline banner marks the cached rows when the Mac cannot be reached
- Todo lists: a workspace's todo surface drawn as the checklist it carries — change states, edit, add and remove items, switch the status lane
- Notifications: the Mac's notifications by day with an unread badge; mark read, dismiss, mark all read

**Planned**

- `wss://` encryption, mDNS auto-discovery of the gateway
- Adapter for cmux 2.0 (cmux-next)

**Not supported**: background notifications (HarmonyOS restricts background connections heavily, and browsers suspend hidden pages), remote access, chat history, change summaries, attachment uploads. Reasons in [docs/protocol.md](docs/protocol.md) (Chinese).

## Requirements

| | Web client | Native HarmonyOS app |
| --- | --- | --- |
| Mac | macOS 14 or later; cmux **stable 0.65.x** (checked against the v0.65.2.2 source; 2.0 / cmux-next uses a different interface and is not supported yet) | same |
| Phone | Any smartphone with its stock browser (add it to the home screen for app-like use) | HarmonyOS **7.0** (API 26) |
| Development | none | DevEco Studio 26.0.1; Go 1.23 or later to build the gateway |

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

**Web client (simplest)**: scan the QR code on the Mac with the phone's camera. The browser opens the client and pairs automatically. Use the browser's "Add to home screen" to make it behave like an app.

**Native HarmonyOS app**:

1. Install DevEco Studio 26.0.1 and sign in to your Huawei developer account once: `devecocli auth login` (a signature is required to install on a device).
2. Run `scripts/ci.sh device` from the repository root: it compiles, tests, signs and installs to the connected phone. The phone needs USB debugging on and to be connected.
3. In the app, tap the scan button and scan the same QR code.

## Security

- The phone↔gateway link is **cleartext on the LAN** (`ws://`) protected by a bearer token. Anyone on the same Wi-Fi can see the terminal traffic and the token. **Use it only on a trusted home network.** On an untrusted network, bind the gateway to `127.0.0.1:9477` and reach it through an encrypted tunnel you trust.
- The token is full control over cmux. Keep it private; if in doubt run `cmux-harmony-gateway token --rotate`.
- The pairing QR code contains the token; do not share screenshots of it.
- The gateway binary is not notarized by Apple.

## Building from source

**Gateway and web client** (cross-compiles from any OS; no Mac needed):

```sh
cd gateway
go test ./...     # Go tests plus the web client's JavaScript tests (needs Node)
./build.sh        # dist/cmux-harmony-gateway-darwin-{arm64,amd64}
```

**Against a real cmux** (the gateway running on the Mac, any machine with Node on the LAN; the probe sends read-only methods only):

```sh
CMUX_HARMONY_HOST=<mac> CMUX_HARMONY_PORT=9477 CMUX_HARMONY_TOKEN=<token> \
  node tools/live-probe.js --capture /tmp/capture.json      # web decoders + wire shapes
node tools/run-native-tests.js --capture /tmp/capture.json  # the native app's ArkTS decoders on the same frames
```

**Native app** (needs DevEco Studio 26.0.1; set `DEVECO_CLI_STUDIO_PATH` to its install folder):

```sh
scripts/ci.sh            # gateway tests + native compile + unit tests + signed package
scripts/ci.sh device     # the above, then install, launch, screenshot and log on a connected phone
scripts/ci.sh emulator   # the above on a HarmonyOS 7.0 emulator (downloads the image on first use)
```

Unit tests live in `entry/src/test` (character widths, clustering, grid model, protocol decoding, read-only allowlist, pairing link, poller, phone-width grid). Signing material stays on the machine and is never committed; it is generated once and reused (each regeneration changes the app's identity, which makes a saved pairing token unreadable).

## Known limitations

- The terminal screen is **polled**, not pushed: cmux's local socket does not stream terminal content. It refreshes about every 0.35 s while things change and backs off to 2.5 s when idle.
- Scrolling back is a snapshot fetched on demand: 500 rows at first, doubling to 4000 as you reach the top; the live polls pause while you read and resume at the bottom. A real cmux's scrollback runs to thousands of rows (1–2 MB per 4000), so the live polls still ask for the screen only (`max_scrollback_rows: 0`).
- Todo items cannot be reordered by dragging; notifications cannot be marked unread (the local socket has no verb for it).
- On a wide terminal (more than about 80 columns) the phone uses a fixed font size by default and you scroll sideways. For whole lines at a readable size, switch on "phone width": cmux re-lays that terminal out for the phone. The cost is that the terminal you are watching also becomes phone-width on the Mac while you watch it (it returns to normal a few seconds after you stop).
- No background notifications: the page or app disconnects in the background and resumes when it comes back.

## License

[GPL-3.0-or-later](LICENSE).

## Acknowledgements

- [cmux](https://github.com/manaflow-ai/cmux) — the reason this exists, and the source of the protocol definitions.
- [cmux-pocket](https://github.com/shiquda/cmux-pocket) and [Telecmux](https://github.com/silvery5d/Telecmux) — proved that bridging the local socket works.
- [HiSH](https://github.com/harmoninux/HiSH), [pocket-harness-ohos](https://github.com/snoworwind/pocket-harness-ohos), [Termony](https://github.com/TermonyHQ/Termony) — open-source HarmonyOS terminal apps, consulted for soft-keyboard input handling.
