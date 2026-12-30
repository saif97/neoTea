-- A name that setup() points at another address is another machine, even if its environment id and its thread ids are the
-- same, as with a copied ~/.t3. What was typed for the first must not be sent to the second. Real core, real sockets.
local Server = dofile("tests/server.lua")
local t = dofile("tests/ui_helper.lua")
local dir = Server.sandbox()
vim.env.XDG_STATE_HOME = dir

local function machine(tag)
  local s = Server.new({ id = "same-id", token = "same-token" })
  s.shell.projects = { { id = "p", title = "Demo" } }
  s.shell.threads = { { id = "t", projectId = "p", title = "On " .. tag, status = "waiting", modelSelection = { model = "m" } } }
  s.bounded.projection.visibleTurnItems = { { item = { id = "a", type = "user_message", text = "text " .. tag } } }
  return s
end
local a, b = machine("a"), machine("b")
vim.fn.mkdir(dir .. "/nvim/neotea", "p")
vim.fn.writefile({ vim.json.encode({ environment = "same-id", token = "same-token" }) }, dir .. "/nvim/neotea/m.json")

local n = t.start(160, 45, ([[
  package.loaded["neotea.api"] = nil
  api = require("neotea.api")
  setup({ environments = { { name = "m", url = %q } } })
]]):format(a:url()))
-- Opening a thread tells its machine that it was visited. Anything else is the user acting.
local function reached(server)
  return #vim.tbl_filter(function(c) return c.method == "orchestration.dispatchCommand" and c.args.type ~= "thread.visit" end, server.calls)
end
local function online(url)
  return vim.wait(4000, function()
    local e = n:lua("return require('neotea.api').environments()[1]")
    return e.status == "online" and e.url == url
  end, 50)
end

n:lua("ui.open()")
t.check(online(a:url()), "the first machine comes online")
local old = n:lua("return require('neotea.api').threads()[1].id")
n:lua("ui.show(...)", old)
n:settle(500)
n:has("conversation", "text a", "its thread is open")
n:keys("i", "my draft")

-- The name now has the other machine's address.
n:lua("setup({ environments = { { name = 'm', url = ... } } }) require('neotea.api').environments()", b:url())
t.check(online(b:url()), "the second machine comes online")
n:settle(300)
t.check(n:lua("return require('neotea.api').threads()[1].id") ~= old, "its thread has an id of its own")
n:keys("<CR>")
n:keys("<C-c>")
n:keys("<Esc>", "<Esc>")
n:keys("\\s")
n:settle(300)
t.equal({ reached(a), reached(b) }, { 0, 0 }, "send, stop and settle reach neither machine")
t.equal(n:lua("return vim.api.nvim_buf_get_lines(ui.state.buf.input, 0, -1, false)"), { "my draft" }, "the draft is still there")
n:has("conversation", "gone", "the thread says it is gone")
n:stop()
a:stop()
b:stop()
vim.fn.delete(dir, "rf")
t.finish()
