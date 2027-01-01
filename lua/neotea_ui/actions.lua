-- What keys, clicks and row actions run. Each gets the interface module, then its arguments.
-- Whatever changes something on the server acts only on what was on screen. If that changed, it redraws instead.
local api, fn = vim.api, vim.fn
local drafts, draw, format, keys = require("neotea_ui.drafts"), require("neotea_ui.draw"), require("neotea_ui.format"),
  require("neotea_ui.keys")
local layout = require("neotea_ui.layout")
local requests, screen, server = require("neotea_ui.requests"), require("neotea_ui.screen"), require("neotea.api")
local A = {}

local notify = layout.notify
local function report(err) if err then notify(err) end end
-- Says so, and returns true, if the thread is on a machine that is not online.
local function offline(thread)
  local env = thread and screen.down(thread)
  if env then notify(draw.line(env.name) .. " is offline") end
  return env ~= nil
end
-- Pressing again while the server is still busy does nothing.
local function once(what, call)
  if requests.busy(what) then return end
  requests.set_busy(what, true)
  call(function(err)
    requests.set_busy(what, nil)
    report(err)
  end)
end

---------------------------------------------------------------- moving around
local function cycle(ui, step)
  local S, order, at = ui.state, { "sidebar", "conversation", "input" }, 2
  for i, name in ipairs(order) do if S.win[name] == api.nvim_get_current_win() then at = i end end
  repeat at = (at - 1 + step) % 3 + 1 until layout.valid(S, order[at])
  layout.focus(S, order[at])
end
A["workspace.focusNext"] = function(ui) cycle(ui, 1) end
A["workspace.focusPrevious"] = function(ui) cycle(ui, -1) end
function A.write(ui) layout.focus(ui.state, "input") end
function A.leave(ui) layout.focus(ui.state, "conversation") end
function A.close(ui) ui.close() end

function A.activate(ui)
  local S = ui.state
  local name = layout.name_of(S, api.nvim_get_current_win())
  local at = api.nvim_win_get_cursor(0)
  ui.run(draw.act_at(S.rows[name], at[1], at[2]))
end
A.enter = A.activate

local function under_mouse(ui)
  local S, at = ui.state, fn.getmousepos()
  local name = layout.name_of(S, at.winid)
  local act = name and at.line > 0 and draw.act_at(S.rows[name], at.line, at.column - 1)
  if act then
    return { act = act, thread = S.id, at = { at.line, at.column }, request = type(act) == "table" and S.shown[act[2]] or nil }
  end
end

-- Returns "" to keep Neovim from handling the click: the card has things to click, but never takes the focus.
function A.press(ui)
  ui.state.pressed = under_mouse(ui)
  if fn.getmousepos().winid == ui.state.win.card then return "" end
end

function A.click(ui)
  local before, now = ui.state.pressed, under_mouse(ui)
  ui.state.pressed = nil
  if not before or not now or before.request ~= now.request or not vim.deep_equal(before, now) then return end
  -- A quick second click in the same place starts a selection. Here it is just another click.
  if fn.mode():find("^[vV\22]") then vim.cmd("normal! \27") end
  ui.run(now.act)
end

-- The wheel scrolls the window under the mouse, whichever has the focus. Returns false for the other windows.
function A.wheel_down(ui)
  local S, win = ui.state, fn.getmousepos().winid
  if win ~= S.win.conversation and win ~= S.win.sidebar then return false end
  screen.scroll_down(win, tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3)
end

-- Only links that were drawn as links. They are always http or https.
function A.link(ui)
  local at = api.nvim_win_get_cursor(0)
  local seg = draw.at(ui.state.rows[layout.name_of(ui.state, api.nvim_get_current_win())], at[1], at[2])
  if seg and seg.url and seg.url:find("^https?://") then vim.ui.open(seg.url) end
end

A["sidebar.toggle"] = function(ui)
  local S = ui.state
  S.want_side = not layout.valid(S, "sidebar")
  screen.relayout(ui.state)
  if S.want_side then
    layout.focus(S, "sidebar")
    layout.reveal(S, "sidebar", S.id)
  end
end

