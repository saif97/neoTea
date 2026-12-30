# T3 server client protocol

Source: public repo github.com/pingdotgg/t3code @ 3a227f1e (2026-12-09); local binary 0.1.11.

## Transport
- Effect RPC (effect 4.1.3), JSON serialization, single WebSocket `GET /ws` (`apps/server/src/ws.ts`).
- HTTP API: `/api/orchestration/shell`, `/api/orchestration/threads/:threadId[/transcript|/bounded|/history]` (`packages/contracts/src/environmentHttp.ts`).
- Schemas: `packages/contracts/src/rpc.ts` (`WS_METHODS`, `WsRpcGroup`), `orchestrationV2.ts`.
- Client must send `?orchestrationProtocol=2` or header `x-t3-orchestration-protocol`; else HTTP 426 (`packages/contracts/src/environment.ts:15`).
- `@t3tools/contracts` is private; no stability promise.

## Auth
- Session types: browser cookie, bearer, DPoP (optional).
- Pairing: `t3 pair` → one-time token → `POST /oauth/token`.
- Headless: `t3 auth session issue --scope ... --ttl ...` → bearer → `POST /api/auth/websocket-ticket` → `/ws?wsTicket=…`.
- Per-RPC scope checks: `apps/server/src/auth/RpcAuthorization.ts`.

## Operations
- `orchestration.dispatchCommand`: `thread.create`, `message.dispatch`, `run.interrupt`, `thread.stop`, `thread.fork`, `thread.archive`.
- Streams: `orchestration.subscribeShell`, `subscribeThread` (`turn-item.updated`, `message.updated`, `run.updated`), `subscribeCommandOutput`.
- Turn items: `assistant_message`, `reasoning`, `command_execution`, `file_change`, `approval_request`, `user_input_request`, `secret_request`.
- Approvals: `runtime-request.respond`. Diffs: `getTurnDiff`, `getFullThreadDiff` (patch text). Checkpoints: `checkpoint.rollback`.
- Terminals: `terminal.open|attach|write|resize|close`. Projects: `projects.listEntries|readFile|searchEntries`.

## Rich content
- HTML renders: stored attachments, shown in a sandboxed iframe via `assets.createUrl`. Server Chrome only measures/screenshots.
- MCP apps: `ui://` resources needing a postMessage JSON-RPC bridge.
- Mermaid: client-rendered from markdown. Images: HTTP asset URLs.

## Hard parts for a non-browser client
- No non-TS SDK; reimplement Effect RPC JSON framing.
- Browser-only content: HTML renders, MCP apps.
- Large, release-coupled contract surface.

## Headless
- `t3 serve --host | --lan | --tailscale-serve`, `t3 up`.
- `t3 thread list|start|send|show` (verified 0.1.11): no streaming or approvals.
