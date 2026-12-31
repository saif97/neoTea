<img src="assets/icon.svg" width="64" height="64" alt="">

# neotea

A Neovim client for [T3 Code](https://t3.codes). Read threads, send messages, approve requests and review changes without leaving Neovim.

![neotea with threads on three machines: pictures in a conversation, approving a command, and sending a screenshot](assets/demo.gif)

It is plain Lua with no plugin dependencies. It opens in its own tab and leaves the rest of your Neovim alone.

## What it does

- Reads and writes threads on one machine or several, filtered by machine or project.
- Approves requests, answers questions and queues follow-up messages.
- Attaches files and images, and shows pictures in Kitty and Ghostty.
- Completes files, commands and skills, and picks the model, effort and permission mode.
- Opens a thread's changes as a diff buffer.
- Lets you change highlights and keys, or replace a component.

The [guide](docs/guide.md) says how each of these behaves.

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
| `<localleader>M` | Show the threads of some machines, or of all | `machine` |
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

## Make it yours

Pass only what you change to `setup()`. This moves one key and turns another off:

```lua
require("neotea").setup({
  ui = { keys = { ["chat.new"] = "<localleader>c", ["thread.settle"] = false } },
})
```

For highlights, sizes and your own components, see the [guide](docs/guide.md#make-it-yours).

## Security

neotea has no TLS, and connects only to this machine and to Tailscale addresses.

- Another device in your tailnet could pose as your T3 server and receive the token. Only pair with machines in a tailnet you trust ([#24](https://github.com/saif97/neoTea/issues/24)).
- On a computer you share with others, another user could take T3's port while it is stopped and receive the token.
- Tokens and copies of threads are files that only your user can read. The copies are plain text.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Development

`make test` runs everything in headless Neovim. The interface tests use fake data from `tests/mock_api.lua`, so they need no server.

`make lint` runs [Selene](https://github.com/Kampfkarren/selene), which you install yourself. `make hooks`, once per clone, turns on the hook that refuses commits on `main`.

## License

[MIT](LICENSE). Tests adapted from T3 Code keep [its notice](tests/T3-LICENSE).
