# Coding standards

For reviewers. Each rule comes from a bug that a review found here. `make lint` and `tests/core_boundaries.lua` cover the mechanical rules, and [SPEC.md](SPEC.md) holds the principles.

## Approvals

- **Shown in full.** Everything the user approves is on screen first: every field the server sends, with hidden characters escaped and line breaks visible, so a value cannot pass for another row.
- **Still the same.** An approval is refused if the request changed, was covered or was never fully in view.

## Late replies

- **Check before use.** After every wait, a callback confirms that the thread, machine and snapshot it started with are still current. Ids repeat across machines, so compare the machine too.
- **Drafts survive.** Text and attachments stay in the draft until the server accepts them.

## Server data

- **Contain the damage.** One malformed row, item or event is skipped. One failed request fails that request. The connection and the other threads carry on.
- **Callbacks cannot break the connection.** A callback that raises never stops a reconnect or another callback.
- **Commit state last.** Parse first, then move cursors and sequence numbers, so a failed parse cannot mark data as seen.

## Failures

- **Say so.** The user sees that something failed or is out of date. A saved copy never passes for current data.

## Design

- **One owner per rule.** A decision such as "which threads are visible" is made in one module, and the others read the result. Components receive resolved values, since users replace them.
- **T3's behaviour is the reference.** Where neotea differs on purpose, the difference is written in `SPEC.md` or `tests/T3.md`.

## Tests

- **A bug fix comes with a test that fails without it.**
- **Tests do not depend on the machine:** checkout path, window size, timing or the user's config.
