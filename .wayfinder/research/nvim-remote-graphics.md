# Nvim 0.13 `:connect ssh://` and remote graphics (2026-12-10)

Sources are pinned to tag `v0.13.0`, which was published 2026-12-09, not ~12-03 ([releases API](https://api.github.com/repos/neovim/neovim/releases)). "Code" means I read the source. Nothing here was run against a live remote.

## How it works
- The local TUI attaches to a headless `nvim --embed --listen` on the remote, through an `ssh -L` unix-socket forward that the local server owns. `ssh` runs with `BatchMode=yes` and `ControlMaster=auto`. The TUI stays local and the server runs remote. ([:help remote-ssh](https://github.com/neovim/neovim/blob/v0.13.0/runtime/doc/gui.txt), [_ssh.lua](https://github.com/neovim/neovim/blob/v0.13.0/runtime/lua/vim/net/_ssh.lua), [PR #39378](https://github.com/neovim/neovim/pull/39378))
- The bootstrap is [`remote_ssh.sh`](https://github.com/neovim/neovim/blob/v0.13.0/runtime/scripts/remote_ssh.sh), piped to `sh -s` over ssh.

## Q1. Remote requirements
- **Nvim version:** the remote uses `nvim` on `$PATH` if it is **>= the local version**. The script checks this by running `vim.version.ge`. `$PATH` comes from a non-login shell, so `~/.local/bin` from your rc files is not applied.
- **Auto-install:** if no suitable nvim is found, it downloads the release that matches the local version from `github.com/neovim/neovim/releases/download/<tag>/`. The download is SHA-256 checked, with hashes fetched locally from the GitHub API. It goes to `~/.local/share/nvim-remote/releases/<ver>-<os>-<arch>/`. A nightly local installs `nightly`. ([_autoinstall.lua](https://github.com/neovim/neovim/blob/v0.13.0/runtime/lua/vim/net/_autoinstall.lua))
- **Remote prerequisites:** POSIX `sh`, `tar` and a writable `/tmp`. Auto-install also needs Linux x86_64/aarch64 with **glibc** (so no musl/Alpine, and NixOS is reported broken in [mecattaf/dotfiles#780](https://github.com/mecattaf/dotfiles/issues/780)) or macOS, plus `curl` and `sha256sum`/`shasum`.
- **No internet on the remote:** you must install nvim yourself ([#42801](https://github.com/neovim/neovim/issues/42801), open).
- **Local prerequisites:** OpenSSH 7.6+ and key or agent auth, since ssh never prompts. Win32-OpenSSH is unsupported because it lacks ControlMaster.
- **`NVIM_APPNAME=nvim-remote`:** this appname is reserved for remote-ssh.
  - Config lives in `~/.config/nvim-remote/`. **Every connect wipes it and replaces it** with a tarball of the local `stdpath("config")`, minus `.git/` and broken symlinks. `tar -h` follows symlinks.
  - Data lives in `~/.local/share/nvim-remote/` and persists across sessions.
  - Do not hand-edit the remote config dir. ([push_config in _ssh.lua](https://github.com/neovim/neovim/blob/v0.13.0/runtime/lua/vim/net/_ssh.lua))
- **Plugins are not copied.** The copied config's plugin manager (`vim.pack.add{...}`) installs them on the remote, into the persistent data dir. This needs git and network on the remote. Maintainers chose "pull, not push" ([PR #39378 review](https://github.com/neovim/neovim/pull/39378)).
- **Getting a T3 client plugin onto the remote:**
  - (a) Reference it by git URL in `vim.pack.add`. This is the normal path.
  - (b) Vendor or symlink it inside the config dir, e.g. `~/.config/nvim/pack/dev/start/t3.nvim` pointing at your checkout. `tar -h` copies the target files, so this works without network on every connect.
  - An `rtp:prepend('~/code/...')` that points outside the config dir will **not** resolve on the remote.
  - The config can branch on `vim.v.startreason == "remote-ssh"` ([vvars.txt](https://github.com/neovim/neovim/blob/v0.13.0/runtime/doc/vvars.txt)).
  - The plugin itself runs **on the remote**. Anything it talks to, like a T3 server on `localhost` or files under `~/.t3`, must exist or be reachable from the remote host.

## Q2. Version skew
- **Local 0.12.6 (this machine):** `:connect ssh://` does not exist. 0.12.6 has `:connect {address}`, and its `vim/net/_ssh.lua` only parses ssh_config ([v0.12.6 gui.txt](https://github.com/neovim/neovim/blob/v0.12.6/runtime/doc/gui.txt)). The manual fallback is to run `nvim --headless --listen` remotely, forward it with `ssh -L`, then run `nvim --remote-ui --server <sock>` locally. That works with a 0.12 TUI against a 0.13 server, because 0.12 already has `nvim_ui_send` and the TUI handles `ui_send`.
- **Local 0.13, remote older:** an older system nvim is ignored and the 0.13 release is auto-installed. If auto-install isn't possible (no internet, musl), the connect fails.
- **Local 0.13, remote newer:** allowed, since the rule is `>=`. `serve()` is documented as a protocol that "`remote_ssh.sh` of other (older) Nvim versions calls", so it must stay compatible.
- So remote-ssh never runs a remote older than local. Upgrade local to 0.13 to use it.

## Q3. Images on the local terminal
**Answer: yes for `vim.ui.img` and snacks.image (Kitty protocol, so Ghostty and Kitty), no for image.nvim, and no for GUI clients.**

- **`vim.ui.img` (0.13, EXPERIMENTAL):**
  - It is PNG only and uses the Kitty graphics protocol.
  - All output goes through `nvim_ui_send()`. That emits a `ui_send` event to every UI with `stdout_tty`, and the client TUI writes the bytes to *its own* tty (`tui_ui_send` in [tui.c](https://github.com/neovim/neovim/blob/v0.13.0/src/nvim/tui/tui.c)). `stdout_tty` is the client's own `isatty` ([ui_client.c](https://github.com/neovim/neovim/blob/v0.13.0/src/nvim/ui_client.c)).
  - The support query `vim.tty.query_apc` round-trips through `TermResponse` from the client.
  - So the design is remote-capable ([_kitty.lua](https://github.com/neovim/neovim/blob/v0.13.0/runtime/lua/vim/ui/img/_kitty.lua), [api.txt nvim_ui_send](https://github.com/neovim/neovim/blob/v0.13.0/runtime/doc/api.txt)).
- **`vim.ui.img` caveats:**
  - Transmission is `t=d`: base64 in 4 KiB chunks through RPC and then ssh. Large images are slow, and the code warns they may hang the terminal.
  - Positions are absolute terminal cells. There is no window anchoring.
  - The server does **not** re-send images when a UI (re)attaches. After `:connect` or a reconnect they are gone until the plugin redraws. There is no UIEnter hook in `img.lua`.
  - The `TERM_PROGRAM` check reads the *remote* env.
  - There are no tests for remote use ([img_spec.lua](https://github.com/neovim/neovim/blob/v0.13.0/test/functional/ui/img_spec.lua)).
  - The API may break in **0.13.1**: zindex, 0-based row/col ([#43134](https://github.com/neovim/neovim/issues/43134), opened 2026-12-08).
  - GUIs (Neovide etc.) get nothing until `ext_images` UI events land ([#39434](https://github.com/neovim/neovim/issues/39434), [PR #41287](https://github.com/neovim/neovim/pull/41287), both open).
- **snacks.image** (main @ e620d01, 2026-12-08):
  - It writes via `nvim_ui_send` when available ([terminal.lua](https://github.com/folke/snacks.nvim/blob/main/lua/snacks/image/terminal.lua)), so bytes reach the local terminal.
  - `SSH_CONNECTION` is set in the remote env, so it marks the session `remote` and sends full base64 data instead of `t=f` file paths. That is good.
  - Terminal detection uses an XTVERSION `TermResponse`, which works remotely.
  - Gotcha: cell pixel size comes from `ioctl(1, TIOCGWINSZ)` on the *server's* stdout. That is not a tty on a headless remote, so it falls back to 9x18 px. Images may be mis-sized unless overridden. This is code inspection only; no issue is filed.
- **image.nvim** (master @ 365e2ac):
  - It writes with `vim.loop.new_tty(1)` on the server process ([kitty/helpers.lua](https://github.com/3rd/image.nvim/blob/master/lua/image/backends/kitty/helpers.lua)).
  - On a remote-ssh server, fd 1 is the `serve()` job pipe, not your terminal, so escape codes never reach Ghostty or Kitty.
  - It has no `nvim_ui_send` support. Its SSH fixes ([#360](https://github.com/3rd/image.nvim/pull/360), [#373](https://github.com/3rd/image.nvim/pull/373)) target `ssh -t host nvim`, not `--remote-ui` or `:connect`.
- **`:terminal` images** (e.g. `kitten icat`) are unsupported everywhere ([#32189](https://github.com/neovim/neovim/issues/32189), open).
- **tmux:** if the *local* TUI runs inside tmux, Kitty APC needs passthrough. `vim.ui.img` has no tmux wrapping, while snacks only wraps when `$TMUX` is set in the *remote* env, which is wrong here.

## Q4. Gotchas
- **Latency:** the TUI is local, but every key and redraw makes a round-trip over ssh. There is no local echo or prediction, so this is not mosh. Remote-ssh adds `ServerAliveInterval=15` if unset, so a hung link ends the session in about 45 s ([_ssh.lua](https://github.com/neovim/neovim/blob/v0.13.0/runtime/lua/vim/net/_ssh.lua)).
- **Clipboard:**
  - OSC 52 now goes through `nvim_ui_send` and `vim.tty.request` ([osc52.lua](https://github.com/neovim/neovim/blob/v0.13.0/runtime/lua/vim/ui/clipboard/osc52.lua)), so it reaches the local terminal. "Use TUI client's tty" was fixed ([#28792](https://github.com/neovim/neovim/issues/28792), closed 2026-01-11), and it is auto-enabled on UIEnter via DA1 ([plugin/osc52.lua](https://github.com/neovim/neovim/blob/v0.13.0/runtime/plugin/osc52.lua)).
  - It is used only if no other clipboard tool is detected on the remote. Set `g:clipboard='osc52'` to force it.
  - Paste (OSC 52 read) depends on the terminal's read permission (Ghostty and Kitty ask by default), with a 10 s timeout.
  - Structured clipboard UI events are not done ([#35481](https://github.com/neovim/neovim/issues/35481), open).
- **`:terminal`:** shells run on the remote. They survive drops as long as the remote server survives.
- **Reconnect:**
  - If the link drops, the remote server keeps running only if `v:useractive` is non-zero, meaning you typed something.
  - To get back: run `:connect ssh://host`, then run `:connect` with no args *on the remote* and pick the old session. That is two steps.
  - The local orphan server is reaped after 8 h without a UI.
  - `:detach!` (or `silent detach!` in config) makes a UI detachable, i.e. "tmux mode". It matters for the *local* server, which otherwise stops when its only UI leaves ([gui.txt](https://github.com/neovim/neovim/blob/v0.13.0/runtime/doc/gui.txt), [release notes](https://neovim.io/news/release-0.13/)).
  - `:restart` reconnects remote UIs only via the server's `--listen` address. Remote restart is still being worked on ([#42708](https://github.com/neovim/neovim/issues/42708)).
- **Other:**
  - Connect overwrites `~/.config/nvim-remote/`.
  - "Update Nvim" on nightly may break other sessions that use the same install.
  - Unknown host keys are auto-accepted (`accept-new`) unless ssh_config sets `StrictHostKeyChecking`.
  - Open follow-ups: multi-session management ([#42653](https://github.com/neovim/neovim/issues/42653)), file copy ([#42765](https://github.com/neovim/neovim/issues/42765)), Connect events ([#42808](https://github.com/neovim/neovim/issues/42808)).
