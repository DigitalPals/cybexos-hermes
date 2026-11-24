# Hermes Agent for the Cybex OS menubar

A menubar client for a remote [Hermes Agent](https://github.com/NousResearch/hermes-agent)
WebUI. The bar shows what Hermes is doing (working, needs you, failed,
unread). Click it for a popover with your WebUI conversations, streaming
chat, tool activity, approvals and questions, model and reasoning choice,
file attachments, branching, edit & resend, and regenerate.

Hermes itself does not run on your computer. A small bundled bridge signs in
to your WebUI and keeps its session cookie private to your user account.

This plugin used to be a built-in Cybex OS widget. It is now installed and
updated on its own.

## Install

```bash
cybex plugin add https://github.com/DigitalPals/cybexos-hermes
```

Then turn it on in **Settings → Plugins**, or:

```bash
cybex plugin enable digitalpals.hermes --section right --width 160
```

The plugin slot has a fixed width (24–320, default 120). The status label is
cut off with "…" when it does not fit; give it more room in Settings → Bar &
Control Center, or with `--width`.

Open the popover, enter your Hermes WebUI's URL (with its port) and its
password, and choose **Sign in to WebUI**.

## Requirements

- Cybex OS (the plugin uses the shell's Omarchy plugin host and `qs.Ui`).
- `python3` 3.11 or newer on the shell's PATH. Every Cybex OS installation
  has it. The bridge uses only Python's standard library.
- Optional: `zenity` to attach files. Cybex OS does not install it; without
  it the popover says that attaching needs zenity.
- A Hermes WebUI with gateway-backed chat (see Diagnostics).

### Why plain `python3`

A plugin cannot add system packages or services. The built-in bridge needed
`python3-websockets` for its loopback WebSocket, which Cybex OS only has
inside its own Nix package. This bridge talks to the shell over a Unix
socket with one JSON message per line, which needs nothing outside the
standard library. That avoids running `nix shell` (slow on first use, and
it would fetch Nixpkgs at a revision the plugin does not control) and works
the same on any machine with Python 3.11+. The optional local `hermes serve`
mode still imports `websockets` if it is installed; the plugin never uses
that mode.

## Settings

Settings → Bar & Control Center → Hermes Agent:

| Setting | Default | What it does |
| --- | --- | --- |
| Status label (`showLabel`) | on | Show Hermes activity beside its icon. |
| Activity detail (`activityDetail`) | Verb only (`verb`) | How much of the current tool activity the label shows: Full detail, Verb only, or Working only. |

The same defaults as the built-in widget.

## How it runs

- The widget starts the bridge (`bridge/hermes_bridge.py`) when it appears,
  and stops it when the plugin is disabled or the shell reloads the
  plugin's code. Nothing runs while the plugin is off.
- If the bridge stops by itself, the widget restarts it after 2 seconds,
  doubling up to 5 minutes while it keeps failing.
- The bridge watches its stdin and exits when the shell does, even after a
  crash.
- Your conversations, drafts and sign-in are kept where the built-in kept
  them: `~/.local/state/hermes-menubar/` (`conversations.json`,
  `client.json`, `remote-webui-auth.json`). Existing users stay signed in.

## Privacy and security

- **The bridge accepts only your user.** It listens on
  `$XDG_RUNTIME_DIR/cybexos-hermes/bridge.sock`: the directory is mode 0700,
  the socket 0600, and every connection's peer UID is checked. There is no
  TCP port. Web pages cannot open Unix sockets, so a browser tab cannot
  reach your Hermes session.
- The built-in bridge listened on `127.0.0.1:9120` with no authentication
  and no WebSocket Origin check. Any web page could connect to
  `ws://127.0.0.1:9120/ws` and act as you in Hermes. This plugin fixes that.
- Your WebUI password is sent once to the bridge for one login request,
  cleared from the form at once, and never stored. The session cookie is
  saved in `remote-webui-auth.json` (mode 0600) and never reaches the QML
  side. Nothing secret is written to `plugins.json`.
- Attachments: the widget passes only file paths to the bridge, which reads
  them (up to 20 files of 20 MiB) and uploads them to your WebUI.
- Plugins are trusted code that runs as you; they are not sandboxed.

## Differences from the built-in widget

- **Bridge lifetime.** The built-in started a systemd user service that ran
  until logout. The plugin's bridge stops when the plugin is disabled or
  reloaded. Turns keep running on the Hermes server and the widget catches
  up when it reconnects.
- **No TCP endpoint.** The `HERMES_MENUBAR_WS_URL` override is gone; the
  widget only talks to its own bridge.
- **Placement.** Like every plugin, the chip sits in its section's plugin
  area, not between built-in widgets, and has a fixed width instead of the
  bar's automatic compact mode.
- **Look.** Colours, font, scale and corners come from the shell's public
  plugin theme (`qs.Commons`). The default theme looks the same; wallpaper
  palettes and glass are approximated. Focus rings show for any focus, not
  only keyboard focus, because plugins cannot see the shell's focus
  modality. Hovering another bar icon does not switch popovers.
- **Retries while idle.** The built-in paused reconnects while the computer
  was idle. Plugins cannot see idle state; the bridge is local, so retries
  stay cheap.
- **Diagnostics.** There is no `systemctl --user` unit. Problems show in the
  chip's tooltip and the popover, and in the shell's log as `hermes:` lines.
- **Language.** English and Dutch, as before, for the plugin's own text.

## Diagnostics

```bash
journalctl --user -u quickshell.service -b --no-pager | grep -i hermes
ls -l "$XDG_RUNTIME_DIR/cybexos-hermes/"
curl -fsS "${HERMES_WEBUI_ORIGIN%/}/api/auth/status" | jq
```

The chip says **needs Python** when `python3` is missing or older than 3.11;
install it, then open the popover again or press its Refresh button. A healthy password-protected
WebUI reports `auth_enabled: true` and `logged_in: false` to the public status
request until you sign in.

The remote WebUI must keep gateway-backed chat enabled. On the WebUI host:

```bash
hermes config get webui_chat_backend       # gateway
hermes config get webui_gateway_base_url   # the private Gateway API origin
hermes config get webui_gateway_use_runs_api  # true
```

An `agent_runtime_stale` response means the WebUI has fallen back to its
in-process chat backend; fix the routing configuration on the WebUI host.

## Development

```bash
./tests/run
```

runs the bridge's Python tests (standard library only) and the QML
helper and structure tests (`node --test`, Node 20+).

`tests/engine/check.py` loads the plugin in the real Cybex OS Quickshell
host on a private headless sway with two outputs, using a throwaway home.
Run it from a Cybex OS checkout's development shell:

```bash
nix develop ~/Code/CybexOS --command \
  python3 tests/engine/check.py --cybexos ~/Code/CybexOS --signed-in --shots /tmp/hermes-shots
```

It checks that the manifest validates, a widget draws on each output, the
bridge starts and its socket connects, sign-in through the socket works
against a fake WebUI, the popover opens, the log has no QML errors, and no
bridge outlives the session.

Layout: `Widget.qml` (entry point), `qml/` (views, Hermes state singletons
and trimmed copies of the shell components they use), `bridge/` (the
Python bridge), `tests/`.

## Licence

MIT, see [LICENSE](LICENSE). Bundled Tabler icons are MIT
(`qml/assets/tabler/LICENSE`); the provider marks are listed in
`qml/assets/brands/NOTICE.md`.
