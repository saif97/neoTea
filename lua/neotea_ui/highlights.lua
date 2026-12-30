-- The highlight groups and their default colours.
local M = {}

local bg = "#050505"
M.defaults = {
  Normal = { fg = "#d6d6d6", bg = bg }, EndOfBuffer = { fg = bg, bg = bg }, Separator = { fg = "#1f1f1f", bg = bg },
  Visual = { bg = "#264f78" }, Border = { fg = "#3a3a3a", bg = bg },
  Bright = { fg = "#fafafa" }, Bold = { fg = "#fafafa", bold = true }, Italic = { fg = "#d6d6d6", italic = true },
  Strike = { fg = "#8b8b8b", strikethrough = true }, Text = { fg = "#d6d6d6" }, Muted = { fg = "#8b8b8b" },
  Dim = { fg = "#5a5a5a" }, Line = { fg = "#2b2b2b" }, Heading = { fg = "#fafafa", bold = true },
  Link = { fg = "#60a5fa", underline = true }, Code = { fg = "#ededed", bg = "#1e1e1e" },
  Green = { fg = "#10b981" }, Red = { fg = "#f87171" }, Amber = { fg = "#f59e0b" }, Blue = { fg = "#60a5fa" },
  Escape = { fg = "#f59e0b", underline = true },
  Claude = { fg = "#d97757" },
  -- Fills. Each gets an Edge group in the same colour for its half-block border.
  SelectedBg = { bg = "#1f2121" }, HoverBg = { bg = "#131414" }, UserBg = { bg = "#1a1a1a" },
  BlockBg = { bg = "#101010" }, ErrorBg = { bg = "#1f1011" },
  AddBg = { bg = "#0b2119" }, DelBg = { bg = "#2a1214" },
  Send = { fg = "#0a0a0a", bg = "#e5e5e5", bold = true }, Stop = { fg = "#ffffff", bg = "#b91c1c", bold = true },
  Yes = { fg = "#04130d", bg = "#10b981", bold = true }, No = { fg = "#e5e5e5", bg = "#333333" },
  -- The completion menu.
  Menu = { fg = "#d6d6d6", bg = "#1a1a1a" }, MenuSel = { fg = "#fafafa", bg = "#333333", bold = true },
  MenuExtra = { fg = "#8b8b8b", bg = "#1a1a1a" }, MenuExtraSel = { fg = "#d6d6d6", bg = "#333333" },
  MenuThumb = { bg = "#5a5a5a" },
  -- Fenced code.
  Keyword = { fg = "#c4a7e7" }, String = { fg = "#8fd6a8" }, Comment = { fg = "#6b6b6b", italic = true },
  Function = { fg = "#82b1ff" }, Constant = { fg = "#f0b27a" }, Type = { fg = "#7dd3c8" },
  -- Project badges.
  Badge1 = { fg = "#ffffff", bg = "#0891b2", bold = true }, Badge2 = { fg = "#ffffff", bg = "#7c3aed", bold = true },
  Badge3 = { fg = "#2dd4bf", bg = "#0c2a30", bold = true }, Badge4 = { fg = "#22c55e", bg = "#0a2a18", bold = true },
  Badge5 = { fg = "#ffffff", bg = "#be185d", bold = true }, Badge6 = { fg = "#fbbf24", bg = "#33230a", bold = true },
}
M.badges = 6

-- Every window uses these instead of the user's own groups.
M.winhighlight = table.concat(vim.tbl_map(function(pair) return pair[1] .. ":Neotea" .. pair[2] end, {
  { "Normal", "Normal" }, { "NormalNC", "Normal" }, { "NormalFloat", "Normal" }, { "EndOfBuffer", "EndOfBuffer" },
  { "WinSeparator", "Separator" }, { "FloatBorder", "Border" }, { "Visual", "Visual" },
  { "WinBar", "Normal" }, { "WinBarNC", "Normal" }, { "StatusLine", "EndOfBuffer" }, { "StatusLineNC", "EndOfBuffer" },
  { "Pmenu", "Menu" }, { "PmenuSel", "MenuSel" }, { "PmenuExtra", "MenuExtra" }, { "PmenuExtraSel", "MenuExtraSel" },
  { "PmenuSbar", "Menu" }, { "PmenuThumb", "MenuThumb" },
}), ",")

-- User specs are keyed by full group name ("NeoteaMuted") and merged over the default. Returns the names
-- that are not neotea's: those would change the user's own colours.
function M.apply(user)
  local groups, foreign = {}, {}
  for name, spec in pairs(M.defaults) do groups["Neotea" .. name] = spec end
  for name, spec in pairs(user) do
    if name:find("^Neotea") then
      groups[name] = spec.link and spec or vim.tbl_extend("force", groups[name] or {}, spec)
    else
      foreign[#foreign + 1] = name
    end
  end
  for name, spec in pairs(vim.deepcopy(groups)) do
    local edge = name:gsub("Bg$", "Edge")
    if edge ~= name and spec.bg and not groups[edge] then groups[edge] = { fg = spec.bg } end
  end
  for name, spec in pairs(groups) do vim.api.nvim_set_hl(0, name, spec) end
  return foreign
end

return M
