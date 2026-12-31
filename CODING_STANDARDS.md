# Coding standards

`make lint` and `tests/core_boundaries.lua` cover the mechanical rules.

## Principles

- **As close to T3's web client as a terminal allows**, for personal use first.
- **Neovim first.** Use buffers, filetypes, highlight groups, mappings, autocommands and commands that users already know how to change.
- **Hand over, don't rebuild.** Diffs, pickers, editors and terminals are the user's choice. Give them the data in a standard form: a buffer with a filetype, `vim.ui.select`, `vim.ui.open`.
- **Files, not settings screens.** A client setting is an option in `setup()` with T3's name and default. A server setting is read from that machine's server and never copied into Lua.
- **T3's names.** An action or option that exists in T3 has the same name here, from `packages/contracts/src/keybindings.ts` and `settings.ts`. An action with a dot in its name is T3's. One without is ours.
- **Add things when they are needed.** No option or hook without a use today.

Most of the rules below come from bugs that reviews found here.

## Approvals

- **Shown in full.** Everything the user approves is on screen first: every field the server sends, with hidden characters escaped and line breaks visible, so a value cannot pass for another row.
- **Still the same.** An approval is refused if the request changed, was covered or was never fully in view.

## Late replies

- **Check before use.** After every wait, a callback confirms that the thread, machine and snapshot it started with are still current. Ids repeat across machines, so compare the machine too.
- **Drafts survive.** Text and attachments stay in the draft until the server accepts them.

## Server data

- **Contain the damage.** One malformed row, item or event is skipped. One failed request fails that request. The connection and the other threads carry on.
- **Callbacks cannot break the connection.** A callback that raises never stops a reconnect or another callback.
- **Commit state last.** Parse first, then move cursors and sequence numbers, so a failed parse cannot mark data as seen.

## Secrets

- **Tokens and pairing links stay hidden.** Never in argv, a log, a message, an error or the command history.
- **Server text is untrusted.** Strip control characters before drawing it, and never evaluate it.

## The interface

- **Leave the user's Neovim alone.** No change to global options, colours or windows outside neotea's tab. Closing the tab restores everything. One exception: `pumheight` and `pummaxwidth` exist only as global options, so they change while the completion menu is open.
- **A redraw moves nothing.** Cursor, scroll position, selection, folds and draft stay. The view follows the end only if the cursor is there, or the user scrolled down to the end and has not moved the cursor since.
- **Streaming stays smooth** in a thread with 300 entries: throttle redraws and cache drawn entries.
- **Act on what was on screen.** A choice made in a picker goes to the thread and machine that were open when it appeared, or nowhere.

## Keys

A new default key follows these rules, in this order. `README.md` and `doc/neotea.txt` list every default, and a test compares them with `keys.lua`.

1. Motions, search and visual mode keep working in every area, and editing in the message box. `Tab` and `Shift-Tab` are the exception.
2. A plain key acts on what is under the cursor, or moves between areas: `Enter`, `a`, `d`, `i`, `q`.
3. `]x` and `[x` go to the next and previous thing.
4. Every other command is `<localleader>` and a letter. Not `g`: Neovim uses most of it.
5. `g?` shows the keys, in every area.

## Failures

- **Say so.** The user sees that something failed or is out of date. A saved copy never passes for current data.

## Design

- **One owner per rule.** A decision such as "which threads are visible" is made in one module, and the others read the result. Components receive resolved values, since users replace them.
- **T3's behaviour is the reference.** Where neotea differs on purpose, the difference is written in `tests/T3.md`, or in an ADR if it was a hard choice.
- **Look at T3 before you build.** For anything visible, first find out what T3's web client does: sizes, order and labels, one item and many, a click, loading and failure. Its code is minified but searchable in `~/.t3/runtime/versions/<version>/client/assets/`.
- **T3 decides what is shown, Neovim how you control it.** What appears, how it is arranged and what happens come from T3, as far as a terminal allows. Keys, motions, and opening things in the user's own tools come from Neovim.
- **Show the match.** The pull request for a visible change has a short table of what T3 does and what neotea does, and a picture of the result. A size or arrangement taken from T3 has a test.

## Tests

- **A bug fix comes with a test that fails without it.**
- **Tests do not depend on the machine:** checkout path, window size, timing or the user's config.
