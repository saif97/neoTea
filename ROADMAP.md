# Roadmap

neotea aims for T3 Code's everyday features, done the Neovim way. It does not copy the whole app: see the principles in [SPEC.md](SPEC.md). This is a list of ideas in a rough order, not a commitment. Add things as daily use calls for them.

## Works today

Live threads, streaming, send and steer, stop, approve and decline, questions, new thread, settle, earlier messages, step output, send a selection, thread diff.

## Now: several machines

Essential for daily use, so it comes before other features. The core is done: connections, routing, pairing and `setup()`. The interface still needs a filter by machine and a machine choice for new threads.

- Connect to several T3 environments at once, each with its own token and status. One going offline doesn't affect the others.
- One thread list for all of them, showing each thread's machine, with a way to show only one.
- Everything on a thread goes to the machine it lives on. A new thread asks which machine and project.
- Machines are listed in `setup()`. Pair with a link from `t3 pair`, again every 30 days. Renewing by itself needs DPoP.
- Reach them over Tailscale. Plain HTTP is allowed only on this machine and on tailnet addresses, because Tailscale encrypts the traffic.
- Not now: T3 Connect, SSH, LAN and public HTTPS.

## Next: daily use

1. **Find a thread**: through `vim.ui.select`, so it uses the picker the user already has.
2. **Model, effort and permission mode**: pick them for a new thread and change them on an open one.
3. **Notifications**: tell me when a thread finishes or needs me, also when neotea is closed.
4. **Queue a message**: hold a follow-up for the next turn, and edit or send it early.
5. **Composer completion**: `@` files, `/` commands and `$` skills, through Neovim's own completion.
6. **Attachments**: files, and images from the clipboard.

## Then: working on code

7. **Bring your own tools**: let users choose what opens a diff, a project or a file, such as their diff plugin or another editor.
8. **Plan mode**: read a plan, then accept it or ask for changes.
9. **Worktrees and branches**: choose where a new thread runs, and open its folder in Neovim.
10. **Terminals**: open a thread's terminals in Neovim.
11. **Rewind**: edit an earlier message, with or without reverting files.
12. **Commit, push and pull requests** from a thread.

## Later

Pin, snooze, rename and archive threads. Side chats and subagents. Search inside messages. Images in the terminal.

**Pairing that renews itself.** Today a paired machine has to be paired again every 30 days. T3 renews only sessions bound to a signing key (DPoP, ES256 on P-256). Sign with the system's OpenSSL through LuaJIT's FFI: a trial with `libcrypto.so.3` signed and verified in about 1 ms. Don't write any cryptography ourselves. Without a usable OpenSSL, as on a stock macOS, keep the 30 days. A wrong FFI call can crash Neovim, so this needs a careful review.

## Left to the web app

Settings, provider sign-in, HTML renders, MCP apps, browser and device previews, voice, usage charts, and workflow and schedule editors. A key to open the current thread in the browser covers these.

## Keeping up with T3

T3's contract is private and changes between releases. For each T3 update: run `make test`, run neotea against the new server, and read the changes in `packages/contracts`. Record the version last checked here.

Last checked: server 0.1.18.
