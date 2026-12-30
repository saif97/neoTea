# A token goes only to the server that issued it

The first request on a connection asks the server who it is, without credentials. The token is sent only if the environment id is the one it was issued for. Otherwise that machine stops and says so. A name can come to point at another server, and that server must not receive the token.

This machine gets a 30-day token from `t3 auth session issue`, and a new one on 401. Other machines are paired: the code in the link is traded for a bearer token, and the address comes from `setup()`, never from the link. T3 fixes such a token at 30 days and renews only DPoP-bound sessions, so the user pairs again after that.

Tokens are kept in `stdpath("state")/neotea/`, one file per machine, mode 0600, with the environment id.

## Consequences

Computers shared with other users are not covered. While T3 is stopped, another local user could take its port, repeat its public environment id and receive the token.
