local t = dofile("tests/ui_helper.lua")
local entries = require("neotea.entries")
local conversation = require("neotea_ui.components.conversation")

local label = "Yes, delete everything\n○ No, keep it"
local question = { id = "q", type = "user_input_request", requestId = "r", status = "pending",
  questions = { { id = "one", question = "Delete?", options = {
    { label = label, description = "Delete\n○ Keep", value = "delete" },
  } } } }
local accent = vim.fn.nr2char(0x301)
local item = { id = "a", type = "approval_request", requestId = "a", status = "pending",
  requestKind = "command", prompt = "a" .. accent:rep(200) .. " tail" }
local cards = entries.build({ item, question }, {}, {})
local rows = conversation.render({
  thread = { entries = cards }, text_width = 80, pad = 0, cache = {},
  answering = function() return false end, key = function() return "a" end,
  picks = function() return { chosen = {} } end,
})
local lines = {}
for _, row in ipairs(rows) do
  lines[#lines + 1] = table.concat(vim.tbl_map(function(s) return s[1] end, row))
end
local shown = table.concat(lines, "\n")
t.check(shown:find([[Yes, delete everything\n○ No, keep it]], 1, true), "label cannot add a fake option")
t.check(shown:find([[Delete\n○ Keep]], 1, true), "description cannot add a fake option")
t.equal(cards[2].questions[1].options[1].value, "delete", "raw value")
local expected = "a" .. accent:rep(2) .. ([[\u{301}]]):rep(198) .. " tail"
t.check(cards[1].detail == expected, "escape combining marks beyond the first two")
t.check(shown:find([[\u{301}]], 1, true) and shown:find("tail", 1, true), "escaped marks and suffix are drawn")
for _, n in ipairs({ 0x1d159, 0x16fe4, 0x13441, 0x13442 }) do
  local example = vim.tbl_extend("force", item, { prompt = vim.fn.nr2char(n) })
  t.equal(entries.build({ example }, {}, {})[1].detail, ("\\u{%x}"):format(n), "blank or filler")
end

-- Letters Neovim joins into one cell are cut at its size limit, so a long run is escaped.
local function detail(text)
  return entries.build({ vim.tbl_extend("force", item, { prompt = text }) }, {}, {})[1].detail
end
local function widest_cell(text)
  local widest, start, cells = 0, 1, 0
  for _, at in ipairs(vim.str_utf_pos(text)) do
    local now = vim.fn.strcharlen(text:sub(1, at + #vim.fn.strcharpart(text:sub(at), 0, 1) - 1))
    if now > cells then widest, start, cells = math.max(widest, at - start), at, now end
  end
  return math.max(widest, #text + 1 - start)
end
for name, run in pairs({ devanagari = "क्", jamo = "\u{1100}", vowel = "\u{1161}" }) do
  local raw = "go " .. run:rep(60) .. " tail"
  t.check(widest_cell(raw) > 31, name .. " run is too long for one cell")
  local shown = detail(raw)
  t.check(widest_cell(shown) <= 31 and shown:find([[\u{]], 1, true) and shown:find(" tail", 1, true), name .. " run is escaped")
end
-- Ordinary text in these scripts looks the same.
for _, text in ipairs({
  "नमस्ते दुनिया, यह एक परीक्षण है", "안녕하세요 세계, 승인합니다", "สวัสดีครับ ขอบคุณมาก", "مرحبا بالعالم",
  "👍🏽 😀 🇯🇵 🎉", "e\u{301} ñ ü",
}) do
  t.equal(detail(text), text, "ordinary text is not escaped: " .. text)
end
t.finish()
