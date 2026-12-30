---
title: Prior art
type: research
status: closed
assignee: claude
blocked_by: []
---

## Question

What existing projects already put T3 (or a similar agent server) in a terminal or Neovim, and what can we reuse?

## Resolution

Details: [research/prior-art.md](../research/prior-art.md).

- Nothing official. T3 closed `t3 acp` as not planned.
- **t3code.nvim**: existing Neovim client (Rust daemon, `/mcp` polling). Zellij only for the attention inbox and per-thread terminals; core works in plain nvim via `:T3 <thread>` with `inbox = []`.
- **t3-acp-adapter**: exposes T3 as an ACP agent; untested with nvim ACP plugins.
- Borrowable: t3t (WebSocket RPC layer + version guard), nvim-t3code-review (discovery/auth), sudo-tee/opencode.nvim (UX).
