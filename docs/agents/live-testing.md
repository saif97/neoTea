# Testing against a live T3 server

- Send, stop, approve and pair only on a throwaway server, on another port, with `T3CODE_HOME` in a temp directory. Set it before any `t3` command, even `t3 --version`: the default writes to `~/.t3`.
- The server on port 3773 is the user's. Use it read-only, and only when the task needs real data. Opening a thread there marks it as visited.
- Check whether a secret is set without printing its value. This covers tokens, pairing links and the environment.
