# neotea

A Neovim client for T3 Code. It shows and steers agents that run on one or more machines.

## Language

### Where things run

**T3**:
T3 Code, the server that runs the agents, and its own apps.

**Machine**:
A computer with a T3 server that neotea connects to. The code and `setup()` say `environment`, which is T3's word.
_Avoid_: Host, remote, instance

**Pairing**:
Trading a one-time link from another machine for a token to it.

**Project**:
A folder on one machine that threads work in.

**Provider**:
The service behind an agent, such as Claude or Codex.

### Conversations

**Thread**:
One conversation with an agent, on one machine.
_Avoid_: Chat, session

**Run**:
One turn of the agent, from a message to the final reply.

**Entry**:
One item of a thread as neotea shows it: a message, a reply, work, an approval, a question, an error or a note.

**Work**:
The entry that folds together what the agent did in a run.

**Step**:
One thing in that work, such as a command, an edit or a thought.

**Request**:
An approval or a question that the agent waits on.

**Subagent**:
A thread that another thread started. The list leaves it out.

**Settled**:
Put away by the user as finished with. It can be brought back.
_Avoid_: Archived, closed

**Watched**:
The one thread whose entries are kept live.

### Writing

**Draft**:
The text and attachments not yet sent, which belong to one thread.

**Message box**:
Where the draft is written. The `composer` component draws the frame around it.

**Steer**:
Send a message into the running turn.

**Queue**:
Leave a message with T3 for after the running turn.

**Suggestion**:
The message T3 predicts the user will send next.

### The plugin

**Core**:
`lua/neotea/`: everything that talks to T3.

**Interface**:
`lua/neotea_ui/`: everything that draws.

**Component**:
A part of the interface that turns state into rows, and that a user can replace.
