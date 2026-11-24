# Changelog

## 1.0.1 — 2026-11-25

- Reconnect starts the bridge at once, also while a restart after a crash
  is still waiting out its backoff.

## 1.0.0 — 2026-11-24

First release as a plugin. Until now Hermes was a built-in Cybex OS widget.

- Installs from Settings → Plugins (or `cybex plugin add`) and is versioned on
  its own.
- The bridge ships inside the plugin and runs only while the widget is
  enabled. It is no longer a systemd user service.
- **Security:** the bridge no longer listens on TCP `127.0.0.1:9120`. That
  port had no authentication and no WebSocket Origin check, so any web page
  open in a browser could connect to `ws://127.0.0.1:9120/ws` and use your
  Hermes session. The bridge now serves a Unix socket that only your user
  can open (mode 0600 in a 0700 directory under `$XDG_RUNTIME_DIR`, with a
  peer-UID check).
- The bridge needs only `python3` (3.11 or newer). `python3-websockets` is
  no longer required.
- The widget says so when `python3` or `zenity` (for attachments) is missing,
  instead of failing quietly.
- Conversations, drafts and the saved sign-in stay in
  `~/.local/state/hermes-menubar/`, so nothing needs to be set up again.