A["threadPanel.toggle"] = function(ui)
  ui.state.want_card = not layout.valid(ui.state, "card")
  screen.relayout(ui.state)
end

-- Back to the end of the conversation.
function A.latest(ui)
  ui.state.follow = true
  screen.draw(ui.state, "conversation")
end

function A.help(ui) screen.popup(ui.state, "help", function(buf) keys.map(buf, "p", ui.state.config.keys, ui) end) end

---------------------------------------------------------------- thread list
-- Move to the next row group that does something.
local function hover(ui, step)
  local S = ui.state
  local rows, at = S.rows.sidebar, api.nvim_win_get_cursor(S.win.sidebar)[1]
  local key = rows[at] and rows[at].key
  repeat at = at + step until not rows[at] or (rows[at].key and rows[at].key ~= key)
  if not rows[at] then return end
  S.hover = rows[at].key
  screen.redraw(ui.state)
  layout.reveal(S, "sidebar", S.hover)
end
function A.down(ui) hover(ui, 1) end
function A.up(ui) hover(ui, -1) end

function A.open(ui, id)
  local S = ui.state
  layout.close_popup(S)
  if S.want_side and not layout.wide() then
    S.want_side = nil
    screen.relayout(ui.state)
  end
  ui.show(id)
  layout.focus(S, "conversation")
end

