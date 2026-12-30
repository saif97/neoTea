-- With one machine, the screen is what it was before there could be several. The recording in
-- tests/fixtures/ui_single_machine.txt was made with the code of that time: text and highlight of every row of the
-- thread list, the title bar, the message box and the card. The Working fold came later. GOLDEN=write records it anew.
local t = dofile("tests/ui_helper.lua")
local path = "tests/fixtures/ui_single_machine.txt"

local DUMP = [[
  local out = {}
  local function dump(name, buf)
    out[#out + 1] = "== " .. name
    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if not (name == "card" and (line:find("CPU") or line:find("Memory") or line:find("Disk"))) then
        local marks = {}
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, { i - 1, 0 }, { i - 1, -1 }, { details = true })) do
          if m[4].hl_group then marks[#marks + 1] = ("%d-%d:%s"):format(m[3], m[4].end_col, m[4].hl_group) end
        end
        table.sort(marks)
        out[#out + 1] = line:gsub("%d+:%d+ [AP]M", "TIME") .. "  |" .. table.concat(marks, " ")
      end
    end
  end
  dump("sidebar", ui.state.buf.sidebar)
  out[#out + 1] = "== title " .. vim.wo[ui.state.win.conversation].winbar:gsub("%d+:%d+ [AP]M", "TIME")
  dump("composer", ui.state.buf.composer)
  dump("card", ui.state.buf.card)
  return out
]]

local n = t.start(160, 45)
local all = {}
local function record(what)
  n:settle(200)
  all[#all + 1] = "#### " .. what
  vim.list_extend(all, n:lua(DUMP))
end
n:open("t1")
record("the first thread")
n:lua("ui.show('t3')")
n:settle(550)
record("a thread that needs you, on another host")
n:lua("api.set_connection('offline', 'Version 9 is not supported')")
record("offline")
n:lua("api.set_connection('connecting')")
record("connecting")
n:stop()

if vim.env.GOLDEN == "write" then
  vim.fn.writefile(all, path)
  print("recorded " .. #all .. " rows")
  return
end
local want = vim.fn.readfile(path)
for i = 1, math.max(#all, #want) do
  if all[i] ~= want[i] then
    t.check(false, ("the single-machine screen changed at row %d:\n  now:  %s\n  was:  %s"):format(i, all[i], want[i]))
    break
  end
end
t.finish()
