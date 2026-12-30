vim.opt.rtp:prepend(vim.uv.cwd())
local t = dofile("tests/ui_helper.lua")
local draw, markdown = require("neotea_ui.draw"), require("neotea_ui.markdown")
local mock = dofile("tests/mock_api.lua")

local function text(rows)
  return vim.tbl_map(function(row)
    return (table.concat(vim.tbl_map(function(s) return s[1] end, row)):gsub("%s+$", ""))
  end, rows)
end
local function find(rows, wanted)
  for _, row in ipairs(rows) do for _, s in ipairs(row) do if s[1]:find(wanted, 1, true) then return s end end end
end

-- Untrusted text
t.equal(draw.clean("a\27[31mred\27[0m\0\7\r\nb\194\155c\226\128\174d\te"), "ared\nbcd    e", "clean")
t.equal(draw.clean("\27]8;;http://x\7link\27]8;;\7"), "link", "clean OSC")
t.equal(draw.statusline({ { "%{system('x')}", "Foo" } }), "%#Foo#%%{system('x')}", "statusline escapes")

t.equal(draw.clean("a\128\191b\195c日\230\151"), "abc日", "clean invalid bytes")
t.equal(draw.line("a  \n \n b  c"), "a b  c", "line")

-- Widths
t.equal({ draw.cut("日本語", 3) }, { "日", "本語" }, "cut wide")
t.equal(draw.clip("日本語", 5), "日本…", "clip wide")
t.equal(text(draw.wrap({ { "one two three" } }, 7)), { "one two", "three" }, "wrap")
t.equal(text(draw.wrap({ { "ab", "X" }, { ", cd" } }, 4)), { "ab,", "cd" }, "punctuation stays with its word")
t.equal(text(draw.wrap({ { "日本" } }, 1)), { "日", "本" }, "wrap narrower than a character")
t.equal(draw.segs_width(draw.spread(20, { { ("x"):rep(30) } }, { { "main" } })), 20, "spread never overflows")
t.equal(draw.statusline(draw.spread(9, { { "abcdefgh" } }, { { "yz" } })):gsub("%%#NeoteaText#", ""), "abcde… yz", "spread clips the left")

-- Every form fits at every width
for width = 12, 130 do
  for _, row in ipairs(markdown.render(mock.markdown, width)) do
    if draw.segs_width(row) > width then
      t.check(false, ("markdown overflows at %d: %s"):format(width, text({ row })[1]))
      break
    end
  end
end

local rows = markdown.render(mock.markdown, 80)
t.equal(find(rows, "Heading one")[2], "NeoteaHeading", "heading")
t.equal(find(rows, "inside")[2], "NeoteaBold", "bold around code")
t.equal(find(rows, "italic")[2], "NeoteaItalic", "italic")
t.equal(find(rows, "snake_case_name")[2], "NeoteaText", "snake case")
t.equal(find(rows, "the docs").url, "https://neovim.io/doc", "link target")
t.equal(find(rows, "https://example.com").url:sub(-15), "=query&and=more", "bare url, without the full stop")
t.equal(find(rows, "local file").url, nil, "file links are not opened")
t.equal(find(rows, "return")[2], "NeoteaKeyword", "tree-sitter")
local all = table.concat(text(rows), "\n")
for _, part in ipairs({ "  • one", "      ◦ nested two", "☑ done task", "  10. tenth", "│ A quote", "Name       │ What it does", "───" }) do
  t.check(all:find(part, 1, true), "markdown has " .. part .. "\n" .. all)
end
t.equal(text(markdown.render("```lua\nlocal x =", 30))[3], "  local x =", "unclosed fence while streaming")
t.equal(find(markdown.render("[x](javascript:alert)", 30), "x").url, nil, "only http links")
t.equal(find(markdown.render("```../../x\ny\n```", 30), "y")[2], "NeoteaText", "odd language names are ignored")
t.equal(text(markdown.render("a\nb", 30)), { "a b" }, "soft break")
t.equal(text(markdown.render("a\nb", 30, { keep_breaks = true })), { "a", "b" }, "typed break")
t.equal(text(markdown.render("****\n**\n`\n[", 30)), { "────────────"  .. ("─"):rep(18), "** ` [" }, "stray marks")

-- Hostile input must not hang or raise
local start = vim.uv.hrtime()
for _, piece in ipairs({ "[", "*a ", "`a", "> ", "- ", "|", "_a_", "\\", "(" }) do
  markdown.render(piece:rep(20000), 80)
  markdown.render((piece:rep(50) .. "\n"):rep(400), 80)
end
local seconds = (vim.uv.hrtime() - start) / 1e9
t.check(seconds < 5, "hostile input took " .. seconds .. "s")
for name, run in pairs({
  ["cleaning spaces"] = function() draw.line((" "):rep(200000)) end,
  ["folding ASCII"] = function() draw.fold({ { ("x"):rep(200000) } }, 100) end,
  ["folding wide text"] = function() draw.fold({ { ("日"):rep(100000) } }, 100) end,
  ["one long word"] = function() markdown.render(("x"):rep(200000), 100) end,
  ["many short lines"] = function() markdown.render(("ab\n"):rep(20000), 100) end,
  ["a heading of spaces"] = function() markdown.render("# x" .. (" "):rep(100000) .. "#", 100) end,
}) do
  start = vim.uv.hrtime()
  run()
  local ms = (vim.uv.hrtime() - start) / 1e6
  t.check(ms < 200, ("%s took %.0f ms"):format(name, ms))
end
t.equal(text(draw.fold({ { "日a" }, { "本b" } }, 3)), { "日a", "本b" }, "fold wide text across segments")

-- Patches
t.equal(markdown.patch_lines(mock.patch), { "@@ -1,3 +1,3 @@", " local M = {}", "--- a removed comment that looks like a header",
  "+-- a new comment", " return M", "@@ -0,0 +1 @@", "+Hello" }, "a patch without its headers")
t.equal(markdown.patch_lines("diff --git a/x.png b/x.png\nindex 1..2\nBinary files differ\n"), { "Binary files differ" }, "binary files")
t.equal(markdown.patch_lines("-old\n+new"), { "-old", "+new" }, "a patch without hunks")
t.finish()
