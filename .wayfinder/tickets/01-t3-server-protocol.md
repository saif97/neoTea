---
title: T3 server client protocol
type: research
status: closed
assignee: claude
blocked_by: []
---

## Question

How does a non-browser client talk to T3's server: transport, auth, schema, stability, events, rich content?

## Resolution

Feasible. Details: [research/t3-server-protocol.md](../research/t3-server-protocol.md).

- Effect RPC (JSON) over one WebSocket at `/ws`, plus HTTP snapshot API. Requires `orchestrationProtocol=2`.
- Headless auth: `t3 auth session issue` → bearer → `wsTicket`.
- Core loop covered: threads, streaming turn items, approvals, diffs (patch text), checkpoints, terminals.
- Contract is private (`@t3tools/contracts`), not declared stable: pin T3 versions.
- HTML renders and MCP apps need a real browser. Mermaid is client-rendered markdown.
- `t3 thread list|start|send|show` exists (verified on 0.1.11), but has no streaming or approvals: fine for scripting, too thin for a full client.
