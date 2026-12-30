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
| `http` | The only place that opens a socket: address check, HTTP requests, WebSocket upgrade |
| `entries` | T3 items to entries and steps |
| `connection` | One environment's connection: token, identity check, pairing, requests, streams, reconnecting |
| `models` | What may be chosen on one machine, and T3's defaults for a new thread: models, effort levels, permission modes. No I/O |
| `threads` | T3 thread rows to one store per environment, and the merged list. No I/O |
| `view` | One thread's snapshot, events and history pages to its content. No I/O |
| `api` | The contract below: routes every call to its environment by id |

| `lua/neotea_ui/` | Job |
|---|---|
| `draw`, `highlights`, `keys`, `stats`, `format`, `markdown` | Drawing and formatting helpers |
| `layout` | Windows and popups |
| `components/*` | Context to rows. No API calls |
| `drafts` | Message buffers, which outlive the tab |
| `requests` | Whether a request on screen may be answered |
| `screen` | State to a drawn screen |
| `find` | Find a thread: all threads in `vim.ui.select` |
| `queue` | Pick a queued message and edit it, send it early or remove it |
| `completion` | Ask for matches at the cursor and open Neovim's completion menu |
| `actions` | What keys and clicks do |
| `init` | Opening, closing, autocommands, the commands |

`tests/core_boundaries.lua` enforces these rules.

`plugin/neotea.lua` defines the commands and loads nothing else until one is used.

## Setup

Works with no `setup()` call. All fields are optional. If `setup()` runs again with another list while neotea is open, it connects to the new list and keeps the open thread if its machine is still there.

```lua
require("neotea").setup({
  environments = {      -- default: this machine only, under its host name
    { name = "laptop" },                                     -- no url: the T3 on this machine
    { name = "desktop", url = "http://desktop.example.ts.net:3773" },  -- pair once with :NeoteaPair desktop
  },
  ui = {
    highlights = {},    -- name -> nvim_set_hl spec, merged over the defaults
    keys = {},          -- ["thread.settle"] = lhs, a list of them, or false to unmap
    components = {},    -- name -> replacement component
    sidebar_width = 46,
    text_width = 100,
  },
})
```

