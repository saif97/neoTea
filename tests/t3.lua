-- Cases adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
local failures, total = {}, 0
local function check(name, got, expected)
  total = total + 1
  if not vim.deep_equal(got, expected) then
    table.insert(failures, ("%s\nexpected %s, got %s"):format(name, vim.inspect(expected), vim.inspect(got)))
  end
end
local function finish()
  print(("T3: %d cases, %d failed"):format(total, #failures))
  assert(#failures == 0, table.concat(failures, "\n"))
end
return check, finish
