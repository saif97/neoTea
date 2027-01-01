# Cryptography comes from the system's OpenSSL, through LuaJIT's FFI

Neovim's Lua can neither sign nor do TLS. Both come from the installed OpenSSL 3, called through FFI, with no helper process (ADR 0002). It is used now to sign DPoP proofs, so that a pairing renews itself, and is meant for HTTPS next.

- Only documented high-level functions (`EVP`, later `SSL`). We write no cryptography.
- All FFI is in `openssl.lua`, loaded only when needed, and every return value is checked: a wrong call crashes Neovim.
- OpenSSL 3 only. Without it, or without FFI, everything works as before: a pairing is a bearer token for 30 days.

## Considered Options

An `openssl` process per signature is too slow, since DPoP signs every request. `curl` does not help with signing and suits an open WebSocket badly.

## Consequences

The private key sits with its token, mode 0600. A copied token is useless without the key, but a copy of the whole file is not. A pairing that renews needs the two machines' clocks within five minutes of each other.
