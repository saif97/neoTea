# Guide

How each part of neotea behaves. Install and keys are in the [README](../README.md).

## Several machines

See the [README](../README.md#several-machines) to set them up.

The thread list shows the threads of every machine, newest first. Each thread names its machine.

Working threads fold away above the settled ones. One that finishes, fails or needs you comes back to the list.

Press `<localleader>M` to show some machines or all. Your own picker opens, because neotea uses `vim.ui.select`. Each choice adds or removes a machine, and the picker opens again until you press `Esc`. Choosing all machines closes it. The shown machine, or how many there are, stands beside `neotea` at the top of the list. The choice stays until you close neotea.

`<localleader>M` also says which machines are not online, and why: the error, or the command to pair, such as `:NeoteaPair desktop`. When the open thread's machine is not online, the frame of the message box says so.

Threads of a machine that is not online keep their place and show what was last known. One that was working says Offline or Connecting instead, since whether it still works is unknown. Sending, approving or stopping there says the machine is offline. Your draft stays.

A thread you opened before shows at once, and then catches up. For this neotea keeps a copy of it in `stdpath("cache")/neotea/threads/`, in plain text that only your user can read. A copy goes when the thread is deleted while neotea is connected, or 30 days after it was last written. You can delete the folder at any time.

`<localleader>n` asks for a project when there are several. The first is that of the open thread, or else the one with the latest thread. Each is labelled with its machine. Only projects of the machines shown are offered. Machines that are not online are left out.

The info card shows CPU, memory and disk of the machine the thread runs on.

With one machine, none of this shows. With several, the layout is the same.

## Some projects

Press `<localleader>P` to show some projects or all. It works like `<localleader>M`: choose one after the other, and press `Esc` when you are done. The shown project, or how many there are, stands beside `neotea` at the top of the list.

`<localleader>/` then finds only their threads, and `<localleader>n` offers only them. With one project shown, `<localleader>n` starts there without asking.

A project belongs to one machine. While that machine is not shown, the project does not count. It is still chosen when the machine is shown again.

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

Change a highlight. It is merged over the default. Only names that start with `Neotea` work. [highlights.lua](../lua/neotea_ui/highlights.lua) lists them all, without that prefix.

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

The components are `sidebar`, `conversation`, `composer`, `card` and `help`. Each is one file in [lua/neotea_ui/components](../lua/neotea_ui/components). It returns a table with `render(ctx)`, which returns a list of rows. Fields you leave out keep their defaults.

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
- Rows don't wrap. Use `wrap`, `clip`, `spread` and `box` from [draw.lua](../lua/neotea_ui/draw.lua) to fit them.
- Pass text from the server through `clean` or `line` from the same file. They remove control characters.

`ctx` holds:

| Field | What it is |
|---|---|
| `thread`, `threads` | Data in the shapes at the top of [api.lua](../lua/neotea/api.lua). `threads` are the ones in the list: all, or those of some machines or projects |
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

- `card` and `help`: `width`.
- `conversation`: `title(ctx)` returns the segments of the top bar.
- `composer`: `placeholder(ctx)` returns the hint text. `layout(ctx)` returns the frame's height and where the message box sits in it, and makes room for `ctx.strip` rows of attachments above the box. `ctx.attachments` lists them. `thumbnails(ctx)` returns the rows of pictures above them, with the ids of those in it in `shown`. `ctx.strip` counts these rows, and `render` gets them as `ctx.thumbnails` and the other attachments as `ctx.listed`. If you replace `render` and not `thumbnails`, there are none. `ctx.below` is how many lines of the conversation are hidden below its window.
