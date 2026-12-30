-- Request, entry and step ids are unique within a thread only. Two machines can send the same ones.
-- The laptop's threads are copies of devbox's with the same ids, and the laptop is online here.
local t = dofile("tests/ui_helper.lua")
local start = "api.several() api.set_connection('online', nil, 'laptop')"
local function request(id) return ("local e = api.entries(%q) return { e[#e].pending, e[#e].outcome }"):format(id) end

-- Approving in one thread acts only on that one, and does not hold up the other
local n = t.start(160, 45, start)
n:lua("api.slow.respond = 1200")
n:open("t3")
n:keys("a")
t.equal(n:calls("respond"), { { "t3", "r1", "accept" } }, "approves the open thread's request")
n:lua("ui.show('laptop/t3')")
n:settle(550)
n:has("conversation", "make deploy-backup", "the laptop's own command is on screen")
t.equal(n:lua(request("laptop/t3")), { true }, "the other thread still waits")
n:keys("a")
t.equal(n:calls("respond"), { { "t3", "r1", "accept" }, { "laptop/t3", "r1", "accept" } },
  "a request with the same id in another thread is not held up by the first")
n:settle(1300)
t.equal({ n:lua(request("t3")), n:lua(request("laptop/t3")) }, { { false, "approved" }, { false, "approved" } }, "each is answered")
n:stop()

-- Only the one that was approved
n = t.start(160, 45, start)
n:open("laptop/t3")
n:keys("a")
n:settle(200)
t.equal(n:calls("respond"), { { "laptop/t3", "r1", "accept" } }, "approves on the laptop")
t.equal({ n:lua(request("t3")), n:lua(request("laptop/t3")) }, { { true }, { false, "approved" } }, "and nothing on devbox")
n:stop()

-- A request that is being answered is shown as sending in its own thread only
n = t.start(160, 45, start)
n:lua("api.slow.respond = 1200")
n:open("t3")
n:keys("a")
n:has("conversation", "Sending…", "devbox's request is being sent")
n:lua("ui.show('laptop/t3')")
n:settle(550)
n:lacks("conversation", "Sending…", "the laptop's is not")
n:has("conversation", "Approve", "and can be approved")
n:stop()

-- What was picked, and what was unfolded, belongs to its thread
n = t.start(160, 45, start)
n:open("t4")
n:click("conversation", "Polling")
n:has("conversation", "◉ Polling", "an option is picked on devbox")
n:lua("ui.show('laptop/t4')")
n:settle(300)
n:has("conversation", "Polling", "the laptop asks the same question")
n:lacks("conversation", "◉", "and nothing is picked there")
n:lua("ui.show('t4')")
n:settle(300)
n:has("conversation", "◉ Polling", "the pick is still on devbox")
n:lua("ui.show('t1')")
n:settle(300)
n:click("conversation", "Worked for")
n:has("conversation", "Read src/recipes/page.ts", "a step list is unfolded on devbox")
n:lua("ui.show('laptop/t1')")
n:settle(300)
n:has("conversation", "grocery list import drops", "the laptop's thread is open")
n:lacks("conversation", "Read src/recipes/page.ts", "its steps are still folded")
n:lua("ui.show('t1')")
n:settle(300)
n:has("conversation", "Read src/recipes/page.ts", "devbox's stay unfolded")
n:stop()
t.finish()
