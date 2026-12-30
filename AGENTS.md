# neotea

A Neovim client for T3 Code in plain Lua. [SPEC.md](SPEC.md) is the contract: read its Principles and Modules before you change code, and update it in the same commit when behaviour changes.

## Working here

- **One worktree per task.** Before the first edit, create a branch from `origin/main` in its own worktree. The main checkout stays clean: other agents and the user share it. Each agent that edits files gets its own worktree.
- **Merge through a pull request.** The user decides when it merges.
- **Run `make test` and `make lint`** before you open or update a pull request, and put the result in its description. There is no CI, so this is the only check. Run `make hooks` once per clone.
- **Build what was asked.** Put other ideas in your reply, or in an issue if the user agrees.

## Closing an issue

To work on an issue, run the `/close-issue` skill and every skill it calls (`/grilling`, `/tdd`, `/code-review`, `/simplify`). The integration base is `main`.

## Testing against T3

- Send, stop, approve and pair only on a throwaway T3 server, on another port, with `T3CODE_HOME` in a temp directory. Set it before any `t3` command, even `t3 --version`: the default writes to `~/.t3`.
- The server on port 3773 is the user's. Use it read-only, and only when the task needs real data. Opening a thread there marks it as visited.
- Check whether a secret is set without printing its value. This covers tokens, pairing links and the environment.

## Reviewing

Review against [CODING_STANDARDS.md](CODING_STANDARDS.md).

## Agent skills

### Issue tracker

Issues and specs live in GitHub Issues (`saif97/neoTea`). See `docs/agents/issue-tracker.md`.

### Triage labels

The five default labels, unchanged. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the root. See `docs/agents/domain.md`.