local function step_thread(ui, step)
  local S, ids, at = ui.state, {}, nil
  local sections = screen.sections(screen.threads(S))
  for _, name in ipairs({ "active", "working", "settled" }) do
    for _, t in ipairs(sections[name]) do
      if t.id == S.id or name == "active" or S["show_" .. name] then ids[#ids + 1] = t.id end
      if t.id == S.id then at = #ids end
    end
  end
  if #ids > 0 then A.open(ui, ids[at and (at - 1 + step) % #ids + 1 or 1]) end
end
A["thread.next"] = function(ui) step_thread(ui, 1) end
A["thread.previous"] = function(ui) step_thread(ui, -1) end

local function toggle(ui, name)
  local S, flag = ui.state, "show_" .. name
  S[flag] = not S[flag]
  screen.redraw(S)
  if S[flag] then layout.reveal(S, "sidebar", name, true) end
end
function A.working(ui) toggle(ui, "working") end
function A.settled(ui) toggle(ui, "settled") end

A["thread.settle"] = function(ui)
  local S = ui.state
  local id, settled = S.id, S.shown_settled
  if api.nvim_get_current_win() == S.win.sidebar then
    local act = draw.act_at(S.rows.sidebar, api.nvim_win_get_cursor(0)[1], 0)
    if type(act) ~= "table" or act[1] ~= "open" then return end
    if requests.too_soon(S.slid_at) then return end
    id = act[2]
    settled = S.listed[id]
  end
  local t = id and server.thread(id)
  if not t or t.settled ~= settled then return screen.redraw(ui.state) end
  once("settle:" .. id, function(cb) server.settle(id, not settled, cb) end)
end

local function project_label(p) return draw.line(p.title) .. (screen.several() and " (" .. draw.line(p.host) .. ")" or "") end

-- vim.ui.select gives one choice, so each one adds or removes a project and the picker opens again.
local function limit(ui)
  local S = ui.state
  local none = #screen.shown_projects(S) == 0
  local function item(i)
    if i.all then return (none and "● " or "  ") .. "All projects" end
    return (S.projects[i.id] and "● " or "  ") .. project_label(i)
  end
  local items = vim.list_extend({ { all = true } }, screen.projects(S))
  vim.ui.select(items, { prompt = "Show threads in (Esc when done)", format_item = item }, function(choice)
    if not choice or ui.state ~= S or not screen.on_screen(S) then return end
    if choice.all then S.projects = {} else S.projects[choice.id] = not S.projects[choice.id] or nil end
    screen.redraw(S)
    layout.reveal(S, "sidebar", "new")
    if choice.all then return end
    vim.schedule(function() if ui.state == S and screen.on_screen(S) then limit(ui) end end)
  end)
end

function A.project(ui)
  local all = server.projects()
  if #all == 0 then return notify("There are no projects yet. Add one in T3 Code.") end
  if #all == 1 then return notify("There is only one project.", vim.log.levels.INFO) end
  limit(ui)
end

function A.find(ui) require("neotea_ui.find")(ui) end

-- Asks which project, of those shown. First comes the open thread's, or else the one with the latest thread.
A["chat.new"] = function(ui)
  local S, several = ui.state, screen.several()
  local machines, offered = screen.shown_machines(S), screen.shown_projects(S)
  if #offered == 0 then offered = screen.projects(S) end
  -- With several machines, never one that is not online.
  local projects = vim.tbl_filter(function(p) return not several or not screen.down(p) end, offered)
  local function start(project)
    if not project or not screen.on_screen(S) then return end
    A.open(ui, screen.new_id(project.id))
    layout.focus(ui.state, "input")
  end
  if #projects == 0 then
    if #server.projects() == 0 or not several then return notify("There are no projects yet. Add one in T3 Code.") end
    local only = #machines == 1 and machines[1]
    if only and only.status == "online" then return notify("There are no projects on " .. draw.line(only.name) .. " yet. Add one in T3 Code.") end
    local host = only and only.name or #offered == 1 and offered[1].host
    return notify(host and draw.line(host) .. " is offline" or "No machine with projects is online.")
  end
  if #projects == 1 then return start(projects[1]) end
  local function to_front(id)
    for i, p in ipairs(projects) do
      if p.id == id then
        table.insert(projects, 1, table.remove(projects, i))
        return true
      end
    end
  end
  for _, t in ipairs(vim.list_extend({ screen.thread(S) }, screen.threads(S))) do
    if to_front(t.project_id) then break end
  end
  vim.ui.select(projects, { prompt = "New thread in", format_item = project_label }, start)
end

---------------------------------------------------------------- machines
-- The selection follows the cursor, so every motion works. It starts on the open thread's machine.
function A.machine(ui)
  local S = ui.state
  local t = screen.thread(S)
  S.machine, S.machine_keys, S.load = t and t.environment, false, nil
  screen.popup(S, "machines", function(buf)
    keys.map(buf, "m", S.config.keys, ui)
    api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = function()
      if not S.popup or S.popup.buf ~= buf then return end
      local row = S.rows.popup[api.nvim_win_get_cursor(S.popup.win)[1]]
      if row and row.key and row.key ~= screen.selected_machine(S).id then
        S.machine = row.key
        S.popup.draw()
      end
    end })
  end)
  -- g? shows the keys here, not closes.
  vim.keymap.set("n", keys.lhs("help", S.config.keys) or "g?", function()
    S.machine_keys = not S.machine_keys
    S.popup.draw()
  end, { buffer = S.popup.buf, nowait = true, desc = "neotea: show these keys" })
  local id = screen.selected_machine(S).id
  for line, row in ipairs(S.rows.popup) do
    if row.key == id then api.nvim_win_set_cursor(S.popup.win, { line, 0 }) end
  end
end

-- The machine the popup's keys act on, and whether there is one to act on.
local function selected(ui)
  local S = ui.state
  return S.popup and S.popup.name == "machines" and not S.machine_keys and screen.selected_machine(S) or nil
end

function A.toggleMachine(ui)
  local S, m = ui.state, selected(ui)
  if not m then return end
  -- No limit means all, so start from there.
  local shown, count, all = {}, 0, true
  for _, other in ipairs(screen.machines()) do
    local on = next(S.machines) == nil or S.machines[other.id] == true
    if other.id == m.id then on = not on end
    if on then shown[other.id], count = true, count + 1 else all = false end
  end
  if count == 0 then return notify("At least one machine has to show.", vim.log.levels.INFO) end
  S.machines = all and {} or shown
  screen.redraw(S)
  layout.reveal(S, "sidebar", "new")
end

function A.pairMachine(ui)
  local m = selected(ui)
  if not m then return end
  if not m.url then return notify("This machine needs no pairing.", vim.log.levels.INFO) end
  ui.pair(m.name)
end

function A.reconnectMachine(ui)
  local m = selected(ui)
  if m then server.reconnect(m.id) end
end

