# neotea spec

A Neovim client for T3 Code. Plain Lua, no helper process, no plugin dependencies. Personal use first.

It must look and feel as close to the T3 web UI as a terminal allows.

## Principles

- **Neovim first.** Use buffers, filetypes, highlight groups, mappings, autocommands and commands that users already know how to change. T3's features come over only when they make sense here.
- **Files, not settings screens.** Everything is configured in Lua through `setup()`.
- **T3's names.** An action or option that exists in T3 has the same name here: `thread.settle`, `sidebar.toggle`. Names come from `packages/contracts/src/keybindings.ts` and `settings.ts`. An action with a dot in its name is T3's. One without a dot is ours.
- **Don't rebuild tools.** Diffs, pickers, editors and terminals are the user's choice. neotea hands over the data in a standard form, such as a buffer with a filetype, `vim.ui.select` or `vim.ui.open`.
- **Add things when they are needed.** No option or hook without a use today.

## Two directories

| Directory | Holds | Rule |
|---|---|---|
| `lua/neotea/` | The plugin: config, connection, state, actions, commands | Never draws a window or defines a highlight |
| `lua/neotea_ui/` | The interface: layout, components, highlights, keys | Never talks to the server or names a T3 field or command. Requires only `neotea.api` and `neotea.config` from the core |

### Modules

Each module has one job and requires only modules above it in its table.

| `lua/neotea/` | Job |
|---|---|
| `config` | Options and their defaults, the only copy |
| `ws` | WebSocket frames |
| `entries` | T3 items to entries and steps |
| `connection` | Token, sockets, requests, streams, reconnecting |
| `threads` | T3 thread rows to the thread list and its statuses. No I/O |
| `view` | One thread's snapshot, events and history pages to its content. No I/O |
| `api` | The contract below: events, subscriptions, commands |

| `lua/neotea_ui/` | Job |
|---|---|
| `draw`, `highlights`, `keys`, `stats`, `format`, `markdown` | Drawing and formatting helpers |
| `layout` | Windows and popups |
| `components/*` | Context to rows. No API calls |
| `drafts` | Message buffers, which outlive the tab |
| `requests` | Whether a request on screen may be answered |
| `screen` | State to a drawn screen |
| `actions` | What keys and clicks do |
| `init` | Opening, closing, autocommands, the commands |

`tests/core_boundaries.lua` enforces these rules.

`plugin/neotea.lua` defines the commands and loads nothing else until one is used.

## Setup

Works with no `setup()` call. All fields are optional.

```lua
require("neotea").setup({
  url = nil,            -- default: origin in ~/.t3/userdata/server-runtime.json
  token_cmd = nil,      -- default: `t3 auth session issue ...` (see Connection)
  ui = {
    highlights = {},    -- name -> nvim_set_hl spec, merged over the defaults
    keys = {},          -- ["thread.settle"] = lhs, a list of them, or false to unmap
    components = {},    -- name -> replacement component
    sidebar_width = 46,
    text_width = 100,
  },
})
```

