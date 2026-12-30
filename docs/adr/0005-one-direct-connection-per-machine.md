# One direct connection per machine

Each machine has its own socket, token, retries and state, so one that fails never affects another. Thread and project ids carry their machine, every call finds its machine from the id, and there is no default. A message can then never reach the wrong machine because a default changed. Only the watched thread's machine streams entries.
