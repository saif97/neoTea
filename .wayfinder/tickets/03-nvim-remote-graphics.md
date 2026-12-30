---
title: Neovim remote and graphics
type: research
status: closed
assignee: claude
blocked_by: []
---

## Question

With nvim 0.13 `:connect ssh://host`: how is the remote nvim installed and configured (`NVIM_APPNAME=nvim-remote`, minimum versions), how do plugins get there, and do images (`vim.ui.img` / Kitty graphics) reach a local Ghostty or Kitty over a remote UI? Note: this machine runs nvim 0.12.6.

## Resolution

Details: [research/nvim-remote-graphics.md](../research/nvim-remote-graphics.md). Doc/source research; not tested against a real host.

- Needs nvim 0.13 locally (this machine: 0.12.6). Fallback: `ssh -L` + `nvim --remote-ui`.
- Remote auto-installs a matching nvim if its own is older (Linux glibc/macOS, curl/tar/sh).
- Each connect replaces `~/.config/nvim-remote/` with the local config; plugins install on the remote via `vim.pack.add` (needs network). The T3 plugin runs remotely, so the T3 server must be reachable from the remote — fits the all-on-remote setup.
- Images: `vim.ui.img` and snacks.image reach local Ghostty/Kitty via `nvim_ui_send`; snacks may mis-size. image.nvim does not work remotely. No images in `:terminal`.
- Not re-sent after reconnect; base64 over ssh, so large images are slow.
- Gotchas: keystroke round-trips, OSC 52 clipboard, drop ends session in ~45 s, reconnect is two `:connect` steps, `:detach!` for tmux-style persistence.
