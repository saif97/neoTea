-- Pictures through the Kitty graphics protocol. The terminal is sent each picture once. In the text stand cells that name
-- it (Unicode placeholders), so it scrolls and is covered like any other text, and a multiplexer can move it.
-- https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders
local api = vim.api
local draw = require("neotea_ui.draw")
local M = {}
local known = {}       -- key -> { id, width, height } once sent, { error } if that failed, {} while it loads
local supported = false
local waiting, loading = {}, 0 -- loads not started yet, and how many are under way
local AT_ONCE = 3
local changed = function() end
local QUERY = 7403     -- any number: the terminal repeats it in its answer
local CELL = { 8, 16 } -- a usual cell in T3's pixels. The terminal keeps the proportions, so a wrong guess only leaves a margin.

local CHAR = vim.fn.nr2char(0x10EEEE)
-- kitty's rowcolumn-diacritics.txt. The nth one stands for row or column n - 1.
local marks = vim.tbl_map(function(hex) return vim.fn.nr2char(tonumber(hex, 16)) end, vim.split(
  "305 30D 30E 310 312 33D 33E 33F 346 34A 34B 34C 350 351 352 357 35B 363 364 365 366 367 368 369 36A 36B 36C "
  .. "36D 36E 36F 483 484 485 486 487 592 593 594 595 597 598 599 59C 59D 59E 59F 5A0 5A1 5A8 5A9 5AB 5AC 5AF 5C4 "
  .. "610 611 612 613 614 615 616 617 657 658 659 65A 65B 65D 65E 6D6 6D7 6D8 6D9 6DA 6DB 6DC 6DF 6E0 6E1 6E2 6E4 "
  .. "6E7 6E8 6EB 6EC 730 732 733 735 736 73A 73D 73F 740 741 743 745 747 749 74A 7EB 7EC 7ED 7EE 7EF 7F0 7F1 7F3 "
  .. "816 817 818 819 81B 81C 81D 81E 81F 820 821 822 823 825 826 827 829 82A 82B 82C 82D 951 953 954 F82 F83 F86 "
  .. "F87 135D 135E 135F 17DD 193A 1A17 1A75 1A76 1A77 1A78 1A79 1A7A 1A7B 1A7C 1B6B 1B6D 1B6E 1B6F 1B70 1B71 "
  .. "1B72 1B73 1CD0 1CD1 1CD2 1CDA 1CDB 1CE0 1DC0 1DC1 1DC3 1DC4 1DC5 1DC6 1DC7 1DC8 1DC9 1DCB 1DCC 1DD1 1DD2 "
  .. "1DD3 1DD4 1DD5 1DD6 1DD7 1DD8 1DD9 1DDA 1DDB 1DDC 1DDD 1DDE 1DDF 1DE0 1DE1 1DE2 1DE3 1DE4 1DE5 1DE6 1DFE "
  .. "20D0 20D1 20D4 20D5 20D6 20D7 20DB 20DC 20E1 20E7 20E9 20F0 2CEF 2CF0 2CF1 2DE0 2DE1 2DE2 2DE3 2DE4 2DE5 "
  .. "2DE6 2DE7 2DE8 2DE9 2DEA 2DEB 2DEC 2DED 2DEE 2DEF 2DF0 2DF1 2DF2 2DF3 2DF4 2DF5 2DF6 2DF7 2DF8 2DF9 2DFA "
  .. "2DFB 2DFC 2DFD 2DFE 2DFF A66F A67C A67D A6F0 A6F1 A8E0 A8E1 A8E2 A8E3 A8E4 A8E5 A8E6 A8E7 A8E8 A8E9 A8EA "
  .. "A8EB A8EC A8ED A8EE A8EF A8F0 A8F1 AAB0 AAB2 AAB3 AAB7 AAB8 AABE AABF AAC1 FE20 FE21 FE22 FE23 FE24 FE25 "
  .. "FE26 10A0F 10A38 1D185 1D186 1D187 1D188 1D189 1D1AA 1D1AB 1D1AC 1D1AD 1D242 1D243 1D244", " "))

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

-- A box of one segment a row. `text` stands in the first, so that motions and search find it even under a picture.
function M.tile(columns, lines, text)
  local rows = {}
  text = draw.clip(draw.line(text), columns)
  for y = 1, lines do
    local line = y == 1 and text or ""
    rows[y] = { { line .. (" "):rep(columns - draw.width(line)), "NeoteaMuted", bg = "NeoteaBlockBg" } }
  end
  return rows
end

-- The picture as such a box, at most `columns` by `lines` cells and never larger than it is. With `cover` it fills the
-- box and what does not fit is cut off on both sides, by leaving out those cells.
function M.rows(img, columns, lines, text, cover)
  local width, height = img.width / CELL[1], img.height / CELL[2]
  local scale = cover and math.max(columns / width, lines / height) or math.min(1, columns / width, lines / height)
  if cover then
    -- Whole cells in the direction that is cut, or the terminal's margin would show at the edge of the box.
    local cut = width * scale > columns + 0.01 and width * scale or height * scale
    scale = scale * math.ceil(cut - 0.01) / cut
  end
  local round = cover and function(n) return math.floor(n + 0.5) end or function(n) return math.ceil(n - 0.01) end
  local function cells(size) return math.max(1, math.min(#marks, round(size * scale))) end
  local c, r = cells(width), cells(height)
  local size = ("c=%d,r=%d"):format(c, r)
  if img.size ~= size then
    img.size = size
    send(("a=p,U=1,i=%d,p=1,%s"):format(img.id, size))
  end
  columns, lines = math.min(columns, c), math.min(lines, r)
  local left, top = math.floor((c - columns) / 2), math.floor((r - lines) / 2)
  local rows = M.tile(columns, lines, text)
  for y, row in ipairs(rows) do
    local out = {}
    for x = 1, columns do out[x] = CHAR .. marks[top + y] .. marks[left + x] end
    row[1].over, row[1].bg = { table.concat(out), group(img) }, nil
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