Commands: `:Neotea` (open or focus), `:NeoteaSend` (takes a range: attach the selection to the message box), `:NeoteaDiff` (the open thread's patch in a normal buffer with `filetype=diff`), `:checkhealth neotea`.

## API: the contract between the directories

`require("neotea.api")`. Callbacks and events run on the main loop. `cb(err, result)`, where `err` is a string fit to show the user, or nil.

```lua
api.start()                      -- connect; safe to call twice
api.shutdown()                   -- close sockets, timers and jobs
api.connection()                 -- { status = "connecting"|"online"|"offline", message = string? }
api.threads()                    -- Thread[] newest activity first; no subagent, archived or deleted threads
api.projects()                   -- { id, title, root }[]
api.thread(id)                   -- Thread or nil
api.watch(id)                    -- keep this thread's entries live; replaces the previous watch; nil stops
api.on(event, fn)                -- returns an unsubscribe function
                                 -- "connection" (), "threads" (), "thread" (id)
api.load_earlier(id, cb)
api.send(id, text, cb)           -- starts a turn, or steers the running one
api.stop(id, cb)
api.respond(id, request_id, decision, cb)   -- "accept" | "decline"
api.answer(id, request_id, answers, cb)     -- answers: question id -> an option's value or typed text, or a list of them
api.create({ project_id, text }, cb)        -- result: thread id; T3's defaults for model and mode
api.settle(id, settled, cb)
api.step_detail(id, step_id, cb) -- result: { detail, diff }; for a step with `deferred`
api.diff(id, cb)                 -- result: unified patch text for the whole thread
```

```lua
Thread = {
  id, title, project_id, project,          -- project = title
  branch, worktree,                        -- string?, boolean
  host,                                    -- machine name
  status,       -- "working"|"needs"|"failed"|"done"|"idle"; done = finished and not yet visited
  settled,      -- boolean
  activity_at,  -- epoch seconds
  model, effort, mode,                     -- display strings: "Opus 5.6", "medium", "Supervised"
  provider,                                -- "claude"|"codex"|"cursor"|"other"
  pr,           -- number?
  context,      -- { used, max }?          (only while watched)
  changes,      -- { added, removed }?     (when known)
  loaded,       -- boolean: entries are present
  has_earlier,  -- boolean
  entries,      -- Entry[], oldest first
}

Entry =
    { kind = "user", id, text, at, attachments = n }
  | { kind = "assistant", id, text, at, streaming }
  | { kind = "work", id, running, seconds, steps = Step[] }
  | { kind = "approval", id, request_id, title, detail, notes, escapes, command, pending, outcome }
      -- notes: optional lines for the app, reason, full access override and option warnings.
      -- command: detail is a shell command. outcome: "approved"|"declined"|"closed", nil while pending
  | { kind = "question", id, request_id, questions, pending, outcome }
      -- questions: { id, header, text, options = { label, description, value, display_value, escapes }[], escapes, multiple, required, custom, minimum, maximum, answer }[]
      -- value: opaque, sent back by api.answer. display_value: escaped when different from label. outcome: "answered"|"closed", nil while pending
  | { kind = "error", id, title, text }
  | { kind = "note", id, text }            -- "Context compacted (189K → 9.8K)", "Stopped"

-- On approvals, questions and options, escapes optionally maps each field name to
-- { first, last }[] of generated escapes, in 1-based inclusive bytes of the displayed string.

Step = { id, kind = "command"|"edit"|"read"|"search"|"tool"|"thinking"|"text", label, status, detail, diff, deferred }
  -- status: T3's own, "pending"|"running"|"waiting"|"completed"|"failed"|"cancelled"|"interrupted"
  -- deferred: T3 left the body out of the snapshot. Fetch it with api.step_detail when the step is unfolded.
```

A finished run shows like the web UI: user message, one folded `work` entry, final reply. Text written midway goes in the fold as a `text` step. A running run shows its text and its steps in order. IDs are stable across updates, so the UI can key fold state on them. Unknown item types become a `tool` step or are skipped. They never raise. One bad thread, row or item never takes down the connection.

## Connection

- Same API as T3's own apps: HTTP snapshots plus Effect RPC over the `/ws` WebSocket. Follow `packages/contracts` in the T3 source (MIT).
- Send `x-t3-orchestration-protocol: 2`. The local server is 0.1.17; the source checkout is 0.1.18.
- Live updates come from `subscribeShell` and `subscribeThread`. Reconnect with backoff and resync from a snapshot.
- Token scopes: `orchestration:read`, `orchestration:operate`, and nothing else unless a listed feature fails without it. Label `neotea`, 30 days. Store it in `stdpath("state")/neotea/` with mode 0600. Reissue on 401. Never put it in argv, a log or an error message.
- Bypass proxy variables for loopback addresses.
- A version mismatch or bad payload gives a clear `offline` message, never a stack trace.

## Interface

- Opens in its own tabpage, inside the user's normal config. It must not change global options, colours or windows outside that tab. Closing the tab restores everything.
- Components: `sidebar`, `conversation`, `composer`, `card`, `help`. Each is one file returning a table. A user replacement has the same shape. Document the shape in the README.
- Every action has a named key that the user can change. `lua/neotea_ui/keys.lua` lists them.
- Markdown: headings, nested lists, bold, inline code, links, quotes, tables, rules, fenced code and diffs. Use Tree-sitter highlighting for fenced code when a parser exists.
- A redraw keeps the cursor, scroll position, visual selection, folds and draft. It follows the end only when the cursor is already there. A draft belongs to its thread, and a failed send keeps it.
- Streaming stays smooth in a thread with 300 entries: throttle redraws and cache rendered entries.
- Text from the server is untrusted: strip control characters, and never evaluate it.

## Not in this version

Terminals, model and mode pickers, attachments, search, image rendering, HTML renders, remote servers other than `url`.

## Tests

`make test` runs headless Neovim with no plugins. It covers WebSocket framing, item-to-entry mapping from recorded and redacted fixtures, reconnecting, and UI rendering against `tests/mock_api.lua`.
