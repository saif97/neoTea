# Prior art (2026-12-09)

Found via web search; GitHub API unavailable, so small projects may be missing.

## Official
- None. `t3` CLI manages servers and has basic `thread` commands. ACP-server request closed not planned (pingdotgg/t3code#39555, 2026-11-20).

## Community T3 clients
| Project | Pushed | Notes |
|---|---|---|
| tomsjansons/t3code.nvim | 2026-12-08 | Neovim client. Rust daemon over `/mcp` (polling) + WS RPC for secrets. Zellij only for inbox and per-thread terminals; `:T3 <thread>` works in any nvim, `inbox = []` disables Zellij. |
| LosFarmosCTL/nvim-t3code-review | 2026-10-29 | Review comments → threads. Discovery via `~/.t3/userdata/server-runtime.json`, auth via `t3` binary. |
| Steven-ODell/t3code-tui (t3t) | 2026-12-08 | Bun/OpenTUI. WS RPC layer, pins T3 versions. |
| ESHAYAT102/e3code | 2026-12-07 | Rust TUI, pairing links, SSH, opens files in nvim. `crates/core` client. |
| maria-rcks/t1code | 2026-06-03 | Full fork with OpenTUI. Stale. |
| rosebled/t3-acp-adapter | 2026-12-08 | T3 threads as an ACP agent (Zed etc.). Untested with nvim. |
| callumalpass/t3tui, StevenMatchett/t3tui, agentik-os/t3tui, usemoxen/moxen | Nov–Dec 2026 | More TUIs. |

## Analogues
- ACP: codecompanion.nvim, avante.nvim, agentic.nvim (lightest).
- Own protocols: claudecode.nvim (diff UX), sudo-tee/opencode.nvim and nickjvandyke/opencode.nvim (same problem shape as ours).
