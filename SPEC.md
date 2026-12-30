# neotea spec

A Neovim client for T3 Code. Plain Lua, no helper process, no plugin dependencies. Personal use first.

It must look and feel as close to the T3 web UI as a terminal allows.

## Principles

- **Neovim first.** Use buffers, filetypes, highlight groups, mappings, autocommands and commands that users already know how to change. T3's features come over only when they make sense here.
- **Files, not settings screens.** Everything is configured in Lua through `setup()`.
- **T3's settings live where T3 keeps them.** A client setting (look and behaviour) is an option in `setup()` with T3's name and default, added when someone needs another value and Neovim has no way of its own. An unknown name gives a warning. A server setting is read from that machine's server and never copied into Lua.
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
| `http` | The only place that opens a socket: address check, HTTP requests, streamed uploads, WebSocket upgrade |
| `entries` | T3 items to entries and steps |
| `connection` | One environment's connection: token, identity check, pairing, requests, streams, reconnecting |
| `models` | What may be chosen on one machine, and T3's defaults for a new thread: models, effort levels, permission modes. No I/O |
| `threads` | T3 thread rows to one store per environment, and the merged list. No I/O |
| `view` | One thread's snapshot, events and history pages to its content. No I/O |
| `cache` | Copies of threads seen before, in memory and on disk. No sockets |
| `attachments` | Local files to attach: T3's limits, reading in chunks, the hash, the clipboard. No sockets |
| `api` | The contract below: routes every call to its environment by id |

| `lua/neotea_ui/` | Job |
|---|---|
| `draw`, `highlights`, `keys`, `format`, `markdown` | Drawing and formatting helpers |
| `layout` | Windows and popups |
| `components/*` | Context to rows. No API calls |
| `drafts` | Message buffers and their attachments, which outlive the tab |
| `requests` | Whether a request on screen may be answered |
| `details` | What the info card shows that the server has to be asked for |
| `screen` | State to a drawn screen |
| `find` | Find a thread: all threads in `vim.ui.select` |
| `queue` | Pick a queued message and edit it, send it early or remove it |
| `completion` | Ask for matches at the cursor and open Neovim's completion menu |
| `actions` | What keys and clicks do |
| `init` | Opening, closing, autocommands, the commands |

`tests/core_boundaries.lua` enforces these rules.

`plugin/neotea.lua` defines the commands and loads nothing else until one is used. `lua/neotea/init.lua` holds `setup()` and the functions a config calls, and loads the interface only when one runs.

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

