# Plain HTTP goes only to loopback and Tailscale

Neovim's Lua has no TLS, so neotea connects only to this machine and to Tailscale addresses (100.64.0.0/10, fd7a:115c:a1e0::/48), where Tailscale encrypts the traffic. On every connect the name is resolved, that address is checked and the socket opens to it. Anything else is refused before a socket exists.

Others use 100.64.0.0/10 too. So on every connection that is not loopback, our own end must have a Tailscale address before anything is sent.

## Considered Options

HTTPS is possible, but needs OpenSSL through LuaJIT's FFI or a helper program such as `curl`, for a WebSocket that stays open. It would hide nothing more from the network, since WireGuard already encrypts and authenticates each Tailscale peer. It would also prove which server answers, by certificate. Reopen this if neotea is to reach machines outside Tailscale: T3 can serve HTTPS with `t3 serve --tailscale-serve`.

## Consequences

Another machine in the same tailnet is trusted not to pose as the T3 server: the environment id is public, so it is no proof (ADR 0004).

LAN addresses and machines behind a Tailscale subnet router do not work. Proxy variables are ignored.