Commands: `:Neotea` (open or focus), `:NeoteaSend` (takes a range: attach the selection to the message box), `:NeoteaFind` (find a thread), `:NeoteaDiff` (the open thread's patch in a normal buffer with `filetype=diff`), `:NeoteaPair [name]` (pair with another machine; asks for the link in a hidden prompt), `:checkhealth neotea`.

## API: the contract between the directories

`require("neotea.api")`. Callbacks and events run on the main loop. `cb(err, result)`, where `err` is a string fit to show the user, or nil.

```lua
api.start()                      -- connect; safe to call twice
api.shutdown()                   -- close sockets, timers and jobs
api.started()                    -- whether start() ran and shutdown() has not
api.environments()               -- Environment[] in the order of setup()
api.pair(environment_id, link, cb)  -- trade a link from `t3 pair` for a token, then connect
api.refresh()                    -- try unpaired machines again if a token was saved since, say by another Neovim; no timers
api.threads()                    -- Thread[] of all environments, newest activity first; no subagent, archived or deleted threads
api.projects()                   -- { id, title, root, environment, host }[] of all environments, by title
api.thread(id)                   -- Thread or nil
api.watch(id)                    -- keep this thread's entries live; replaces the previous watch; nil stops
api.on(event, fn)                -- returns an unsubscribe function
                                 -- "environments" (), "threads" (), "thread" (id)
api.load_earlier(id, cb)
api.send(id, text, cb)           -- starts a turn, or steers the running one
api.queue(id, text, cb)          -- queue after the active turn on an existing thread
api.queued(id, run, action, value, cb)  -- run = queue item id. "edit" takes text, "steer" takes the active run id, "start" and "cancel" take nil
api.complete(id, choice, prefix, query, cb)  -- id and choice as for options(). "@", "/" or "$". Query excludes prefix. Returns { word, menu? }[]
api.stop(id, cb)
api.respond(id, request_id, decision, cb)   -- "accept" | "decline"
api.answer(id, request_id, answers, cb)     -- answers: question id -> an option's value or typed text, or a list of them
api.create({ project_id, text, model, effort, mode }, cb)  -- result: thread id. The last three are ids from options(), or nil for T3's defaults
api.options(id, choice, cb)      -- what may be chosen for a thread, or for a new one on a project; see below
api.choose(id, what, value, cb)  -- what = "model"|"effort"|"mode"; value is an id from options(); on an open thread. cb(err, note)
api.settle(id, settled, cb)
api.step_detail(id, step_id, cb) -- result: { detail, diff }; for a step with `deferred`
api.diff(id, cb)                 -- result: unified patch text for the whole thread
```

### Choosing model, effort and permission mode

`options(id, choice, cb)` takes a thread id, or a project id for a thread that does not exist yet. `choice` is what the draft of that new thread holds, `{ model, effort, mode }`, as handed out here; it is ignored for an existing thread. It reads the machine's settings once and returns what that machine, and only that machine, offers:

```lua
Options = {
  models,   -- { id, name, provider, kind, short, legacy, current }[]: ready providers that are on, no hidden models, in T3's order
  efforts,  -- { id, name, current }[], or nil: the levels the model in effect really has, without prompt-injected ones
  modes,    -- { id, name, description, unsafe, current }[]: what the provider supports, the safest first. unsafe = full access
  model,    -- the model in effect, shaped like models[]: the thread's own, or the draft's, or T3's default
}
```

`current` marks what is really in effect: for a thread, what it has. For a new thread, only what its draft was given. Nothing is marked for a draft that has no choice, so T3's default mode is never presented as a pick. The ids are opaque.

`choose` sends T3's own commands: `thread.model-selection.set` for a model or an effort (an effort is the same model with another option), `thread.runtime-mode.set` for a mode. Only the one named is sent. A model change never touches the mode, and a mode change never touches the model. A new model keeps the options it also has, with a value it accepts. If the effort cannot stay, the note in `cb` says so. T3 refuses some changes, and its reason is the error: a provider change or a mode change while a turn runs, if the session cannot switch in place. `create` refuses a model that the machine does not offer, an effort the model lacks, and a mode the provider does not support, before it sends anything.

Thread and project ids are opaque and unique across environments. Every call finds its environment from the id, and there is no default one. To start a thread on a machine, pass the id of a project on it. Request, entry and step ids are T3's own: they are unique within a thread only.

Threads of an environment that goes offline stay in the list as they last were. Calls on them fail at once with "<name> is offline".

```lua
Environment = {
  id,          -- opaque; the same as Thread.environment
  name, url,   -- from setup(); no url means this machine, which needs no pairing
  status,      -- "connecting"|"online"|"offline"|"unpaired"; unpaired = only a new :NeoteaPair helps (never paired, expired,
               -- revoked, or another server answers at that address)
  message,     -- why it is offline or unpaired, fit to show
  expires_at,  -- epoch seconds when a paired machine must be paired again
}

Thread = {
  id, title, project_id, project,          -- project = title
  branch, worktree,                        -- string?, boolean
  environment, host,                       -- the environment's id and its name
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
  active_run, active_status, -- id and status of the latest active, non-queued run in the thread stream, if any
  queue_held,   -- true if any queued run is paused, including hidden runs
  queue,        -- QueueItem[] sorted by position then ordinal, nil when unwatched or disconnected
  entries,      -- Entry[], oldest first
}

QueueItem = {
  id, message, updated, -- run id, user message id, message updatedAt (if present)
  text, held,           -- cleaned text, whether this run is paused
  position, ordinal,    -- queue position (defaults to run ordinal), run ordinal
  editable,             -- complete text unchanged by cleaning, no extra context
  own_turn,             -- fresh context or an output schema requires a separate turn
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

A finished run shows like the web UI: user message, one folded `work` entry, final reply. Text written midway goes in the fold as a `text` step. A running run shows its text and its steps in order. IDs are stable across updates, so the UI can key fold state on them. Unknown item types become a `tool` step or are skipped. They never raise. One bad thread, row or item never takes down the connection, and one bad environment never affects another.

## Connection

- Same API as T3's own apps: HTTP snapshots plus Effect RPC over the `/ws` WebSocket. Follow `packages/contracts` in the T3 source (MIT).
- One direct connection per environment, each with its own socket, token, retry and state. Only the watched thread's environment streams entries.
- Send `x-t3-orchestration-protocol: 2`. Checked against 0.1.18.
- Live updates come from `subscribeShell` and `subscribeThread`. Reconnect with backoff and resync from a snapshot.
- **Address.** There is no TLS, so plain HTTP goes only to loopback and to Tailscale addresses (100.64.0.0/10, fd7a:115c:a1e0::/48). On every connect the name is resolved, that address is checked, and the socket opens to it. Anything else is refused before a socket exists. A name with several addresses gets about 4 seconds for each, until one answers as T3. Others use 100.64.0.0/10 too, so on every connection that isn't loopback our own end must have a Tailscale address before anything is sent. So machines behind a Tailscale subnet router are not supported. Proxy variables are ignored.
- **Identity.** The first request is `/.well-known/t3/environment`, without credentials. The token is sent only if the environment id is the one it was issued for. If not, that environment stops and says so. On this machine the expected id is the one in `~/.t3/userdata/environment-id`.
- **Tokens.** Scopes `orchestration:read`, `orchestration:operate` and `filesystem:read` for file search. Older local tokens are replaced automatically. Pair older remote sessions again for file search. One file per environment in `stdpath("state")/neotea/`, named by the machine's name and not its address, mode 0600, with the environment id. The ids of threads and projects come from the name and the address: a name pointed at another address is another machine. Never put a token or pairing link in argv, a log, a message, an error or the command history.
- **Shared computers** are not covered: while T3 is stopped, another local user could take its port, repeat its public environment id and receive the token.
- **This machine** gets a 30-day token from `t3 auth session issue`, and a new one on 401.
- **Other machines** are paired: the code in the link is traded at `/oauth/token` for a bearer token. Only the code is used; the address comes from `setup()`. T3 fixes such a token at 30 days and renews only DPoP-bound sessions, so pair again after that. On 401 the token is deleted and the environment asks for a new pairing.
- A version mismatch or bad payload gives a clear `offline` message, never a stack trace.

## Interface

- Opens in its own tabpage, inside the user's normal config. It must not change global options, colours or windows outside that tab. Closing the tab restores everything.
- Components: `sidebar`, `conversation`, `composer`, `card`, `help`. Each is one file returning a table. A user replacement has the same shape. Document the shape in the README.
- Every action has a named key that the user can change. `lua/neotea_ui/keys.lua` lists them.
- `find` (ours, `/` in the thread list, `g/` anywhere) offers every thread of every machine through `vim.ui.select` with `kind = "neotea_thread"`. Choosing one opens it, undoing a machine filter or a folded settled group if they hide it.
- `queue` (`Ctrl-s`) leaves a follow-up with T3. It stays out of the conversation until it starts. `queued` (`gq` or a click on the count) offers removal and, for `editable` items, editing in a separate buffer. Start is available when idle. Starting a paused message resumes the whole queue. Steering requires an active run that isn't waiting and an item without `own_turn`.
- Before a queue action, verify the same UI, thread and environment are on screen and connected. Edit and remove require the selected item to be unchanged and still queued. Start and steer require the entire queue, `queue_held` and `active_run` to match the picker snapshot and `active_status` to be different from `waiting`.
- Completion runs after a short pause or on `complete` (`Ctrl-Space`). Search the worktree or project on its own machine for `@` files. Use the provider's workspace catalogue when available for `/` commands and `$` skills. Ignore stale replies. While the menu is open, `Enter` accepts without sending.
- `machine` (ours, `gm`) shows the threads of one machine or of all, through `vim.ui.select`. The choice lasts until neotea closes.
- `modelPicker.toggle`, `composer.effort` and `composer.mode` (T3's names, `go`, `ge`, `ga`) choose the model, effort and permission mode through `vim.ui.select`. A click on the model, effort or mode in the message box does the same. On an open thread the choice goes to the thread and machine that were on screen when the picker opened. If either has changed by the time you choose, nothing is sent and it says so. On a new thread the choice stays with its draft until the thread is created, and a failed create keeps it. Without a choice nothing differs from before. Full access is labelled in the list, is never first and is never marked unless it is in use. Nothing but the mode picker changes the mode.
- Markdown: headings, nested lists, bold, inline code, links, quotes, tables, rules, fenced code and diffs. Use Tree-sitter highlighting for fenced code when a parser exists.
- A redraw keeps the cursor, scroll position, visual selection, folds and draft. It follows the end only when the cursor is already there. A draft belongs to its thread, and a failed send keeps it.
- Streaming stays smooth in a thread with 300 entries: throttle redraws and cache rendered entries.
- Text from the server is untrusted: strip control characters, and never evaluate it.

## Not in this version

Terminals, attachments, worktree selection, search inside messages, image rendering, HTML renders, HTTPS, DPoP, T3 Connect, SSH, LAN addresses.

## Tests

`make test` runs headless Neovim with no plugins. It covers WebSocket framing, item-to-entry mapping from recorded and redacted fixtures, several machines, pairing and reconnecting against `tests/server.lua`, and UI rendering against `tests/mock_api.lua`.
