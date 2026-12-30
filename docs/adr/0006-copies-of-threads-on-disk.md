# Copies of threads are kept on disk

Going back to a thread shows its copy at once and asks T3 only for what came after it, as T3's apps do. A copy stays in memory for 5 minutes. On disk it is plain JSON in `stdpath("cache")/neotea/threads/`, mode 0600, under a hashed name.

It is written when the user leaves the thread, its machine goes offline or Neovim quits. T3 also writes while streaming. We don't: a crash only means more to catch up on.

A copy over 4 MB is not kept, as in T3. The copy of a thread deleted while we are connected goes at once, and any other 30 days after it was last written.

A thread with a subagent at work shows its copy but loads a new snapshot, since a replay can miss the subagent's end.