Commands: `:Neotea` (open or focus), `:NeoteaSend` (takes a range: put the selection in the message box), `:NeoteaAttach [path]` (attach a file to the open thread's draft: the current buffer's file without a path; completes files), `:NeoteaFind` (find a thread), `:NeoteaDiff` (the open thread's patch in a normal buffer with `filetype=diff`), `:NeoteaPair [name]` (pair with another machine; asks for the link in a hidden prompt), `:checkhealth neotea`.

`require("neotea").attach(path)` does what `:NeoteaAttach path` does, for file explorers. Without a path it takes the current buffer's file.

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
api.thread(id)                   -- Thread or nil. Also finds subagents' threads
api.watch(id)                    -- keep this thread's entries live; replaces the previous watch; nil stops
api.on(event, fn)                -- returns an unsubscribe function
                                 -- "environments" (), "threads" (), "thread" (id)
api.load_earlier(id, cb)
api.send(id, text, cb, attachments)   -- starts a turn, or steers the running one. `attachments` (optional) go with it, see below
api.queue(id, text, cb, attachments)  -- queue after the active turn on an existing thread
api.queued(id, run, action, value, cb)  -- run = queue item id. "edit" takes text, "steer" takes the active run id, "start" and "cancel" take nil
api.complete(id, choice, prefix, query, cb)  -- id and choice as for options(). "@", "/" or "$". Query excludes prefix. Returns { word, menu? }[]
api.stop(id, cb)
api.respond(id, request_id, decision, cb)   -- "accept" | "decline"
api.answer(id, request_id, answers, cb)     -- answers: question id -> an option's value or typed text, or a list of them
api.create({ project_id, text, model, effort, mode, attachments }, cb)  -- result: thread id. model, effort and mode are ids from options(), or nil for T3's defaults
api.options(id, choice, cb)      -- what may be chosen for a thread, or for a new one on a project; see below
api.choose(id, what, value, cb)  -- what = "model"|"effort"|"mode"; value is an id from options(); on an open thread. cb(err, note)
api.settle(id, settled, cb)
api.step_detail(id, step_id, cb) -- result: { detail, diff }; for a step with `deferred`
api.diff(id, cb)                 -- result: unified patch text for the whole thread
api.machine(id, cb)              -- load of the machine of a thread or project: { cpu, memory, disk }, cpu from 0 to 1, the others { used, total } in bytes
api.limits(id, cb)               -- what is left of its provider's limits: { name, left }[], left from 0 to 100; empty if T3 has no numbers
api.changes(id, cb, patch)       -- its folder against the base branch, committed or not: { added, removed, base, patch }, or nil. The text only if patch is true
api.attach(id, path, current, cb)       -- read a file for a thread, or for a project that has no thread yet. current = what the draft holds
api.attach_clipboard(id, current, cb)   -- the same for the image on the clipboard
api.detach(attachment)           -- take one off: stops it and deletes it on its machine
-- also the event "attachment" (attachment): its state or progress changed
```

### Attachments

`attach(id, path, current, cb)` first refuses what T3 would, with T3's words, and sends nothing: `cb(err)`. The limits are T3's (`chatAttachment.ts`, 0.1.18): 100 attachments per message, 10 MB per image and 80 MiB of images, and per file what the machine says in `server.getConfig` (`environment.capabilities.fileAttachments.maxUploadBytes`, at most 2 GiB; a machine that says nothing takes no files). An image is a PNG, JPEG, GIF or WebP by its first bytes. Anything else goes up as a plain file. Then `cb(nil, attachment)` comes at once, and the file is read and sent behind it:

```lua
Attachment = {
  id, name, size, kind,   -- kind = "image"|"file"
  path, host, environment,
  state,                  -- "reading"|"uploading"|"ready"|"failed"
  progress,               -- 0 to 1
  error,                  -- why it failed, fit to show
}
```

- **The file is read when it is attached**: its size and a hash are noted (the hash of the hashes of 1 MiB chunks, so no more than a chunk is in memory). The upload is read again in the same chunks and fails if what went out differs. At send time a file whose size or time changed is read once more, and a different hash refuses the send. That attachment stays, failed, and has to be removed and attached again.
- **Order, as in T3's web client**: `attachments.createUploadUrl` (an image goes without `type`, a file with `type = "file"`), then a POST of the bytes to the signed address, which takes no token, then at send `assets.createUrl` to see that T3 still has it (made again if not), then the message with `{ type, id, name, mimeType, sizeBytes }` for each. A file past 50 MiB is written with `sizeBytes` at that cap and its real size in `fullSizeBytes`. A message with attachments and no text carries T3's own text for it. A send makes T3 claim the uploads for the thread (a first message needs its thread id from us, so `create` makes one). Then, as in T3's clients, `attachments.delete` follows, which does nothing to a claimed upload. It also deletes the upload of one that is removed, whose transfer fails, or that is still held when neotea ends.
- **One machine.** An attachment belongs to the machine of the thread or project it was attached for. Sending it anywhere else fails. Its upload goes to that machine only.
- **`send`, `queue` and `create` with attachments** wait for those still going up, try again those that failed, and fail with all of them kept. Nothing is changed but their states.
- A machine that goes offline fails what was on its way. They stay for a retry.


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
  changes,      -- { added, removed }?     (when known) by this thread's own turns; see api.changes for the folder
  parent,       -- id?: the thread that started this one, for a subagent
  subagents,    -- { key, id, title, running, at }[], running ones first, then newest. at = started, or ended. No id if its
                -- thread is gone. (only while watched)
  loaded,       -- boolean: entries are present
  has_earlier,  -- boolean
  active_run, active_status, -- id and status of the latest active, non-queued run in the thread stream, if any
  queue_held,   -- true if any queued run is paused, including hidden runs
  suggestion,   -- string?: the message T3 suggests next, for the latest run once it completed (only while watched)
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
    { kind = "user", id, text, at, attachments = { name, size, kind }[] }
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
- Live updates come from `subscribeShell` and `subscribeThread`. Reconnect with backoff and resync from the last event seen.
- **Going back to a thread** works as in T3's apps. Its copy shows at once, and `subscribeThread` with `afterSequence` and `eventLogId` brings what came after it. The server sends a snapshot instead if that is too much or its history is another one. A thread with a subagent at work shows its copy and loads a snapshot, since a replay can miss the subagent's end. If a copy cannot be resumed it is dropped and a snapshot loaded. If that fails too, an error entry below what is shown says so.
- **Copies** stay in memory for 5 minutes and on disk in `stdpath("cache")/neotea/threads/`, one JSON file per thread, mode 0600, named by a hash of the server's id and the thread's. They are written when you leave a thread, its machine goes offline or Neovim quits. Not while streaming, unlike T3: a crash only means more to catch up on. None over 4 MB, as in T3. The copy of a thread deleted while we are connected goes at once. Any other goes 30 days after it was last written.
- **Address.** There is no TLS, so plain HTTP goes only to loopback and to Tailscale addresses (100.64.0.0/10, fd7a:115c:a1e0::/48). On every connect the name is resolved, that address is checked, and the socket opens to it. Anything else is refused before a socket exists. A name with several addresses gets about 4 seconds for each, until one answers as T3. Others use 100.64.0.0/10 too, so on every connection that isn't loopback our own end must have a Tailscale address before anything is sent. So machines behind a Tailscale subnet router are not supported. Proxy variables are ignored.
- **Identity.** The first request is `/.well-known/t3/environment`, without credentials. The token is sent only if the environment id is the one it was issued for. If not, that environment stops and says so. On this machine the expected id is the one in `~/.t3/userdata/environment-id`.
- **Tokens.** Scopes `orchestration:read`, `orchestration:operate` and `filesystem:read` for file search. Attachments need no more: `attachments.createUploadUrl` and `attachments.delete` take `orchestration:operate`, `assets.createUrl` takes `orchestration:read`, and the signed upload address takes none. Older local tokens are replaced automatically. Pair older remote sessions again for file search. One file per environment in `stdpath("state")/neotea/`, named by the machine's name and not its address, mode 0600, with the environment id. The ids of threads and projects come from the name and the address: a name pointed at another address is another machine. Never put a token or pairing link in argv, a log, a message, an error or the command history.
- **Shared computers** are not covered: while T3 is stopped, another local user could take its port, repeat its public environment id and receive the token.
- **This machine** gets a 30-day token from `t3 auth session issue`, and a new one on 401.
- **Other machines** are paired: the code in the link is traded at `/oauth/token` for a bearer token. Only the code is used; the address comes from `setup()`. T3 fixes such a token at 30 days and renews only DPoP-bound sessions, so pair again after that. On 401 the token is deleted and the environment asks for a new pairing.
- A version mismatch or bad payload gives a clear `offline` message, never a stack trace.

## Interface

- Opens in its own tabpage, inside the user's normal config. It must not change global options, colours or windows outside that tab. Closing the tab restores everything.
- The sidebar opens at `sidebar_width`. Dragging its edge or a window command changes it until neotea closes. A resize caused by the terminal or by `winwidth` does not. `winwidth` and `winheight` never stretch neotea's windows on focus.
- Components: `sidebar`, `conversation`, `composer`, `card`, `help`. Each is one file returning a table. A user replacement has the same shape. Document the shape in the README.
- **Keys.** Every action has a named key that the user can change. `lua/neotea_ui/keys.lua` lists them. A new default follows these rules, in this order:
  1. Motions, search and visual mode keep working in every area, and editing in the message box. `Tab` and `Shift-Tab` are the exception.
  2. A plain key acts on what is under the cursor, or moves between areas: `Enter`, `a`, `d`, `i`, `q`.
  3. `]x` and `[x` go to the next and previous thing.
  4. Every other command is `<localleader>` and a letter. Not `g`: Neovim uses most of it.
  5. `g?` shows the keys, in every area.
- The help groups the keys by where they work, and shows the local leader as the key it is. Every mapping has a `desc`. `README.md` and `doc/neotea.txt` list every default, and a test compares them with `keys.lua`.
- `find` (ours, `<localleader>/`) offers every thread of every machine through `vim.ui.select` with `kind = "neotea_thread"`. Choosing one opens it, undoing a machine filter or a folded settled group if they hide it.
- **Info card.** Asks for its machine's load every 5 seconds, the changes every 30 and when a run starts or ends, and the limits every 5 minutes, only while it is on screen. Rows without a value are left out, so no "Unavailable". Changes counts the folder against the base branch, as T3 does, and the thread's own turns where there is none.
- **Subagents** show in the card under Lineage, the running ones by name. `agents` (ours, `<localleader>r`) offers them and the parent thread through `vim.ui.select` with `kind = "neotea_agent"`. `changes` (ours, `<localleader>D`) opens what Changes counts, and `diff.toggle` only what the thread's turns did.
- Working threads go into a Working fold above Settled, closed at first, as in T3. A thread that finishes, fails or needs you comes back to the list. The open thread shows even when the fold is closed. `working` (ours, `<localleader>w`) opens and closes it. A working thread stays in the fold when its machine is not online, and says Offline or Connecting there.
- `queue` (`Ctrl-s`) leaves a follow-up with T3. It stays out of the conversation until it starts. `queued` (`<localleader>q` or a click on the count) offers removal and, for `editable` items, editing in a separate buffer. Start is available when idle. Starting a paused message resumes the whole queue. Steering requires an active run that isn't waiting and an item without `own_turn`.
- Before a queue action, verify the same UI, thread and environment are on screen and connected. Edit and remove require the selected item to be unchanged and still queued. Start and steer require the entire queue, `queue_held` and `active_run` to match the picker snapshot and `active_status` to be different from `waiting`.
- **Suggested message.** The empty message box shows `suggestion` as its hint, unless the thread works, a send is under way or its machine is not online. `suggestion` (ours, `Tab` in insert mode) puts it in the box and sends nothing. Without one, the key is Neovim's own. It comes from `subscribePromptSuggestion`. T3's `promptSuggestionsEnabled` decides whether any are made.
- Completion runs after a short pause or on `complete` (`Ctrl-Space`). Search the worktree or project on its own machine for `@` files. Use the provider's workspace catalogue when available for `/` commands and `$` skills. Ignore stale replies. While the menu is open, `Enter` accepts without sending.
- `machine` (ours, `<localleader>M`) shows the threads of one machine or of all, through `vim.ui.select`. The choice lasts until neotea closes.
- **Several machines** use the layout of one, and a machine that comes or goes moves nothing. The title row of the list names the machine shown, if not all. The `machine` picker says which are not online, and why. As in T3, only a working thread says that its machine is not online: other threads show what was last known. For the open thread the frame of the message box says it, with the reason, and a draft does not hide it.
- `modelPicker.toggle`, `composer.effort` and `composer.mode` (T3's names, `<localleader>m`, `<localleader>e`, `<localleader>p`) choose the model, effort and permission mode through `vim.ui.select`. A click on the model, effort or mode in the message box does the same. On an open thread the choice goes to the thread and machine that were on screen when the picker opened. If either has changed by the time you choose, nothing is sent and it says so. On a new thread the choice stays with its draft until the thread is created, and a failed create keeps it. Without a choice nothing differs from before. Full access is labelled in the list, is never first and is never marked unless it is in use. Nothing but the mode picker changes the mode.
- **Attachments** show as rows between the top of the message box's frame and the box, one each, with name, size and state (`reading`, `uploading 42%`, `ready`, `failed: why`). At most five rows: more are counted in the last. They belong to the draft of their thread. Switching threads, closing neotea and a failed send keep them with it, and a machine that is offline takes no new ones. Quitting Neovim ends them. `pasteImage` (`<localleader>y`) attaches the image on the clipboard with the first of `wl-paste`, `xclip` and `pngpaste` that is installed, run with a list of arguments and never a shell. `attachments` (`<localleader>l`) moves into the rows: `Enter` or a click opens the file (an image in the system's viewer, with `vim.ui.open`, any other file in a new tab), `detach` (`x`) removes it. There is no key for a path: `:NeoteaAttach` and `attach()` do that. Sending is refused while a send is under way. A failed upload is tried again by the next send. Names of sent attachments are the server's text.
- Markdown: headings, nested lists, bold, inline code, links, quotes, tables, rules, fenced code and diffs. Use Tree-sitter highlighting for fenced code when a parser exists.
- A redraw keeps the cursor, scroll position, visual selection, folds and draft. It follows the end only when the cursor is already there. A draft belongs to its thread, and a failed send keeps it.
- Streaming stays smooth in a thread with 300 entries: throttle redraws and cache rendered entries.
- Text from the server is untrusted: strip control characters, and never evaluate it.

## Not in this version

Terminals, other ways to attach (drag and drop, pasted text), worktree selection, search inside messages, image rendering, HTML renders, HTTPS, DPoP, T3 Connect, SSH, LAN addresses.

## Tests

`make lint` runs [Selene](https://github.com/Kampfkarren/selene).

`make test` runs headless Neovim with no plugins. It covers WebSocket framing, item-to-entry mapping from recorded and redacted fixtures, several machines, pairing and reconnecting against `tests/server.lua` (also attachments, with uploads counted but never kept), and UI rendering against `tests/mock_api.lua`.
