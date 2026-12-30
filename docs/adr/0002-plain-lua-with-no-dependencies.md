# Plain Lua, with no helper process and no plugin dependencies

neotea speaks HTTP and WebSocket itself, over the same API as T3's own apps, instead of shipping a Node or Rust helper or depending on other plugins. Installing it is a clone, and it works in any Neovim it supports. The price is our own small `http.lua` and `ws.lua`. Neovim's Lua has no TLS either: ADR 0003 says how the traffic is protected without it.
