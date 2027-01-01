# Guide

Install and keys are in the [README](../README.md).

## Several machines

- neotea keeps plain-text copies of opened threads in `stdpath("cache")/neotea/threads/`. They expire after 30 days, and you can delete them at any time.

## Queued messages

`Ctrl-s` queues a message for after the current turn. `<localleader>q` starts, steers, edits or removes one.

## Attachments

- `<localleader>y` on Linux needs `wl-paste` or `xclip`.
- Limits are T3's: 100 attachments, 10 MB per image, 80 MiB of images, and other files up to 2 GB.
- Drafts and attachments are lost when you quit Neovim.

To attach from oil.nvim with `gA`:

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

## Pictures

Pictures need a terminal with the Kitty graphics protocol and Unicode placeholders, such as Kitty or Ghostty. JPEG, GIF and WebP also need ImageMagick, except on a Mac.

## Changes

To send a thread's patch to another tool:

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