function A.forgetMachine(ui)
  local S, m = ui.state, selected(ui)
  if not m then return end
  if not m.url then return notify("This machine needs no pairing.", vim.log.levels.INFO) end
  local prompt = "Forget the pairing with " .. draw.line(m.name) .. "?"
  vim.ui.select({ "Forget", "Cancel" }, { prompt = prompt }, function(choice)
    if choice ~= "Forget" or ui.state ~= S then return end
    server.forget(m.id, report)
  end)
end

---------------------------------------------------------------- model, effort and permission mode
-- Chosen in your own picker. A change to an open thread goes to the thread and machine on screen when the picker opened:
-- if either is gone by the time you choose, nothing is sent. A new thread keeps the choice in its draft.
local function line(item) return draw.line(item.name) end
local pickers = {
  model = { prompt = "Model", list = function(o) return o.models end, none = "No model is available on this machine.",
    label = function(i) return draw.line(i.provider) .. "  " .. line(i) .. (i.legacy and " (legacy)" or "") end },
  effort = { prompt = "Effort", list = function(o) return o.efforts end, none = "This model has no effort levels.", label = line },
  mode = { prompt = "Permission mode", list = function(o) return o.modes end, none = "No permission mode is available.",
    -- The whole point of this list is that nothing is chosen for you: it starts with the safest, and the one that lets
    -- the agent act alone says so.
    label = function(i) return (i.unsafe and "⚠ " or "") .. line(i) .. " — " .. draw.line(i.description) end },
}

local function choose(ui, kind)
  local S, t = ui.state, screen.thread(ui.state)
  if not t then return notify("Open a thread first.") end
  if offline(t) then return end
  local picker, id, draft = pickers[kind], t.id, t.new
  -- The same thread on the same machine, still on screen.
  local function unchanged()
    local now = ui.state == S and screen.on_screen(S) and screen.thread(S)
    return now and now.id == id and now.environment == t.environment
  end
  once("options:" .. id, function(done)
    server.options(draft and t.project_id or id, draft and drafts.ids(id) or nil, function(err, o)
      done(err)
      if err then return end
      if not unchanged() then return notify("The thread changed, so nothing was changed.", vim.log.levels.WARN) end
      local items = picker.list(o)
      if not items or #items == 0 then return notify(picker.none, vim.log.levels.INFO) end
      local function format(item) return (item.current and "● " or "  ") .. picker.label(item) end
      vim.ui.select(items, { prompt = picker.prompt, format_item = format }, function(item)
        if not item then return end
        if not unchanged() then return notify("The thread changed, so nothing was changed.", vim.log.levels.WARN) end
        if draft then
          drafts.choose(id, kind, item, o.model)
          return screen.redraw(S)
        end
        once("choose:" .. id, function(finished)
          server.choose(id, kind, item.id, function(e, note)
            finished(e)
            if note then notify(note, vim.log.levels.INFO) end
          end)
        end)
      end)
    end)
  end)
end
A["modelPicker.toggle"] = function(ui) choose(ui, "model") end
A["composer.effort"] = function(ui) choose(ui, "effort") end
A["composer.mode"] = function(ui) choose(ui, "mode") end

---------------------------------------------------------------- conversation
-- For a step, `entry` is the entry that owns it.
function A.fold(ui, id, open, entry, step)
  requests.of(ui.state, "folds", ui.state.id)[id] = open
  ui.state.follow = false
  if open then screen.retry(ui.state, step) end
  ui.state.cache[entry or id] = nil
  screen.redraw(ui.state)
end

function A.earlier(ui)
  local t = screen.thread(ui.state)
  if t and t.has_earlier then server.load_earlier(t.id, report) end
end

A["thread.stop"] = function(ui)
  local t, S = screen.thread(ui.state), ui.state
  local running = t and (t.status == "working" or t.status == "needs")
  if running then
    if offline(t) then return end
    -- Stops the open thread, whatever the screen last showed. Pressing again before the
    -- server has moved on is the same run: ignore it.
    local last = S.stopped_at and S.stopped_at[t.id]
    if last and vim.uv.hrtime() - last < 1.5e9 then return end
    once("stop:" .. t.id, function(cb)
      S.stopped_at = S.stopped_at or {}
      S.stopped_at[t.id] = vim.uv.hrtime()
      server.stop(t.id, cb)
    end)
  elseif fn.mode() == "i" then
    vim.cmd("stopinsert")
  end
