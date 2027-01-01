-- State to a drawn screen. `S` is the state of one open neotea, made by open() in init.lua.
local api = vim.api
local draw, keys, layout = require("neotea_ui.draw"), require("neotea_ui.keys"), require("neotea_ui.layout")
local details, drafts, requests = require("neotea_ui.details"), require("neotea_ui.drafts"), require("neotea_ui.requests")
local images = require("neotea_ui.images")
local server = require("neotea.api")
local M = {}
local hint_ns = api.nvim_create_namespace("neotea-hint")
local components = {
  sidebar = require("neotea_ui.components.sidebar"), conversation = require("neotea_ui.components.conversation"),
  composer = require("neotea_ui.components.composer"), card = require("neotea_ui.components.card"),
  help = require("neotea_ui.components.help"), machines = require("neotea_ui.components.machines"),
}

-- The components with the user's replacements merged in.
function M.parts(replacements)
  local parts = {}
  for name, default in pairs(components) do
    parts[name] = vim.tbl_extend("force", default, replacements[name] or {})
  end
  -- A render() of the user's own may not know of the pictures, so it gets none unless it comes with its own.
  local composer = replacements.composer or {}
  if composer.render and not composer.thumbnails then parts.composer.thumbnails = function() return {} end end
  return parts
end

function M.on_screen(S) return S ~= nil and api.nvim_get_current_tabpage() == S.tab end

---------------------------------------------------------------- what components see
-- A thread that is not created yet has an id that names its project.
function M.new_id(project_id) return "new:" .. project_id end
function M.new_project(id) return id and id:match("^new:(.*)$") end

-- The open thread, or a stand-in for one that is not created yet. That one shows only what was chosen for it.
function M.thread(S)
  local project_id = M.new_project(S.id)
  if not project_id then return S.id and server.thread(S.id) end
  for _, p in ipairs(server.projects()) do
    if p.id == project_id then
      local c = drafts.choice(S.id)
      return { id = S.id, new = true, starting = requests.busy("send:" .. S.id), title = "New thread", project = p.title,
        project_id = p.id, environment = p.environment, host = p.host, status = "idle", loaded = true, entries = {},
        model = c.model and c.model.short, provider = c.model and c.model.kind, effort = c.effort and c.effort.id,
        mode = c.mode and c.mode.name }
    end
  end
end

-- What the user chose so far: `chosen`, a set of option positions, and `other`, typed text.
function M.picks(S, entry, question)
  local all = requests.of(S, "picks", S.id)
  all[entry] = all[entry] or {}
  all[entry][question] = all[entry][question] or { chosen = {} }
  return all[entry][question]
end

-- Seconds a run has taken. The server only sends them with an event, so count on from the last one.
local function elapsed(S, e, stale)
  if not e.running or stale then return e.seconds or 0 end
  local clock = S.clocks[e.id]
  if not clock or clock.seconds ~= e.seconds then
    clock = { seconds = e.seconds, at = vim.uv.hrtime() }
    S.clocks[e.id] = clock
  end
  return (e.seconds or 0) + math.floor((vim.uv.hrtime() - clock.at) / 1e9)
end

-- The body of a step. T3 leaves long ones out, so those are fetched when first drawn open, once per status.
local function body(S, e, step)
  if not step.deferred then return step end
  local known = S.bodies[step.id]
  if known and known.status == step.status then return known end
  local mine = { status = step.status, loading = true }
  S.bodies[step.id] = mine
  server.step_detail(S.id, step.id, vim.schedule_wrap(function(err, result)
    -- Opening another thread empties S.bodies, so a late reply ends here.
    if S.bodies[step.id] ~= mine then return end
    mine.loading = nil
    if err then mine.error = err else mine.detail, mine.diff = result.detail, result.diff end
    S.cache[e.id] = nil
    M.draw(S, "conversation")
  end))
  return mine
end

-- Forget a failed fetch, so that unfolding tries again.
function M.retry(S, step_id)
  if step_id and S.bodies[step_id] and S.bodies[step_id].error then S.bodies[step_id] = nil end
end

-- An image attachment as rows, at most `columns` by `lines` cells. `entry` is the id of the message it is in, or nil for
-- the draft. With `cover` it fills that box, and while it loads or if it can't be shown a box with its name or the reason
-- stands there. Without, that is nil and the reason. Always nil in a terminal without pictures.
local function image(S, a, columns, lines, entry, cover)
  local id = S.id
  local img = images.get((entry or "draft") .. "/" .. a.id, function(cb) server.image(id, a, cb) end, function()
    if entry then S.cache[entry] = nil end
    S.redraw()
  end)
  if img and img.id then return images.rows(img, columns, lines, a.name, cover) end
  if img and cover then return images.tile(columns, lines, img.error and "Not shown: " .. img.error or a.name) end
  return nil, img and img.error
