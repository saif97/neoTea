# neotea

Neovim client for T3 Code, in plain Lua. [SPEC.md](SPEC.md) is the contract: read it before changing code, and keep it true.

- Work on a branch from `origin/main` in your own worktree, and merge through a pull request. Others share the main checkout.
- Work on an issue with `/close-issue` and the skills it calls. The base is `main`.
- Run `make test` and `make lint` before each push, and put the result in the pull request. There is no CI.
- Before running `t3` or connecting to a T3 server, read [docs/agents/live-testing.md](docs/agents/live-testing.md). Port 3773 is the user's real server.
- Review against [CODING_STANDARDS.md](CODING_STANDARDS.md).
- Issues, triage labels and domain docs: `docs/agents/`.
