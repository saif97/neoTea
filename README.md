<img src="assets/icon.svg" width="64" height="64" alt="">

# neotea

A Neovim client for [T3 Code](https://t3.codes). Read threads, send messages, approve requests and review changes without leaving Neovim.

![neotea with a list of threads, a conversation and an info card](assets/screenshot.png)

It is plain Lua with no plugin dependencies. It opens in its own tab and leaves the rest of your Neovim alone.

## Install

You need Neovim 0.12, a true-colour terminal, and T3 Code on this machine or on another one in your Tailscale network. neotea speaks T3's protocol 2 and was last checked with server 0.1.18. For this machine, the `t3` command must be on your `PATH`.

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "saif97/neoTea" }
```

Without a plugin manager, clone the repo into Neovim's package directory:

```sh
git clone https://github.com/saif97/neoTea.git ~/.local/share/nvim/site/pack/plugins/start/neoTea
```

Restart Neovim and run `:Neotea`. Run `:helptags ALL` once to get `:help neotea`. You don't have to call `setup()`.

lualine draws its winbar over neotea's title row. If you use one, turn it off there:

```lua
require("lualine").setup({ options = { disabled_filetypes = { winbar = { "neotea", "neotea-compose" } } } })
```

Run `:checkhealth neotea` if something is wrong.

## Several machines

List them in `setup()`. One without a `url` is this machine. Without a list, neotea uses this machine only.

```lua
require("neotea").setup({
  environments = {
    { name = "laptop" },
    { name = "desktop", url = "http://desktop.your-tailnet.ts.net:3773" },
  },
})
```

Then pair with each other machine:

1. T3 must listen on its Tailscale address there: `t3 serve --host $(tailscale ip -4)`. For the background service, put that address in `service.env` as `T3CODE_HOST`, or run `t3 up --lan`, which opens your local network too.
2. Run `t3 pair --label neotea` there. The link works once, for five minutes.
3. Run `:NeoteaPair desktop` here and paste the link.

A pairing lasts 30 days. `:checkhealth neotea` says when to pair again.

File search with `@` needs `filesystem:read`. If you paired before file search was added, repeat steps 2 and 3 for that machine. neotea replaces older local tokens automatically.

neotea has no TLS. It only connects to this machine and to Tailscale addresses, where Tailscale encrypts the traffic.

### Using them

The thread list shows the threads of every machine, newest first. Each thread names its machine.

Working threads fold away above the settled ones. One that finishes, fails or needs you comes back to the list.

Press `<localleader>M` to see the machines: the online ones and the rest, and for the selected one its address, load, threads and how long it is paired. Move with `j` and `k`, and close with `q`.

| Key | What it does | Name |
|---|---|---|
| `Space` | Show or hide the machine's threads | `toggleMachine` |
| `p` | Pair with the machine | `pairMachine` |
| `r` | Connect to it again | `reconnectMachine` |
| `x` | Forget the pairing | `forgetMachine` |

The shown machine, or how many there are, stands beside `neotea` at the top of the list. The choice stays until you close neotea.

`x` deletes the token on this computer only. To end its access, revoke it in T3 on that machine. When the open thread's machine is not online, the frame of the message box says why.

Threads of a machine that is not online keep their place and show what was last known. One that was working says Offline or Connecting instead, since whether it still works is unknown. Sending, approving or stopping there says the machine is offline. Your draft stays.

A thread you opened before shows at once, and then catches up. For this neotea keeps a copy of it in `stdpath("cache")/neotea/threads/`, in plain text that only your user can read. A copy goes when the thread is deleted while neotea is connected, or 30 days after it was last written. You can delete the folder at any time.

`<localleader>n` asks for a project when there are several. The first is that of the open thread, or else the one with the latest thread. Each is labelled with its machine. Only projects of the machines shown are offered. Machines that are not online are left out.

The info card shows CPU, memory and disk of the machine the thread runs on.

With one machine, the list is the same and names no machines.

## Some projects

Press `<localleader>P` to show some projects or all. Your own picker opens, because neotea uses `vim.ui.select`: choose one after the other, and press `Esc` when you are done. The shown project, or how many there are, stands beside `neotea` at the top of the list.

`<localleader>/` then finds only their threads, and `<localleader>n` offers only them. With one project shown, `<localleader>n` starts there without asking.

A project belongs to one machine. While that machine is not shown, the project does not count. It is still chosen when the machine is shown again.

## Commands

| Command | What it does |
|---|---|
| `:Neotea` | Open neotea, or go to its tab |
| `:NeoteaSend` | Put the selected lines in the message box |
| `:NeoteaAttach [path]` | Attach a file to the message. Without a path, the file of the current buffer |
| `:NeoteaDiff` | Open the thread's changes in a diff buffer |
| `:NeoteaFind` | Find a thread in all machines or in the projects shown, opening neotea first |
| `:NeoteaPair` | Pair with another machine from `setup()` |

## Keys

Press `g?` anywhere in neotea to see its keys, grouped by where they work. `:help neotea-keys` has them too, and every mapping has a description for `:map` and which-key.

The defaults follow a few rules:

- Motions, search and visual mode work as in any buffer, and so does editing in the message box. `Tab` is the exception.
- A plain key acts on what is under the cursor, or moves between areas: `Enter`, `a`, `d`, `i`, `q`.
- `]t` and `[t` go to the next and previous thread.
- Everything else starts with `<localleader>`, Vim's prefix for keys of one kind of buffer. It is `\` unless you set `vim.g.maplocalleader`. Set it before neotea opens.

The name in the last column is what you use to change a key. A name with a dot is T3 Code's own name for the action. A name without one is ours.

| Key | What it does | Name |
|---|---|---|
| `Tab`, `Shift-Tab` | Next or previous area | `workspace.focusNext`, `workspace.focusPrevious` |
| `i` | Write a message | `write` |
| `Enter` | Send, or accept a completion while the menu is open | `send` |
| `Tab` | In insert mode with an empty message box: use the message T3 suggests | `suggestion` |
| `Ctrl-s` | Queue the message for the next turn | `queue` |
| `<localleader>q` | Edit, send or remove a queued message | `queued` |
| `<localleader>y` | Attach the image on the clipboard | `pasteImage` |
| `<localleader>l` | Go to the attachments above the message box | `attachments` |
| `x`, `dd` | In the attachments: remove the one under the cursor | `detach` |
| `Ctrl-Space` | Ask for completions in insert mode | `complete` |
| `Ctrl-j`, `Shift-Enter` | New line in the message | `newline` |
| `Esc` | Back to the conversation | `leave` |
| `Enter` | Open, unfold or pick what is under the cursor. In the attachments: open the file | `activate` |
| `l` | Open what is under the cursor, in the thread list | `enter` |
| `Ctrl-c` | Stop the agent | `thread.stop` |
| `a` | Approve a request, or send your answers | `accept` |
| `d` | Decline a request | `decline` |
| `]t`, `[t` | Next or previous thread | `thread.next`, `thread.previous` |
| `j`, `k` | Move in the thread list | `down`, `up` |
| `<localleader>n` | New thread | `chat.new` |
| `<localleader>/` | Find a thread in your own picker: all machines or the projects shown, settled ones last | `find` |
| `<localleader>M` | Show the machines | `machine` |
| `<localleader>P` | Show the threads of some projects, or of all | `project` |
| `<localleader>m` | Choose the model | `modelPicker.toggle` |
| `<localleader>e` | Choose the effort | `composer.effort` |
| `<localleader>p` | Choose the permission mode | `composer.mode` |
| `<localleader>s` | Settle the thread, or bring it back | `thread.settle` |
| `<localleader>w` | Show or hide working threads. The open thread always shows | `working` |
| `<localleader>h` | Show or hide settled threads | `settled` |
| `<localleader>o` | Load earlier messages | `earlier` |
| `<localleader>d` | Open the thread's changes in a diff buffer | `diff.toggle` |
| `<localleader>D` | Open all changes against the base branch, as the info card counts them | `changes` |
| `<localleader>r` | Pick a subagent of this thread, or the thread that started it | `agents` |
| `<localleader>t` | Show or hide the thread list | `sidebar.toggle` |
| `<localleader>i` | Show or hide the info card | `threadPanel.toggle` |
| `g?` | Show the keys | `help` |
| `q` | Close neotea | `close` |

The mouse works too: click a thread, a button, an option or a folded step. `gx` opens a web link, and nothing else.

`a` and `d` only act on a request you have had on screen in full. If part of it is hidden or it has just changed, the first press shows it. When there are several requests, move the cursor to the next one before you press again.

To answer a question, press `Enter` on an option. If there are several questions, press `a` when you are done.

Your draft and its attachments stay with their thread, and a failed send puts the text back. Drafts are lost when you quit Neovim.

## Scrolling

The conversation stops scrolling at its last line. When there is more below the window, the frame of the message box shows how many lines. Click the count, or press `G` in the conversation, to go to the end.

At the end, the view follows new text. Move the cursor or scroll up to stop that.

## Suggested messages

After a turn, the empty message box shows the message T3 thinks you will send next. `Tab` puts it in the box, where you can edit it. Nothing is sent until you press `Enter`. To ignore it, just type.

T3 makes these for providers that support it. Turn them off in T3's settings, under **Suggest next prompt**.

## Queued messages

`Enter` starts a turn or steers the agent while it works. Use `Ctrl-s` to give T3 a follow-up for after the current turn. Send the first message of a new thread with `Enter`.

Press `<localleader>q` or click the queued count above the message box. Pick a message, then choose **Remove** or one of the following actions.

- **Start now** runs the selected message when the agent is idle. If paused, **Start now and resume queue** resumes the whole queue.
- **Steer now** sends the message to the active turn unless the agent is waiting for input or the message needs its own turn.
- **Edit** is available only for complete text shown unchanged, with no extra context. It opens a separate window and keeps your draft. Save with `Ctrl-s` or cancel with `q` in normal mode.

## Attachments

Attach files and images to a message with `:NeoteaAttach path` (it completes file names), or without a path for the file in the current buffer. `<localleader>y` attaches the image on your clipboard. On a Mac this needs nothing installed. On Linux it needs `wl-paste` (Wayland) or `xclip` (X11), and says so if there is neither.

Each attachment is a row above the message box, or a picture if the terminal can show it, with its name, size and state: reading, uploading with its progress, ready, or failed with the reason. `<localleader>l` moves into the rows. `Enter` or a click opens the file (images in your system's viewer, other files in a new tab), and `x` removes it. Removing it deletes the upload on the server.

- Files are read on this computer and uploaded to the machine of the thread. A thread on another machine gets its own upload, and nothing goes anywhere else.
- Limits are T3's: 100 attachments, 10 MB per image, 80 MiB of images, and per file what the machine allows, up to 2 GB. neotea says so when you attach, before it sends anything. Big files are read in pieces, never whole.
- Uploads start when you attach. Sending waits for them. If one failed, sending tries it again. If it fails again, or a file changed after you attached it, nothing is sent and your text and attachments stay.
- Attachments belong to the draft of their thread, like its text. A failed send, another thread, a machine that is off and closing neotea keep them. Quitting Neovim loses them, and the uploads are deleted.
- You can send attachments with no text.

For a file explorer, call `require("neotea").attach(path)`. This is for oil.nvim, with `gA` in its buffer:

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "oil",
  callback = function(e)
    vim.keymap.set("n", "gA", function()
      local entry = require("oil").get_cursor_entry()
      if entry and entry.type == "file" then require("neotea").attach(require("oil").get_current_dir() .. entry.name) end
    end, { buffer = e.buf, desc = "Attach to neotea" })
  end,
})
```

### Pictures

Images show above the message box and in the conversation, in a terminal with the Kitty graphics protocol and its Unicode placeholders: Kitty and Ghostty, and Rex inside them. neotea asks the terminal when it opens. In any other, you see their names only.

- They have the sizes of T3's web client, at 8 by 16 pixels a cell. One image keeps its proportions, up to 12 rows high. Several share a block 40 columns wide, each cut to fill its part. In the message box each is a square of 4 rows.
- `Enter` or a click opens one in your system's viewer. In the message box, `<localleader>l` goes to them, `w` to the next, and `x` removes the one under the cursor.
- There is nothing to install for PNG. JPEG, GIF and WebP need ImageMagick, or on a Mac nothing. GIFs show their first frame.
- They need `termguicolors`, which Neovim turns on by itself in a true-colour terminal.
- In a window of fewer than 26 lines, the message box shows names only.

## Completion

Start a word with `@` for files, `/` for commands or `$` for skills. neotea asks the thread's machine, using its worktree or project folder and the chosen provider. Completing a file inserts its path as text.

Neovim's menu opens as you type, with at most 10 rows and no wider than the message box. A smaller `pumheight` or `pummaxwidth` of yours stays. `Ctrl-Space` asks again and shows any error. Use `Ctrl-n` and `Ctrl-p` to choose, `Enter` to accept without sending, or `Ctrl-e` to dismiss.

## Model, effort and permission mode

`<localleader>m`, `<localleader>e` and `<localleader>p` open your own picker, because neotea uses `vim.ui.select`. A click on the model, the effort or the mode in the message box opens the same one.

- It offers what T3 offers on that thread's machine: no hidden models, no providers that are off or not ready, and only the effort levels the model has.
- The one in use is marked `●`. The permission modes start with the safest. Full access says that the agent runs commands and edits files without asking, and is never chosen for you.
- On an open thread the choice goes to that thread, on that machine, right away. If you have moved to another thread or machine before you choose, nothing is sent and neotea says so.
- T3 refuses some changes, such as another provider or another permission mode while the agent is working. neotea shows its reason.
- For a new thread, choose before you send the first message. The choice stays with the draft. Without one, T3's defaults apply, as before.
- Another model keeps the effort if it has it, and says when it does not. Only `<localleader>p` ever changes the permission mode.

## Changes

`<localleader>d` and `:NeoteaDiff` open the thread's patch in a new tab, in a plain buffer with `filetype=diff`. Your own diff colours, keys and plugins apply. Close it like any buffer.

To give the patch to another tool, ask for it while neotea is open. This saves the patch of the newest thread:

```lua
local api = require("neotea.api")
api.diff(api.threads()[1].id, function(err, patch)
  if err then return vim.notify(err) end
  vim.fn.writefile(vim.split(patch, "\n"), "/tmp/thread.patch", "b")
end)
```

## Make it yours

Pass changes to `setup()`. You only list what you change.

Change a highlight. It is merged over the default. Only names that start with `Neotea` work. [highlights.lua](lua/neotea_ui/highlights.lua) lists them all, without that prefix.

```lua
require("neotea").setup({
  ui = { highlights = { NeoteaUserBg = { bg = "#16324a" } } },
})
```

Change a key, or turn it off with `false`.

```lua
require("neotea").setup({
  ui = { keys = { ["chat.new"] = "<localleader>c", ["thread.settle"] = false } },
})
```

Replace a component. This one shows a smaller info card.

```lua
require("neotea").setup({
  ui = {
    components = {
      card = {
        width = 24,
        render = function(ctx)
          return {
            { { " " .. (ctx.thread and ctx.thread.branch or "no branch"), "NeoteaMuted" } },
            { { " Show changes: " .. ctx.key("diff.toggle"), "NeoteaDim" } },
          }
        end,
      },
    },
  },
})
```

Two more options set sizes: `sidebar_width` (46) and `text_width` (100). You can also drag the sidebar's edge or use `<C-w><` and `<C-w>>`. That width lasts until you close neotea.

### Components

The components are `sidebar`, `conversation`, `composer`, `card`, `help` and `machines`. Each is one file in [lua/neotea_ui/components](lua/neotea_ui/components). It returns a table with `render(ctx)`, which returns a list of rows. Fields you leave out keep their defaults.

```lua
segment = { "text", "HighlightGroup", bg = "HighlightGroup", act = action, url = "https://..." }
row     = { segment, segment, act = action, key = "id" }
action  = { "open", thread_id }  -- a name from actions.lua with its arguments, or a function
```

- Only the text is required in a segment.
- `Enter` or a click runs the `act` under the cursor.
- Rows with the same `key` belong together. The cursor stays on them when things move.
- In a conversation, use the entry's `id` as the `key` of its rows. `a` and `d` need it to know what you have seen.
- If a component fails, its error shows in its place.
- Rows don't wrap. Use `wrap`, `clip`, `spread` and `box` from [draw.lua](lua/neotea_ui/draw.lua) to fit them.
- Pass text from the server through `clean` or `line` from the same file. They remove control characters.

`ctx` holds:

| Field | What it is |
|---|---|
| `thread`, `threads` | Data in the shapes at the top of [api.lua](lua/neotea/api.lua). `threads` are the ones in the list: all, or those of some machines or projects |
| `sections` | The same threads in three lists: `active`, `working` and `settled` |
| `show_working`, `show_settled` | Whether each fold is open |
| `machines`, `shown_machines`, `several` | The API's machines. A `status` other than `online` is `connecting`, `offline` or `unpaired`. The ones the list is limited to, empty for all. Whether there are several |
| `shown_projects` | The projects the list is limited to, empty for all |
| `live(thread)` | False for a thread on a machine that is not online, when there are several. What you know of it is old |
| `down(thread)` | The machine that is not online in that case, or nil |
| `suggestion` | The message T3 suggests next, or nil. Only while the message box is empty |
| `connection` | The open thread's environment, or the best connected one |
| `width`, `height`, `focused` | The component's window. For `help`, `height` is the most that fits |
| `pad`, `text_width` | Left margin and width of the text column |
| `stats` | The load of the thread's machine: `cpu` (0 to 1), and `memory` and `disk` as `{ used, total }` in bytes. This and the next two are asked for only while the card shows |
| `limits` | What is left of the provider's limits: a list of `{ name, left }`, `left` from 0 to 100 |
| `changes` | The folder against the base branch: `{ added, removed, base }`. Without a base, what the thread's own turns changed, or nil |
| `parent` | The thread that started this one, for a subagent |
| `key(name)`, `keys` | The label of one key, and the list of all keys: `{ lhs, desc, action, group }`, sorted by `group`, where they work |
| `is_open(id, default)` | Whether a fold is open. Change it with the action `{ "fold", id, true }` |
| `body(entry, step)` | A step's `detail` and `diff`, or `loading`, or `error`. Fetches them if needed |
| `image(attachment, columns, lines, entry_id, cover)` | An image as rows, at most that many cells. Nil while it loads or if the terminal shows none, with the reason if it failed. With `cover` it fills all of them, and a box with its name stands there until it loads. `entry_id` is nil for one in the draft |
| `elapsed(entry)` | Seconds a `work` entry has taken so far |
| `picks(entry_id, question_id)` | What is chosen so far: `chosen`, a set of option positions, and `other`, typed text |
| `answering(request_id)` | Whether an answer is on its way to the server |

Some components have more fields:

- `card`, `help` and `machines`: `width`.
- `machines`: `footer(ctx)` returns the segments in its bottom border. `ctx.selected` is the machine, `ctx.visible` the ids of those whose threads show, `ctx.counts` its `working` and `needs` threads, and `ctx.show_keys` is set after `g?`.
- `conversation`: `title(ctx)` returns the segments of the top bar.
- `composer`: `placeholder(ctx)` returns the hint text. `layout(ctx)` returns the frame's height and where the message box sits in it, and makes room for `ctx.strip` rows of attachments above the box. `ctx.attachments` lists them. `thumbnails(ctx)` returns the rows of pictures above them, with the ids of those in it in `shown`. `ctx.strip` counts these rows, and `render` gets them as `ctx.thumbnails` and the other attachments as `ctx.listed`. If you replace `render` and not `thumbnails`, there are none. `ctx.below` is how many lines of the conversation are hidden below its window.

## Security

neotea has no TLS, and connects only to this machine and to Tailscale addresses.

- Another device in your tailnet could pose as your T3 server and receive the token. Only pair with machines in a tailnet you trust ([#24](https://github.com/saif97/neoTea/issues/24)).
- On a computer you share with others, another user could take T3's port while it is stopped and receive the token.
- Tokens and copies of threads are files that only your user can read. The copies are plain text.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Tests

`make test` runs everything in headless Neovim. The interface tests use fake data from `tests/mock_api.lua`, so they need no server.

`make lint` runs [Selene](https://github.com/Kampfkarren/selene), which you install yourself. `make hooks`, once per clone, turns on the hook that refuses commits on `main`.

## License

[MIT](LICENSE). Tests adapted from T3 Code keep [its notice](tests/T3-LICENSE).