end

---------------------------------------------------------------- machines
function M.several() return #server.environments() > 1 end

function M.machines() return server.environments() end

-- The machine a thread is on, if it is not online.
function M.down(thread)
  for _, env in ipairs(server.environments()) do
    if env.id == thread.environment then return env.status ~= "online" and env or nil end
  end
end

-- False for a thread on a machine that is not online, when there are several. What we know of it is stale.
function M.live(thread)
  return not (thread and M.several() and M.down(thread))
end

-- The list can be limited to some machines and some projects. S.machines and S.projects hold the ids chosen. An empty
-- list from the two functions below means no limit.
local function allows(list, id)
  for _, item in ipairs(list) do if item.id == id then return true end end
  return #list == 0
end

function M.shown_machines(S)
  return vim.tbl_filter(function(m) return S.machines[m.id] end, server.environments())
end

-- The machine selected in the popup of machines.
function M.selected_machine(S)
  local machines = server.environments()
  for _, m in ipairs(machines) do
    if m.id == S.machine then return m end
  end
  return machines[1]
end

-- Projects of a machine that is not shown do not count, but stay chosen for when it is.
function M.shown_projects(S)
  if not next(S.projects) then return {} end
  return vim.tbl_filter(function(p) return S.projects[p.id] end, M.projects(S))
end

-- The projects of the machines shown.
function M.projects(S)
  local machines = M.shown_machines(S)
  return vim.tbl_filter(function(p) return allows(machines, p.environment) end, server.projects())
end

-- The threads of the projects shown, or all of them, whatever machines are shown.
function M.project_threads(S)
  local projects = M.shown_projects(S)
  return vim.tbl_filter(function(t) return allows(projects, t.project_id) end, server.threads())
end

-- The threads in the list.
function M.threads(S)
  local machines = M.shown_machines(S)
  return vim.tbl_filter(function(t) return allows(machines, t.environment) end, M.project_threads(S))
end

-- Lift the limits that hide a thread from the list.
function M.unhide(S, t)
  if allows(M.shown_machines(S), t.environment) then return end
  S.machines = {}
  -- That can bring back projects chosen on a machine that was not shown.
  if not allows(M.shown_projects(S), t.project_id) then S.projects = {} end
end

-- `threads` as the list groups them: active, working and settled. A working thread stays in its group when its
-- machine drops, so the list holds still.
function M.sections(threads)
  local active, working, settled = {}, {}, {}
  for _, t in ipairs(threads) do
    table.insert(t.settled and settled or t.status == "working" and working or active, t)
  end
  return { active = active, working = working, settled = settled }
end

-- The open thread's machine. Without a thread, the one that is best connected.
local function connection(thread)
  local best
  for _, e in ipairs(server.environments()) do
    if thread and e.id == thread.environment then return e end
    if not best or e.status == "online" or (e.status == "connecting" and best.status == "offline") then best = e end
  end
  return best
end

-- The message T3 suggests next, while the message box is empty and nothing is on its way.
function M.suggestion(S)
  local t = layout.is_empty(S.buf.input) and M.thread(S)
  if not t or t.status == "working" or not M.live(t) then return end
  return not requests.busy("send:" .. t.id) and t.suggestion or nil
end

