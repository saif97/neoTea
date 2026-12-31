# Our own pictures, through Unicode placeholders

neotea draws images itself, in `images.lua`, with the Kitty graphics protocol. Each picture stands in the text as placeholder characters, so it takes real rows, scrolls with them and keeps our line counts right.

snacks.nvim was the other choice. It would be a plugin dependency (ADR 0002), it draws in virtual lines that our scrolling does not count, and it knows terminals by name, so it shows nothing inside a multiplexer such as Rex that supports the protocol. `vim.ui.img` places pictures by screen position, needs Neovim 0.13 and is experimental.

We ask the terminal whether it has the protocol. It cannot say whether it has placeholders, so WezTerm and Konsole, which don't, are named in the code.
