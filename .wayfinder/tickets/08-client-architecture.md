---
title: Client architecture
type: grilling
status: closed
assignee: claude
blocked_by: [07]
---

## Question

If forking or building: pure Lua over WebSocket, or a helper process (Rust/TS) that speaks Effect RPC? Which transport: WebSocket RPC (push, unstable) or `/mcp` (stable, polling)?

## Resolution

Plain Lua over the same HTTP and WebSocket API as T3's apps. Core and interface live in separate directories. See [SPEC.md](https://github.com/saif97/neoTea/blob/c996ab0/SPEC.md).
