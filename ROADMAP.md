# Roadmap

neotea aims for T3 Code's everyday features, done the Neovim way. It does not copy the whole app: see the principles in [SPEC.md](SPEC.md). This is a list of ideas in a rough order, not a commitment. Add things as daily use calls for them.

## Works today

Several machines over Tailscale in one list, live threads, streaming, send and steer, stop, approve and decline, questions, new thread, settle, earlier messages, step output, send a selection, thread diff.

## Next: daily use

1. **Find a thread**: through `vim.ui.select`, so it uses the picker the user already has.
2. **Model, effort and permission mode**: pick them for a new thread and change them on an open one.
3. **Queue a message**: hold a follow-up for the next turn, and edit or send it early.
4. **Composer completion**: `@` files, `/` commands and `$` skills, through Neovim's own completion.
5. **Attachments**: files, and images from the clipboard.

## Then: working on code

6. **Bring your own tools**: let users choose what opens a diff, a project or a file, such as their diff plugin or another editor.
7. **Plan mode**: read a plan, then accept it or ask for changes.
8. **Worktrees and branches**: choose where a new thread runs, and open its folder in Neovim.
9. **Terminals**: open a thread's terminals in Neovim.
10. **Rewind**: edit an earlier message, with or without reverting files.
11. **Commit, push and pull requests** from a thread.

## Later

Pin, snooze, rename and archive threads. Side chats and subagents. Search inside messages. Images in the terminal.

**Notifications.** Announce when a thread finishes or needs the user as a `User` autocommand, so any config can act on it, with `vim.notify` as the default. T3's own apps already notify phone and desktop, so this waits until it is missed. It works only while Neovim runs: no background program.

**Pairing that renews itself.** Today a paired machine has to be paired again every 30 days. T3 renews only sessions bound to a signing key (DPoP, ES256 on P-256). Sign with the system's OpenSSL through LuaJIT's FFI: a trial with `libcrypto.so.3` signed and verified in about 1 ms. Don't write any cryptography ourselves. Without a usable OpenSSL, as on a stock macOS, keep the 30 days. A wrong FFI call can crash Neovim, so this needs a careful review.

## Left to the web app

Settings, provider sign-in, HTML renders, MCP apps, browser and device previews, voice, usage charts, and workflow and schedule editors. A key to open the current thread in the browser covers these.

## Keeping up with T3

T3's contract is private and changes between releases. For each T3 update: run `make test`, run neotea against the new server, and read the changes in `packages/contracts`. Record the version last checked here.

Last checked: server 0.1.18.
