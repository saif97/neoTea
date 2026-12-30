# Plain HTTP goes only to loopback and Tailscale

There is no TLS, so neotea connects only to this machine and to Tailscale addresses (100.64.0.0/10, fd7a:115c:a1e0::/48), where Tailscale encrypts the traffic. On every connect the name is resolved, that address is checked and the socket opens to it. Anything else is refused before a socket exists.

Others use 100.64.0.0/10 too. So on every connection that is not loopback, our own end must have a Tailscale address before anything is sent.

## Consequences

LAN addresses and machines behind a Tailscale subnet router do not work. Proxy variables are ignored.