local function context(S, name, extra)
  local win, thread, threads = S.win[name], M.thread(S), M.threads(S)
  local machines = M.machines()
  local down = {}
  for _, m in ipairs(machines) do down[m.id] = m.status ~= "online" and m or nil end
  -- Rows drawn while a machine was live or not must not outlive that.
  local live = not (#machines > 1 and thread and down[thread.environment])
  if S.was_live ~= live then S.cache, S.was_live = {}, live end
  local known = thread and details.of(S, thread) or {}
  return vim.tbl_extend("force", {
    thread = thread, threads = threads, sections = M.sections(threads), connection = connection(thread),
    machines = machines, several = #machines > 1, shown_machines = M.shown_machines(S), shown_projects = M.shown_projects(S),
    -- Whether what we know of a thread is current. With one machine it always is, as far as the screen can tell.
    live = function(t) return not (#machines > 1 and t and down[t.environment]) end,
    -- The machine that makes it stale, or nil.
    down = function(t) return #machines > 1 and t and down[t.environment] or nil end,
    missing = not thread and S.id ~= nil and S.seen == S.id, creating = not thread and S.id ~= nil and S.seen ~= S.id,
    width = win and api.nvim_win_get_width(win), height = win and api.nvim_win_get_height(win),
    pad = S.pad, text_width = S.text_width, compact = S.compact,
    focused = win == api.nvim_get_current_win(), hover = S.hover, show_working = S.show_working, show_settled = S.show_settled,
    draft_empty = layout.is_empty(S.buf.input), cache = S.cache, strip = S.strip, below = S.below or 0,
    attachments = drafts.attachments(S.id or ""), suggestion = M.suggestion(S),
    stats = known.machine or {}, limits = known.limits or {}, changes = known.changes or thread and thread.changes,
    parent = thread and thread.parent and server.thread(thread.parent),
    picks = function(entry, question) return M.picks(S, entry, question) end,
    answering = function(request_id) return requests.busy(requests.key("request", S.id or "", request_id)) end,
    elapsed = function(e) return elapsed(S, e, #machines > 1 and thread and down[thread.environment]) end,
    body = function(e, step) return body(S, e, step) end,
    image = function(...) return image(S, ...) end,
    is_open = function(id, default)
      local open = requests.of(S, "folds", S.id or "")[id]
      if open == nil then return default end
      return open
    end,
    key = function(action) return keys.label(action, S.config.keys) end,
    keys = keys.help(S.config.keys),
  }, extra or {})
end

---------------------------------------------------------------- drawing
local function render(S, name, ctx)
  local ok, rows = pcall(function()
    local rows = assert(S.parts[name].render(ctx), "render returned nothing")
    if S.config.components[name] then
      for _, row in ipairs(rows) do
        for _, s in ipairs(row) do assert(not s[1]:find("\n"), "a segment has a line break") end
      end
    end
    return rows
  end)
  if ok then return rows end
  return draw.wrap({ { name .. ": " .. draw.line(rows), "NeoteaRed" } }, ctx.width)
end

-- Call a component's other function. A broken replacement falls back to the default.
local function hook(S, name, what, ctx)
  local ok, result = pcall(S.parts[name][what], ctx)
  if ok and result then return result end
  return components[name][what](ctx)
end

local function refresh(S, name, rows, follow)
  S.rows[name] = rows
  draw.refresh(S.win[name], S.buf[name], rows, follow)
end

local drawers = {}

-- The rows hidden below a window. Negative when it shows empty rows below the end.
local function below(win)
  local info = vim.fn.getwininfo(win)[1]
  return math.max(1, api.nvim_buf_line_count(info.bufnr) - info.height + 1) - info.topline
end

-- After a window was drawn or scrolled: leave no empty rows below its end. Returns the rows hidden there.
local function fit(win)
  local hidden = below(win)
  if hidden < 0 then
    api.nvim_win_call(win, function() vim.fn.winrestview({ topline = vim.fn.winsaveview().topline + hidden }) end)
  end
  return math.max(0, hidden)
end

-- Fit the conversation and count what is hidden. Returns whether the count changed, for the composer to show.
local function fit_conversation(S)
  local before = S.below
  S.below = fit(S.win.conversation)
  return S.below ~= before
end

-- Scroll a window down by at most `lines`, and never past its end. fit() alone is too late for the wheel:
-- Neovim can draw the empty rows first.
function M.scroll_down(win, lines)
  lines = math.min(lines, below(win))
  if lines > 0 then api.nvim_win_call(win, function() vim.cmd(("normal! %d\5"):format(lines)) end) end
end

function M.sidebar_scrolled(S)
  if layout.valid(S, "sidebar") then fit(S.win.sidebar) end
end

-- The conversation scrolled by `lines`. The wheel can reach the end without taking the cursor there, so the next
-- draw follows from here too. Not from a request: the cursor says which one a key is for.
function M.scrolled(S, lines)
  if not layout.valid(S, "conversation") then return end
  if fit_conversation(S) then M.draw(S, "composer") end
  local row = (S.rows.conversation or {})[api.nvim_win_get_cursor(S.win.conversation)[1]]
  if S.below > 0 then S.follow = false elseif lines > 0 and row and not S.shown[row.key] then S.follow = true end
end

function drawers.conversation(S, ctx)
  local win, buf = S.win.conversation, S.buf.conversation
  local bar = draw.statusline(hook(S, "conversation", "title", ctx))
  if vim.wo[win].winbar ~= bar then vim.wo[win][0].winbar = bar end
  -- A reconnect unloads the thread for a moment. Keep showing what was there.
  if ctx.thread and not ctx.thread.loaded and S.drawn == S.id then return end
  S.drawn = ctx.thread and ctx.thread.loaded and S.id or nil
  requests.track(S, ctx.thread)
  local rows = render(S, "conversation", ctx)
  local follow = S.follow or api.nvim_win_get_cursor(win)[1] >= api.nvim_buf_line_count(buf)
  S.follow = false
  refresh(S, "conversation", rows, follow)
  local changed = fit_conversation(S)
  S.placed = api.nvim_win_get_cursor(win)
  requests.place(S)
  if changed then M.draw(S, "composer") end
end

function drawers.composer(S, ctx)
  -- The rows of attachments change the height of the frame.
  ctx.thumbnails = hook(S, "composer", "thumbnails", ctx)
  local shown = ctx.thumbnails.shown or {}
  ctx.listed = vim.tbl_filter(function(a) return not shown[a.id] end, ctx.attachments)
  local strip = math.min(#ctx.listed, S.parts.composer.max_strip) + #ctx.thumbnails
  if strip ~= (S.strip or 0) then
    S.strip = strip
    return M.relayout(S)
  end
  refresh(S, "composer", render(S, "composer", ctx))
  S.shown_settled = ctx.thread and ctx.thread.settled
  api.nvim_buf_clear_namespace(S.buf.input, hint_ns, 0, -1)
  if ctx.draft_empty then
    api.nvim_buf_set_extmark(S.buf.input, hint_ns, 0, 0, {
      virt_text = { { draw.clip(hook(S, "composer", "placeholder", ctx), S.text_width), "NeoteaDim" } }, virt_text_pos = "overlay",
    })
  end
end

function drawers.card(S, ctx)
  local rows = render(S, "card", ctx)
  local room = math.max(1, api.nvim_win_get_height(S.win.conversation) - 3)
  api.nvim_win_set_height(S.win.card, math.max(1, math.min(#rows, room)))
  refresh(S, "card", rows)
end

function drawers.sidebar(S, ctx)
  local win = S.win.sidebar
  local before = (S.rows.sidebar or {})[api.nvim_win_get_cursor(win)[1]]
  refresh(S, "sidebar", render(S, "sidebar", ctx))
  fit(win)
  -- Settling must not hit a thread that has just moved under the cursor.
  local now = S.rows.sidebar[api.nvim_win_get_cursor(win)[1]]
  if before and now and before.key ~= now.key then S.slid_at = vim.uv.hrtime() end
  S.listed = {}
  for _, t in ipairs(ctx.threads) do S.listed[t.id] = t.settled end
end

function M.draw(S, name)
  if not M.on_screen(S) or not layout.valid(S, name) then return end
  local thread = name == "card" and M.thread(S)
  if thread then details.look(S, thread, function() M.draw(S, "card") end) end
  drawers[name](S, context(S, name))
end

-- `keep_list` leaves the sidebar alone, for changes inside the open thread.
function M.redraw(S, keep_list)
  if not M.on_screen(S) then return end
  if M.thread(S) then S.seen = S.id end
  for _, name in ipairs({ "conversation", "composer", "card" }) do M.draw(S, name) end
  if not keep_list then M.draw(S, "sidebar") end
  if S.popup and S.popup.name == "machines" then S.popup.draw() end
end

function M.relayout(S)
  if not M.on_screen(S) then return end
  local pad, width = S.pad, S.text_width
  layout.apply(S, function(ctx) return hook(S, "composer", "layout", ctx) end)
  if S.pad ~= pad or S.text_width ~= width then
    S.cache = {}
    requests.forget_read(S)
  end
  M.redraw(S)
  if S.popup and S.popup.name ~= "machines" then S.popup.draw() end
end

-- What the popup of machines shows on top of the rest.
local function machine_context(S, redraw)
  local selected, counts, visible = M.selected_machine(S), { working = 0, needs = 0 }, {}
  for _, t in ipairs(server.threads()) do
    if t.environment == selected.id and counts[t.status] and not t.settled then counts[t.status] = counts[t.status] + 1 end
  end
  for _, m in ipairs(server.environments()) do visible[m.id] = next(S.machines) == nil or S.machines[m.id] == true end
  return { selected = selected, counts = counts, visible = visible, show_keys = S.machine_keys,
    stats = details.load(S, selected, redraw) }
end

-- `map(buf)` adds the keys.
function M.popup(S, name, map)
  layout.popup(S, name, S.parts[name].width, function(width, height)
    local extra = { width = width, height = height, focused = true }
    if name == "machines" then
      extra = vim.tbl_extend("error", extra, machine_context(S, function()
        if S.popup and S.popup.name == name then S.popup.draw() end
      end))
    end
    local ctx = context(S, name, extra)
    local rows = render(S, name, ctx)
    local footer = S.parts[name].footer
    return rows, footer and { title = "Machines", footer = hook(S, name, "footer", ctx) }
  end, map)
end

return M