end

-- The patch in a buffer of its own. No keys, options or colours of ours, so the user's setup for diffs applies.
-- `fetch(id, cb)` gets it.
local function show_patch(ui, fetch, none)
  local S = ui.state
  local t = screen.thread(S)
  if not t or t.new then return notify("Open a thread first.") end
  fetch(t.id, function(err, patch)
    -- Too late: the user has moved on.
    if not screen.on_screen(S) or S.id ~= t.id then return end
    if err then return notify(err) end
    if fn.mode() == "i" then return end
    if vim.trim(patch or "") == "" then return notify(none, vim.log.levels.INFO) end
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    layout.name(buf, "diff")
    api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(patch:gsub("\n$", ""), "\n", { plain = true }))
    api.nvim_open_tabpage(buf, true, {})
    vim.bo[buf].filetype = "diff"
  end)
end
A["diff.toggle"] = function(ui) show_patch(ui, server.diff, "This thread has no changes.") end
-- All that the thread's folder has against the base branch, as the card counts it.
function A.changes(ui)
  show_patch(ui, function(id, cb)
    server.changes(id, function(err, changes) cb(err, changes and changes.patch) end, true)
  end, "There are no changes against the base branch.")
end

-- The thread that started this one, and the subagents this one started.
function A.agents(ui)
  local S = ui.state
  local t = S.id and server.thread(S.id)
  local parent, items = t and t.parent and server.thread(t.parent), {}
  if parent then items[1] = { id = parent.id, text = "↰ " .. draw.line(parent.title) } end
  for _, a in ipairs(t and t.subagents or {}) do
    if a.id then
      items[#items + 1] = { id = a.id, text = (a.running and "● " or "  ") .. draw.line(a.title) .. "  " .. format.age(a.at) }
    end
  end
  if #items == 0 then return notify("This thread has no subagents.", vim.log.levels.INFO) end
  vim.ui.select(items, { prompt = "Agents", kind = "neotea_agent", format_item = function(item) return item.text end }, function(item)
    if item and ui.state == S and screen.on_screen(S) and S.id == t.id then A.open(ui, item.id) end
  end)
end

local function reply(ui, thread, e, call)
  local what = requests.key("request", thread, e.request_id)
  if requests.busy(what) then return end
  local function mark(value)
    requests.set_busy(what, value)
    if ui.state then ui.state.cache[e.id] = nil end
    screen.redraw(ui.state)
  end
  mark(true)
  call(function(err)
    if err then mark(nil) end
    report(err)
  end)
end

-- The request, if it is still as drawn and the user has read it. Otherwise show it.
local function confirmed(ui, id)
  local S = ui.state
  local e, rec, hidden = requests.confirm(S, id)
  if e then return e end
  if not rec then return screen.redraw(S) end
  if rec.obscured then return layout.hint("A float covers the request.") end
  if hidden then
    layout.close_popup(S)
    if S.card_covers and layout.valid(S, "card") then
      S.want_card = false
      screen.relayout(S)
    end
    requests.reveal(S, rec)
  end
  layout.hint("Read the request, then press the key again.")
end

function A.respond(ui, id, decision)
  if offline(screen.thread(ui.state)) then return end
  local e, thread = confirmed(ui, id), ui.state.id
  if e then reply(ui, thread, e, function(cb) server.respond(thread, e.request_id, decision, cb) end) end
end

function A.answer(ui, id)
  if offline(screen.thread(ui.state)) then return end
  local e, thread, answers = confirmed(ui, id), ui.state.id, vim.empty_dict()
  if not e then return end
  for _, q in ipairs(e.questions) do
    local pick, values = screen.picks(ui.state, id, q.id), {}
    for i, o in ipairs(q.options) do if pick.chosen[i] then values[#values + 1] = o.value end end
    local other = q.custom ~= false and pick.other or nil
    if q.multiple then
      if (#values > 0 or q.required) and q.minimum and #values < q.minimum then
        return notify("Select at least " .. q.minimum .. " options.")
      end
      if q.maximum and #values > q.maximum then return notify("Select at most " .. q.maximum .. " options.") end
      if other then values[#values + 1] = other end
      if #values == 0 and q.required then return notify("Answer every question first.") end
      answers[q.id] = values
    elseif other or values[1] then
      answers[q.id] = other or values[1]
    elseif q.required ~= false then
      return notify("Answer every question first.")
    elseif #q.options == 0 then
      answers[q.id] = ""
    end
  end
  reply(ui, thread, e, function(cb) server.answer(thread, e.request_id, answers, cb) end)
end

local function picked(ui, e, q)
  ui.state.cache[e.id] = nil
  screen.redraw(ui.state)
  if #e.questions == 1 and not q.multiple then A.answer(ui, e.id) end
end

local function question_of(e, id)
  for _, q in ipairs(e and e.questions or {}) do if q.id == id then return q end end
end

function A.pick(ui, id, question, option)
  local e = requests.current(ui.state, id)
  local q = question_of(e, question)
  if not q then return screen.redraw(ui.state) end
  local pick = screen.picks(ui.state, id, question)
  local on = not pick.chosen[option]
  if not q.multiple then pick.chosen, pick.other = {}, nil end
  pick.chosen[option] = on or not q.multiple or nil
  picked(ui, e, q)
end

function A.pick_other(ui, id, question)
  local S = ui.state
  local e, asked = requests.current(S, id)
  local q = question_of(e, question)
  if not q or q.custom == false then return screen.redraw(S) end
  vim.ui.input({ prompt = "Your answer: ", default = screen.picks(ui.state, id, question).other }, function(text)
    if not text or ui.state ~= S then return end
    if select(2, requests.current(S, id)) ~= asked then
      screen.redraw(S)
      return notify("The question changed, so your answer was not used.", vim.log.levels.WARN)
    end
    local pick = screen.picks(ui.state, id, question)
    pick.other = vim.trim(text) ~= "" and text or nil
    if pick.other and not q.multiple then pick.chosen = {} end
    S.cache[e.id] = nil
    screen.redraw(ui.state)
    if pick.other then picked(ui, e, q) end
  end)
end

function A.accept(ui)
  local e = requests.target(ui.state, { approval = true, question = true })
  if not e then return end
  if e.kind == "approval" then A.respond(ui, e.id, "accept") else A.answer(ui, e.id) end
end

function A.decline(ui)
  local e = requests.target(ui.state, { approval = true })
  if e then A.respond(ui, e.id, "decline") end
end

---------------------------------------------------------------- attachments
-- They belong to the draft of the thread that was open, and go to that thread's machine. A thread that is not created
-- yet asks for its project's.
local function attachments_of(ui)
  local S = ui.state
  return drafts.attachments(S.id or ""), S.id and requests.busy("send:" .. S.id)
end

-- Attach a file to the open thread's draft, or the image on the clipboard when there is no path. Pass paths as they are.
function A.attach(ui, path)
  local S, t = ui.state, screen.thread(ui.state)
  if not t then return notify("Open a thread first.") end
  if offline(t) then return end
  local id, list, sending = S.id, attachments_of(ui)
  if sending then return notify("Still sending the last message.", vim.log.levels.INFO) end
  local function added(err, a)
    if err then return notify(err) end
    drafts.attached(id, a)
    screen.redraw(ui.state)
  end
  once("attach:" .. id, function(cb)
    local target = t.new and t.project_id or t.id
    local function finished(err, a)
      cb()
      added(err, a)
    end
    if path then server.attach(target, path, list, finished) else server.attach_clipboard(target, list, finished) end
  end)
end
function A.pasteImage(ui) A.attach(ui) end

-- Go to the rows of attachments, where Enter opens a file and x removes it.
function A.attachments(ui)
  local S = ui.state
  if #attachments_of(ui) == 0 then return notify("Nothing is attached.", vim.log.levels.INFO) end
  if not layout.valid(S, "composer") then return end
  S.want_strip = true
  layout.focus(S, "composer")
  local col, at = 0, 0
  for _, s in ipairs((S.rows.composer or {})[2] or {}) do
    if s.key then col = at break end
    at = at + #s[1]
  end
  api.nvim_win_set_cursor(S.win.composer, { 2, col })
end

local function under_cursor(ui)
  local S = ui.state
  local at = api.nvim_win_get_cursor(0)
  local seg, row = draw.at(S.rows.composer, at[1], at[2])
  local key = seg and seg.key or row and row.key
  for _, a in ipairs(attachments_of(ui)) do
    if a.id == key then return a end
  end
end

-- A file opens in Neovim, and an image in the system's viewer.
function A.open_attachment(ui, id)
  for _, a in ipairs(attachments_of(ui)) do
    if a.id == id then
      if not vim.uv.fs_stat(a.path) then return notify("'" .. draw.line(a.name) .. "' is gone.") end
      if a.kind ~= "image" then return vim.cmd.tabedit(fn.fnameescape(a.path)) end
      local _, err = vim.ui.open(a.path)
      return report(err)
    end
  end
end

-- One in a message, in the system's viewer too.
function A.open_image(ui, a)
  once("image:" .. a.id, function(cb)
    server.image_file(ui.state.id, a, function(err, path)
      if err then return cb("could not open the image: " .. err) end
      cb(select(2, vim.ui.open(path)))
    end)
  end)
end

function A.detach(ui)
  local S, a = ui.state, under_cursor(ui)
  if not a then return end
  if select(2, attachments_of(ui)) then return notify("Still sending the last message.", vim.log.levels.INFO) end
  server.detach(a)
  drafts.detached(S.id, a)
  if #drafts.attachments(S.id) == 0 then layout.focus(S, "input") end
  screen.redraw(S)
end

---------------------------------------------------------------- message box
function A.newline() api.nvim_put({ "", "" }, "c", false, true) end

function A.complete(ui) require("neotea_ui.completion").request(ui, true) end
A.queued = require("neotea_ui.queue").open
-- Puts it in the message box and sends nothing. Without one, the key is left to Neovim.
function A.suggestion(ui)
  local text = screen.suggestion(ui.state)
  if not text then return false end
  drafts.append(ui.state.id, text)
end

function A.queue(ui) A.send(ui, true) end

function A.send(ui, queued)
  local S, buf = ui.state, ui.state.buf.input
  if fn.pumvisible() == 1 then return api.nvim_feedkeys(vim.keycode("<C-y>"), "n", false) end
  local text, files = drafts.text(buf), vim.list_slice(S.id and drafts.attachments(S.id) or {})
  if not text:find("%S") and #files == 0 then return end
  local id, t = S.id, screen.thread(ui.state)
  if not t then return notify("Open a thread first.") end
  if offline(t) then return end
  if queued and t.new then return notify("Send the first message with Enter.") end
  -- This thread opened by itself a moment ago, so the key was pressed before it showed.
  if requests.too_soon(S.auto_at) then return end
  if requests.busy("send:" .. id) then return notify("Still sending the last message.", vim.log.levels.INFO) end
  -- A file still being taken would be left out of the message, and then dropped from the draft.
  if requests.busy("attach:" .. id) then return notify("Still attaching a file.", vim.log.levels.INFO) end
  api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
  S.follow = true
  local function done(err, created)
    requests.set_busy("send:" .. id, nil)
    if err then
      -- Give the text back, ahead of anything typed since. The attachments never left the draft.
      if text:find("%S") then drafts.append(id, text, true) end
      notify(err)
    else
      drafts.clear(id)
      if t.new then
        drafts.move(id, created)
        if ui.state and ui.state.id == id then ui.show(created) end
      end
    end
    screen.redraw(ui.state)
  end
  requests.set_busy("send:" .. id, true)
  if t.new then
    local pick = drafts.ids(id)
    server.create({ project_id = t.project_id, text = text, model = pick.model, effort = pick.effort, mode = pick.mode,
      attachments = #files > 0 and files or nil }, done)
  else
    local send = queued and server.queue or server.send
    send(id, text, done, #files > 0 and files or nil)
  end
  screen.redraw(ui.state)
end

return A
