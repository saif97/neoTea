# Roadmap

neotea aims for T3 Code's everyday features, done the Neovim way. It does not copy the whole app: see the principles in [SPEC.md](SPEC.md). This is a list of ideas in a rough order, not a commitment. Add things as daily use calls for them.

## Works today

- List several machines over Tailscale and find a thread with `vim.ui.select`.
- Start a thread, choose the model, effort and permission mode, and settle the thread.
- Follow live replies, load earlier messages, inspect step output and review the thread diff.
- Send a selection, complete `@` files, `/` commands and `$` skills, and steer or stop the agent.
- Queue a follow-up, edit it, send it early or remove it.
- Approve or decline requests and answer questions.

## Next: working on code

1. **Bring your own tools** to open a diff, a project or a file.
2. **Plan mode** to read a plan, then accept it or ask for changes.
3. **Rewind** to edit an earlier message, with or without reverting files.
4. **Commit, push and pull requests** from a thread.

## Needs discussion

- How should we attach files and images from the clipboard?
- How should we choose a worktree and branch for a new thread and open its folder in Neovim?
- How should we open a thread's terminals in Neovim?

## Later

Pin, snooze, rename and archive threads. Side chats and subagents. Search inside messages. Images in the terminal.

**Notifications.** Announce when a thread finishes or needs the user as a `User` autocommand, so any config can act on it, with `vim.notify` as the default. T3's own apps already notify phone and desktop, so this waits until it is missed. It works only while Neovim runs: no background program.

**Pairing that renews itself.** Today a paired machine has to be paired again every 30 days. T3 renews only sessions bound to a signing key (DPoP, ES256 on P-256). Sign with the system's OpenSSL through LuaJIT's FFI: a trial with `libcrypto.so.3` signed and verified in about 1 ms. Don't write any cryptography ourselves. Without a usable OpenSSL, as on a stock macOS, keep the 30 days. A wrong FFI call can crash Neovim, so this needs a careful review.

## Left to the web app

Settings, provider sign-in, HTML renders, MCP apps, browser and device previews, voice, usage charts, and workflow and schedule editors. A key to open the current thread in the browser covers these.

## Keeping up with T3

T3's contract is private and changes between releases. For each T3 update: run `make test`, run neotea against the new server, and read the changes in `packages/contracts`. Record the version last checked here.

Last checked: server 0.1.18.
