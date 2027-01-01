# neotea

Neovim client for T3 Code, in plain Lua. `lua/neotea/` talks to T3 and `lua/neotea_ui/` draws. They meet only in [api.lua](lua/neotea/api.lua), whose first comment is the contract: change it with the code.

- Work on a branch from `origin/main` in your own worktree, and merge through a pull request. Others share the main checkout.
- Work on an issue with `/close-issue` and the skills it calls. The base is `main`.
- Run `make test` and `make lint` before each push, and put the result in the pull request. CI runs both on Neovim 0.12 and 0.13.
- Before running `t3` or connecting to a T3 server, read [docs/agents/live-testing.md](docs/agents/live-testing.md). Port 3773 is the user's real server.
- Before you design a feature or review one, read [CODING_STANDARDS.md](CODING_STANDARDS.md): the principles and the rules.
- Before you touch connections, tokens, stored copies or the core/interface split, read the decision in `docs/adr/`.
- Name things as [GLOSSARY.md](GLOSSARY.md) does. Add to the [README](README.md) or [customizing guide](docs/guide.md) only what a user can't work out by using neotea: setup, limits, security. No walkthroughs of behaviour.
- Issues, triage labels and domain docs: `docs/agents/`.
