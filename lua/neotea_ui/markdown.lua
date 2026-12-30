-- Markdown to rows. Handles what agents write, not the whole CommonMark spec.
local draw = require("neotea_ui.draw")
local M = {}

---------------------------------------------------------------- inline
local inline

local function code_span(s, i)
  local ticks = s:match("^`+", i)
  local from = i + #ticks
  local at = from
  while true do
    local a, b = s:find("`+", at)
    if not a then return end
    if b - a + 1 == #ticks then
      local text = s:sub(from, a - 1)
      if text:find("%S") then text = vim.trim(text) end
      return { { " " .. text .. " ", "NeoteaCode", whole = true } }, b + 1
    end
    at = b + 1
  end
end

local function emphasis(s, i, base)
  local c = s:sub(i, i)
  local mark = s:sub(i, i + 1) == c .. c and c .. c or c
  if mark == "~" or not s:sub(i + #mark, i + #mark):find("%S") then return end
  -- snake_case is not emphasis.
  if c == "_" and s:sub(i - 1, i - 1):find("[%w_]") and i > 1 then return end
  local at = i + #mark
  while true do
    local a, b = s:find(mark, at, true)
    if not a then return end
    while #mark == 2 and s:sub(b + 1, b + 1) == c do a, b = a + 1, b + 1 end
    local doubled = #mark == 1 and s:sub(b + 1, b + 1) == c
    if a > i + #mark and not doubled and s:sub(a - 1, a - 1):find("%S")
      and not (c == "_" and s:sub(b + 1, b + 1):find("[%w_]")) then
      local hl = c == "~" and "NeoteaStrike" or #mark == 2 and "NeoteaBold" or base == "NeoteaText" and "NeoteaItalic" or base
      return inline(s:sub(i + #mark, a - 1), hl), b + 1
    end
    at = b + (doubled and 2 or 1)
  end
end

local function linked(segs, url)
  url = url:match("^https?://%S+$")
  for _, seg in ipairs(segs) do seg.url = url end
  return segs
end

local function link(s, i)
  local label, target = s:match("^(%b[])(%b())", i)
  if not label then return end
  local url = vim.trim(target:sub(2, -2)):gsub('%s+".*"$', ""):gsub("^<(.*)>$", "%1")
  local text = label:sub(2, -2)
  return linked(inline(text ~= "" and text or url, "NeoteaLink"), url), i + #label + #target
end

local function bare_url(s, i)
  if i > 1 and s:sub(i - 1, i - 1):find("%w") then return end
  local url = s:match("^https?://[^%s<>\"`]+", i)
  if not url then return end
  url = url:gsub("[%.,;:!%?%*_'%]]+$", "")
  if not url:find("(", 1, true) then url = url:gsub("%).*$", "") end
  return linked({ { url, "NeoteaLink" } }, url), i + #url
end

local spans = {
  ["`"] = code_span, ["*"] = emphasis, ["_"] = emphasis, ["~"] = emphasis, ["["] = link, h = bare_url,
  ["!"] = function(s, i) if s:sub(i + 1, i + 1) == "[" then return link(s, i + 1) end end,
  ["<"] = function(s, i)
    local url = s:match("^<(https?://[^%s<>]+)>", i)
    if url then return linked({ { url, "NeoteaLink" } }, url), i + #url + 2 end
  end,
  ["\\"] = function(s, i, base)
    local c = s:match("^\\(%p)", i)
    if c then return { { c, base } }, i + 2 end
  end,
}

function inline(s, base)
  -- Unclosed marks make the search quadratic, so very long paragraphs stay plain.
  if #s > 8000 then return { { s, base } } end
  local out, from, at = {}, 1, 1
  while true do
    local i = s:find("[`%*_~%[h!<\\]", at)
    if not i then break end
    local segs, after = spans[s:sub(i, i)](s, i, base)
    if segs then
      if i > from then out[#out + 1] = { s:sub(from, i - 1), base } end
      vim.list_extend(out, segs)
      from, at = after, after
    else
      -- Skip the whole run, so "**" is not retried as "*".
      at = #s:match("^" .. vim.pesc(s:sub(i, i)) .. "+", i) + i
    end
  end
  if from <= #s then out[#out + 1] = { s:sub(from), base } end
  return out
end

---------------------------------------------------------------- code
local syntax = {
  keyword = "Keyword", conditional = "Keyword", ["repeat"] = "Keyword", string = "String", character = "String",
  comment = "Comment", ["function"] = "Function", constructor = "Type", number = "Constant", boolean = "Constant",
  constant = "Constant", type = "Type", tag = "Keyword", attribute = "Type", property = "Text", variable = "Text",
}

-- Segments per line, coloured by Tree-sitter when a parser for `lang` is installed.
local function highlight(lines, lang)
  local plain = vim.tbl_map(function(l) return { { l, "NeoteaText" } } end, lines)
  local code = table.concat(lines, "\n")
  if not lang:find("^[%w_%-]+$") or #code > 20000 then return plain end
  lang = vim.treesitter.language.get_lang(lang) or lang
  local ok, hls = pcall(function()
    if not vim.treesitter.language.add(lang) then return end
    local query = vim.treesitter.query.get(lang, "highlights")
    if not query then return end
    local root = vim.treesitter.get_string_parser(code, lang):parse()[1]:root()
    local hls = {}
    for id, node in query:iter_captures(root, code) do
      local group = syntax[query.captures[id]:match("^[^%.]+")]
      local r1, c1, r2, c2 = node:range()
      for r = r1, group and math.min(r2, #lines - 1) or -1 do
        hls[r + 1] = hls[r + 1] or {}
        for c = r == r1 and c1 or 0, (r == r2 and c2 or #lines[r + 1]) - 1 do hls[r + 1][c + 1] = "Neotea" .. group end
      end
    end
    return hls
  end)
  if not ok or not hls then return plain end
  for i, line in ipairs(lines) do
    local segs, from = {}, 1
    local hl = hls[i] or {}
    for c = 2, #line + 1 do
      if c > #line or hl[c] ~= hl[c - 1] then
        segs[#segs + 1], from = { line:sub(from, c - 1), hl[c - 1] or "NeoteaText" }, c
      end
    end
    plain[i] = segs
  end
  return plain
end

-- The lines of a patch, without its file headers. Hunk sizes come from the @@ lines, because a removed
-- "-- comment" looks just like a header.
function M.patch_lines(patch)
  local out, old, new, header = {}, 0, 0, false
  for _, line in ipairs(vim.split(draw.clean(patch):gsub("\n$", ""), "\n", { plain = true })) do
    local sign, show = line:sub(1, 1), true
    if old > 0 or new > 0 then
      if sign ~= "+" and sign ~= "\\" then old = old - 1 end
      if sign ~= "-" and sign ~= "\\" then new = new - 1 end
    elseif sign == "@" then
      old, new = line:match("^@@ %-%d+,?(%d*) %+%d+,?(%d*)")
      old, new, header = tonumber(old) or 1, tonumber(new) or 1, false
    elseif line:find("^diff ") then
      header, show = true, false
    else
      show = line ~= "" and not line:find("^%-%-%- ") and not line:find("^%+%+%+ ") and (not header or line:find("^Binary") ~= nil)
    end
    if show then out[#out + 1] = line end
  end
  return out
end

function M.diff_line(line, width)
  local sign = line:sub(1, 1)
  local hl = sign == "+" and "NeoteaGreen" or sign == "-" and "NeoteaRed" or sign == "@" and "NeoteaDim" or "NeoteaText"
  local rows = draw.fold({ { line, hl } }, width)
  for _, row in ipairs(rows) do row.bg = sign == "+" and "NeoteaAddBg" or sign == "-" and "NeoteaDelBg" or nil end
  return rows
end

function M.code(lines, lang, width)
  local rows = {}
  if lang ~= "" then rows[1] = { { lang, "NeoteaDim" } } end
  if lang == "diff" or lang == "patch" then
    for _, l in ipairs(lines) do vim.list_extend(rows, M.diff_line(l, width - 4)) end
  else
    for _, segs in ipairs(highlight(lines, lang)) do vim.list_extend(rows, draw.fold(segs, width - 4)) end
  end
  return draw.box(rows, width, "Block")
end

---------------------------------------------------------------- tables
local function cells(line)
  line = vim.trim(line):gsub("\\|", "\1"):gsub("^|", ""):gsub("|$", "")
  return vim.tbl_map(function(c) return (vim.trim(c):gsub("\1", "|")) end, vim.split(line, "|", { plain = true }))
end

local function table_rows(lines, width, base)
  local grid, widths = {}, {}
  local columns = #cells(lines[1])
  for i, line in ipairs(lines) do
    if i ~= 2 then
      local row = cells(line)
      for c = 1, columns do
        row[c] = inline(row[c] or "", i == 1 and "NeoteaBold" or base)
        widths[c] = math.max(widths[c] or 1, draw.segs_width(row[c]))
      end
      grid[#grid + 1] = row
    end
  end
  local room = width - 3 * (columns - 1)
  if room < 4 * columns then return end
  local total = 0
  for _, w in ipairs(widths) do total = total + w end
  while total > room do
    local widest = 1
    for c, w in ipairs(widths) do if w > widths[widest] then widest = c end end
    widths[widest], total = widths[widest] - 1, total - 1
  end
  local rows = {}
  for i, row in ipairs(grid) do
    local wrapped, height = {}, 1
    for c = 1, columns do
      wrapped[c] = draw.wrap(row[c], widths[c])
      height = math.max(height, #wrapped[c])
    end
    for h = 1, height do
      local out = {}
      for c = 1, columns do
        if c > 1 then out[#out + 1] = { " │ ", "NeoteaLine" } end
        vim.list_extend(out, draw.spread(widths[c], wrapped[c][h] or {}))
      end
      rows[#rows + 1] = out
    end
    if i == 1 then
      local rule = vim.tbl_map(function(w) return ("─"):rep(w) end, widths)
      rows[#rows + 1] = { { table.concat(rule, "─┼─"), "NeoteaLine" } }
    end
  end
  return rows
end

---------------------------------------------------------------- blocks
local function marker(line)
  local indent, mark, gap, rest = line:match("^(%s*)([-*+])(%s+)(.*)$")
  if not indent then
    indent, mark, gap, rest = line:match("^(%s*)(%d%d?%d?%d?[.)])(%s+)(.*)$")
  end
  if indent then return #indent, mark, #indent + #mark + #gap, rest end
end

local function fence(line)
  local indent, mark, info = line:match("^(%s*)(```+)([^`]*)$")
  if not indent then indent, mark, info = line:match("^(%s*)(~~~+)(.*)$") end
  if indent then return #indent, mark, info:match("^%s*([^%s{,:]*)") end
end

local function is_rule(line)
  local s = line:gsub("%s", "")
  return #s >= 3 and (s:find("^%-+$") or s:find("^%*+$") or s:find("^_+$")) ~= nil
end

local function dedent(line, n) return line:sub(math.min(n, #line:match("^%s*")) + 1) end

local function blocks(lines, width, base, keep_breaks, depth)
  local rows, para = {}, {}
  local function add(more) vim.list_extend(rows, more) end
  local function gap() if #rows > 0 and #rows[#rows] > 0 then rows[#rows + 1] = {} end end
  local function flush()
    local parts = {}
    for i, line in ipairs(para) do
      local hard = keep_breaks or line:find("  $") or line:find("\\$")
      parts[#parts + 1] = keep_breaks and line or vim.trim((line:gsub("\\$", "")))
      if hard or i == #para then
        add(draw.wrap(inline(table.concat(parts, " "), base), width))
        parts = {}
      end
    end
    para = {}
  end
  local i = 1
  while i <= #lines do
    local line = lines[i]
    local indent, mark, lang = fence(line)
    local item_indent, bullet, content, rest = marker(line)
    if depth > 6 then
      para[#para + 1] = line
    elseif indent then
      flush()
      local code = {}
      i = i + 1
      while i <= #lines and not lines[i]:find("^%s*" .. mark .. mark:sub(1, 1) .. "*%s*$") do
        code[#code + 1] = dedent(lines[i], indent)
        i = i + 1
      end
      add(M.code(code, lang, width))
    elseif not line:find("%S") then
      flush()
      gap()
    elseif line:find("^#+%s") and #line:match("^#+") <= 6 then
      flush()
      gap()
      local title = vim.trim(line:match("^#+(.*)$"))
      add(draw.wrap(inline(vim.trim(title:match("^(.*%s)#+$") or title), "NeoteaHeading"), width))
    elseif is_rule(line) then
      flush()
      add({ { { ("─"):rep(width), "NeoteaLine" } } })
    elseif line:find("^%s*>") then
      flush()
      local quote = {}
      while lines[i] and lines[i]:find("^%s*>") do
        quote[#quote + 1] = lines[i]:match("^%s*>%s?(.*)$")
        i = i + 1
      end
      i = i - 1
      add(draw.inset(blocks(quote, width - 2, "NeoteaMuted", keep_breaks, depth + 1), { "│ ", "NeoteaDim" }))
    elseif bullet and (#para == 0 or not bullet:find("%d") or bullet:find("^1%D")) then
      flush()
      local item = { rest }
      while lines[i + 1] do
        local after = lines[i + 1]
        local blank = not after:find("%S")
        local probe = blank and lines[i + 2] or after
        if #probe:match("^%s*") <= item_indent and (blank or item[#item] == "" or marker(after) or fence(after)
          or is_rule(after) or after:find("^#+%s") or after:find("^>")) then break end
        item[#item + 1] = blank and "" or dedent(after, content)
        i = i + 1
      end
      item[1] = item[1]:gsub("^%[ %] ", "☐ "):gsub("^%[[xX]%] ", "☑ ")
      local sign = bullet:find("%d") and "  " .. bullet .. " " or depth % 2 == 0 and "  • " or "  ◦ "
      if width < 24 then sign = vim.trim(sign) .. " " end
      local size = draw.width(sign)
      local body = blocks(item, width - size, base, keep_breaks, depth + 1)
      if #body == 0 then body = { {} } end
      add(draw.inset(body, { sign, "NeoteaMuted" }, { (" "):rep(size) }))
    elseif line:find("|", 1, true) and lines[i + 1] and lines[i + 1]:find("^[%s|:%-]+$")
      and lines[i + 1]:find("%-") and lines[i + 1]:find("|", 1, true) then
      flush()
      local grid = {}
      while lines[i] and lines[i]:find("|", 1, true) do
        grid[#grid + 1] = lines[i]
        i = i + 1
      end
      i = i - 1
      local drawn = table_rows(grid, width, base)
      if drawn then add(drawn) else for _, l in ipairs(grid) do add(draw.wrap({ { l, base } }, width)) end end
    else
      para[#para + 1] = line
    end
    i = i + 1
  end
  flush()
  while #rows > 0 and #rows[#rows] == 0 do rows[#rows] = nil end
  return rows
end

-- opts: hl = base highlight, keep_breaks = keep single line breaks (for what a person typed).
function M.render(text, width, opts)
  opts = opts or {}
  local lines = vim.split(draw.clean(text), "\n", { plain = true })
  local rows = blocks(lines, width, opts.hl or "NeoteaText", opts.keep_breaks, 0)
  for i, row in ipairs(rows) do rows[i] = draw.clip_segs(row, width) end -- deep nesting in a tiny window
  return rows
end

return M
