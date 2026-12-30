---
title: Neovim-native T3 Code client
labels: [wayfinder:map]
---

## Destination

A decision to **adopt, fork, or build** a Neovim client for T3 Code's server. If we build or fork, the map ends with an MVP spec ready to implement.

## Notes

- Domain: Neovim client for T3 Code (Lua plugin first; a helper process only if the protocol demands it).
- Primary setup: T3 server + nvim + plugin on the remote box; attach locally with nvim 0.13 `:connect ssh://host`.
- MVP = core loop: projects/threads, send, streamed response, approvals, diffs. Full web parity is a direction, not done.
- Use T3 as-is, pinned to a version. No server fork. Personal use first.
- KISS: building from scratch must justify itself against existing projects.
- Skills: `grilling` + `domain-modeling` for grilling tickets; `research` for research; `prototype` for prototype.
- Tracker: local markdown. Tickets live in `tickets/`, frontmatter carries `type`, `status` (open/closed), `assignee` (claim), `blocked_by`. Frontier = open, unassigned, all blockers closed. Research findings live in `research/`.

## Decisions so far

- [T3 server client protocol](tickets/01-t3-server-protocol.md): feasible. Effect RPC over WebSocket + HTTP snapshots, bearer-token auth works headless, core loop fully covered. Unstable private contract, so pin versions. HTML renders/MCP apps need a browser.
- [Prior art](tickets/02-prior-art.md): t3code.nvim already exists (Zellij only for inbox/terminals); t3-acp-adapter + an ACP plugin may need no code; several TUIs to borrow protocol code from.
- [Neovim remote and graphics](tickets/03-nvim-remote-graphics.md): `:connect ssh://` needs local nvim 0.13; config copies over, plugins install remotely; images reach the local terminal via `vim.ui.img`/snacks, not image.nvim.
- [Rich content in Neovim](tickets/04-rich-content.md): markdown, images, and opt-in mermaid render inline (render-markdown.nvim, snacks image); HTML renders and MCP apps open in the browser.

- [Adopt, fork, or build](tickets/07-adopt-fork-build.md): build. t3code.nvim has no license file and its UI fell short.
- [Client architecture](tickets/08-client-architecture.md): plain Lua over T3's own HTTP and WebSocket API. `lua/neotea/` is the plugin, `lua/neotea_ui/` is the replaceable interface.
- [Thread UX](tickets/10-thread-ux.md): the user approved the prototype's look, and `lua/neotea_ui/` replaced it.
- [MVP cut](tickets/09-mvp-cut.md): see [SPEC.md](https://github.com/saif97/neoTea/blob/c996ab0/SPEC.md).

## Not yet specified

Nothing. The build is under way: see [ROADMAP.md](../ROADMAP.md).

## Out of scope

- Publishing or distributing the plugin.
- Forking T3's server.
- Hosting MCP apps inside Neovim (they need a browser-side bridge; open them in the web UI instead).
- Terminals without Kitty graphics support.
