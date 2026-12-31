-- Pictures through the Kitty graphics protocol. The terminal is sent each picture once. In the text stand cells that name
-- it (Unicode placeholders), so it scrolls and is covered like any other text, and a multiplexer can move it.
-- https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders
local api = vim.api
local M = {}
local known = {}       -- key -> { id, width, height } once sent, { error } if that failed, {} while it loads
local supported = false
local waiting, loading = {}, 0 -- loads not started yet, and how many are under way
local AT_ONCE = 3
local changed = function() end
local QUERY = 7403     -- any number: the terminal repeats it in its answer
local CELL = { 10, 20 } -- a usual cell in pixels. The terminal keeps the proportions, so a wrong guess only leaves a margin.

local CHAR = vim.fn.nr2char(0x10EEEE)
-- The first of kitty's rowcolumn-diacritics.txt. The nth one stands for row or column n - 1.
local marks = vim.tbl_map(function(hex) return vim.fn.nr2char(tonumber(hex, 16)) end, vim.split(
  "305 30D 30E 310 312 33D 33E 33F 346 34A 34B 34C 350 351 352 357 35B 363 364 365 366 367 368 369 36A 36B 36C 36D 36E 36F "
  .. "483 484 485 486 487 592 593 594 595 597 598 599 59C 59D 59E 59F 5A0 5A1 5A8 5A9 5AB 5AC 5AF 5C4 610 611 612 613 614 615", " "))

-- `q=2`: no answers, which would arrive as typed text in some terminals.
local function command(control, data) return "\27_Gq=2," .. control .. (data and ";" .. data or "") .. "\27\\" end
local function send(control) api.nvim_ui_send(command(control)) end

local function transmit(id, png)
  local data, out = vim.base64.encode(png), {}
  for at = 1, #data, 4096 do
    local more = at + 4096 <= #data and 1 or 0
    out[#out + 1] = command(at == 1 and ("a=t,t=d,f=100,i=%d,m=%d"):format(id, more) or "m=" .. more, data:sub(at, at + 4095))
  end
  api.nvim_ui_send(table.concat(out))
end

local function group(img) return ("NeoteaImage%06x"):format(img.id) end
-- The colour of the cells is the number of the picture.
function M.highlight()
  for _, img in pairs(known) do
    if img.id then api.nvim_set_hl(0, group(img), { fg = img.id, nocombine = true }) end
  end
end

local function reset() known, waiting, loading = {}, {}, 0 end

-- Ask the terminal whether it shows pictures. `on_change()` runs whenever rows with pictures in them are out of date.
-- WezTerm and Konsole say yes, but have no placeholders.
function M.detect(augroup, on_change)
  changed = on_change
  if vim.env.TERM_PROGRAM == "WezTerm" or vim.env.KONSOLE_VERSION then return end
  api.nvim_create_autocmd("TermResponse", { group = augroup, callback = function(e)
    local answer = type(e.data) == "table" and e.data.sequence or ""
    if supported or not vim.o.termguicolors or not answer:find(("^\27_Gi=%d;OK"):format(QUERY)) then return end
    supported = true
    changed()
  end })
  M.ask()
end

-- Another terminal may have attached, which has none of the pictures.
function M.ask()
  reset()
  supported = false
  api.nvim_ui_send(("\27_Gi=%d,s=1,v=1,a=q,t=d,f=24;AAAA\27\\"):format(QUERY))
  changed()
end

-- A few at a time: a thread can hold many, and each is a download and maybe a conversion.
local function next_load()
  while loading < AT_ONCE and waiting[1] do
    loading = loading + 1
    table.remove(waiting, 1)()
  end
end

-- The picture `key`, or nil if the terminal shows none. The first call starts `load(cb)`, which gives cb(err, png).
-- `done()` runs when there is something new to draw.
function M.get(key, load, done)
  if not supported then return nil end
  local img = known[key]
  if img then return img end
  img = {}
  known[key] = img
  local function loaded(err, png)
    if known[key] ~= img then return end
    loading = loading - 1
    local width, height
    if png and #png >= 24 then
      local function int(at)
        local a, b, c, d = png:byte(at, at + 3)
        return ((a * 256 + b) * 256 + c) * 256 + d
      end
      width, height = int(17), int(21)
    end
    if err or not width or width == 0 or height == 0 then
      img.error = err or "not a valid image"
    else
      -- Random, since other programs may show pictures in this terminal too.
      local a, b, c = vim.uv.random(3):byte(1, 3)
      img.width, img.height, img.id = width, height, math.max(1, (a * 256 + b) * 256 + c)
      M.highlight()
      transmit(img.id, png)
    end
    done()
    next_load()
  end
  waiting[#waiting + 1] = function() load(loaded) end
  next_load()
  return img
end

-- The picture as rows of one segment each, at most `columns` by `lines` cells and never larger than it is.
function M.rows(img, columns, lines)
  columns, lines = math.min(columns, #marks), math.min(lines, #marks)
  local scale = math.min(1, columns * CELL[1] / img.width, lines * CELL[2] / img.height)
  local c = math.max(1, math.min(columns, math.ceil(img.width * scale / CELL[1])))
  local r = math.max(1, math.min(lines, math.ceil(img.height * scale / CELL[2])))
  local size = ("c=%d,r=%d"):format(c, r)
  if img.size ~= size then
    img.size = size
    send(("a=p,U=1,i=%d,p=1,%s"):format(img.id, size))
  end
  local rows = {}
  for y = 1, r do
    local cells = {}
    for x = 1, c do cells[x] = CHAR .. marks[y] .. marks[x] end
    rows[y] = { { (" "):rep(c), over = { table.concat(cells), group(img) } } }
  end
  return rows
end

-- Start over with those that failed or never came: a connection that drops gives no answer.
function M.retry()
  local sent, any = {}, false
  for key, img in pairs(known) do
    if img.id then sent[key] = img else any = true end
  end
  if not any then return end
  reset()
  known = sent
  changed()
end

-- Free them in the terminal too.
function M.clear()
  for _, img in pairs(known) do
    if img.id then send("a=d,d=I,i=" .. img.id) end
  end
  reset()
end

return M
