-- Files to attach. They are local to this Neovim, and the T3 server may be another machine. This reads them in
-- chunks, never whole but for a picture to show, and applies T3's limits (packages/contracts/src/chatAttachment.ts, 0.1.18). No sockets.
local uv = vim.uv
local M = {}
local MiB = 1024 * 1024
local CHUNK = MiB

M.max = { count = 100, image = 10 * MiB, images = 80 * MiB, file = 50 * MiB, direct = 2048 * MiB }
-- What T3 sends for a message that has attachments and no text.
M.only = "[User attached one or more files without additional text. Respond using the conversation context and the attached files.]"
M.no_files = "This server does not accept file attachments right now. Remove the files to send."
M.no_tool = "No clipboard tool found. Install wl-paste (wl-clipboard) or xclip to attach an image from the clipboard."

local function megabytes(bytes) return ("%d MB"):format(bytes / MiB) end

-- T3's fileAttachmentTooLargeMessage.
local function too_large(name, limit)
  local size = limit >= MiB and limit % MiB == 0 and megabytes(limit)
    or limit >= 1024 and limit % 1024 == 0 and ("%d KB"):format(limit / 1024)
    or limit .. (limit == 1 and " byte" or " bytes")
  return ("'%s' exceeds the %s attachment limit."):format(name, size)
end

-- The images the server takes, by their first bytes. The rest go up as plain files.
local function image_type(head)
  if head:sub(1, 8) == "\137PNG\r\n\26\n" then return "image/png" end
  if head:sub(1, 3) == "\255\216\255" then return "image/jpeg" end
  if head:sub(1, 4) == "GIF8" then return "image/gif" end
  if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" then return "image/webp" end
end

local file_types = {
  txt = "text/plain", md = "text/markdown", json = "application/json", csv = "text/csv", pdf = "application/pdf",
  html = "text/html", xml = "application/xml", yaml = "application/yaml", yml = "application/yaml", log = "text/plain",
  zip = "application/zip", svg = "image/svg+xml",
}

local function read_head(path)
  local fd = uv.fs_open(path, "r", 420)
  if not fd then return nil end
  local head = uv.fs_read(fd, 16, 0)
  uv.fs_close(fd)
  return head
end

-- A file ready to attach, or an error to show. `limit` is the biggest plain file the machine takes, or nil for none.
-- The path is normalized, and ~ is the home directory.
function M.inspect(path, limit)
  path = vim.fn.fnamemodify(vim.fs.normalize(path, { expand_env = false }), ":p"):gsub("(.)/+$", "%1")
  local name = vim.fs.basename(path)
  local stat = uv.fs_stat(path)
  if not stat then return nil, ("'%s' does not exist."):format(name) end
  if stat.type ~= "file" then return nil, ("'%s' is not a file."):format(name) end
  if stat.size == 0 then return nil, ("'%s' is empty."):format(name) end
  if #name > 255 then return nil, ("'%s…' has a name longer than 255 characters."):format(name:sub(1, 20)) end
  local head = read_head(path)
  if not head then return nil, ("Cannot read '%s'."):format(name) end
  local mime = image_type(head)
  local file = { path = path, name = name, size = stat.size, mtime = stat.mtime, kind = mime and "image" or "file" }
  if mime then
    if stat.size > M.max.image then return nil, too_large(name, M.max.image) end
    file.mime = mime
  else
    if not limit then return nil, M.no_files end
    if stat.size > limit then return nil, too_large(name, limit) end
    file.mime = file_types[(name:match("%.(%w+)$") or ""):lower()] or "application/octet-stream"
  end
  return file
end

-- T3's getProviderAttachmentLimitError for the files already held and one more (or none).
function M.check(held, more)
  local list = more and vim.list_extend({ more }, held) or held
  if #list > M.max.count then
    return ("You can attach up to %d files per message or question response."):format(M.max.count)
  end
  local images = 0
  for _, file in ipairs(list) do images = images + (file.kind == "image" and file.size or 0) end
  if images > M.max.images then
    return "Images can total up to 80 MiB per message or question response. Use smaller images or send fewer at once."
  end
end

---------------------------------------------------------------- reading
-- Pieces of a file for http. `next(cb)` calls cb(err, data) on the main loop, and cb() at the end.
local function reader(path)
  local fd, offset, closed = nil, 0, false
  local r = {}
  -- Closing ends it. A read or open still under way does nothing when it comes back, and gives its handle up.
  function r.close()
    closed = true
    if fd then uv.fs_close(fd) fd = nil end
  end
  function r.next(cb)
    local function read()
      uv.fs_read(fd, CHUNK, offset, vim.schedule_wrap(function(err, data)
        if closed then return end
        if err then r.close() return cb("Cannot read the file") end
        if #data == 0 then r.close() return cb() end
        offset = offset + #data
        cb(nil, data)
      end))
    end
    if fd then return read() end
    uv.fs_open(path, "r", 420, vim.schedule_wrap(function(err, opened)
      if closed then
        if not err then uv.fs_close(opened) end
        return
      end
      if err then return cb("Cannot read the file") end
      fd = opened
      read()
    end))
  end
  return r
end

-- The hash is of the hashes of the chunks, so that no more than a chunk is held. The chunk is encoded first, since
-- sha256() stops at a NUL.
local function chunk_hash(data) return vim.fn.sha256(vim.base64.encode(data)) end
local function total(hashes) return vim.fn.sha256(table.concat(hashes)) end

-- Read the file and note its hash. `cb(err, hash)`. Returns a function that stops it, after which `cb` is not called.
-- It stops by itself at more than the size that was noted.
function M.hash(file, cb)
  local r, hashes, size = reader(file.path), {}, 0
  local function step(err, data)
    if err then return cb(err) end
    if data then
      size = size + #data
      if size > file.size then
        r.close()
        return cb("The file changed while it was read")
      end
      hashes[#hashes + 1] = chunk_hash(data)
      return r.next(step)
    end
    if size ~= file.size then return cb("The file changed while it was read") end
    cb(nil, total(hashes))
  end
  r.next(step)
  return r.close
end

-- The body for http. At the end it fails if what went out is not what was read when the file was attached.
function M.source(file)
  local r, hashes, size = reader(file.path), {}, 0
  return {
    size = file.size, type = file.mime, close = r.close,
    next = function(cb)
      r.next(function(err, data)
        if err then return cb(err) end
        local function changed()
          r.close()
          cb("The file changed while it was sent")
        end
        if data then
          size = size + #data
          hashes[#hashes + 1] = chunk_hash(data)
          -- T3 answers as soon as the last byte is in, so the last piece is held back until the whole is known to be right.
          if size > file.size or (size == file.size and total(hashes) ~= file.hash) then return changed() end
          return cb(nil, data)
        end
        if size ~= file.size or total(hashes) ~= file.hash then return changed() end
        cb()
      end)
    end,
  }
end

-- The whole of an image, which is never large. `cb(err, bytes)`.
function M.read_image(path, cb)
  local r, pieces, size = reader(path), {}, 0
  local function step(err, data)
    if err then return cb(err) end
    if not data then return cb(nil, table.concat(pieces)) end
    pieces[#pieces + 1], size = data, size + #data
    if size > M.max.image then
      r.close()
      return cb("The image is too large")
    end
    r.next(step)
  end
  r.next(step)
end

-- Put an image in a temporary file, named for what its bytes are. Returns err, path. Neovim deletes it when it quits.
function M.save_image(bytes)
  local kind = (image_type(bytes) or ""):match("^image/(.+)")
  if not kind then return "not an image neotea can show" end
  local path = vim.fn.tempname() .. "." .. kind
  local fd = uv.fs_open(path, "wx", 384)
  if not fd then return "cannot write a temporary file" end
  uv.fs_write(fd, bytes, 0)
  uv.fs_close(fd)
  return nil, path
end

-- An image as PNG, the one format terminals take. `cb(err, png)`. The format is named to ImageMagick and never guessed
-- by it: the bytes can be the server's, and it reads some formats that run commands. It also makes photos smaller, to no
-- less than twice what the interface shows.
function M.png(bytes, cb)
  local kind = (image_type(bytes) or ""):match("^image/(.+)")
  if not kind then return cb("not an image neotea can show") end
  if kind == "png" then return cb(nil, bytes) end
  local magick = vim.fn.executable("magick") == 1 and "magick" or vim.fn.executable("convert") == 1 and "convert"
  local argv, input, output = { magick, kind .. ":-[0]", "-thumbnail", "1200x1120>", "png:-" }, nil, nil
  if not magick then
    if vim.fn.executable("sips") ~= 1 then return cb("install ImageMagick to show " .. kind:upper() .. " images") end
    local err
    err, input = M.save_image(bytes)
    if err then return cb(err) end
    output = input .. ".png"
    argv = { "sips", "-s", "format", "png", input, "--out", output }
  end
  local ok = pcall(vim.system, argv, { stdin = magick and bytes or nil, timeout = 10000 }, vim.schedule_wrap(function(result)
    local png = result.stdout or ""
    if output then
      local file = io.open(output, "rb")
      png = file and file:read("*a") or ""
      if file then file:close() end
      uv.fs_unlink(input)
      uv.fs_unlink(output)
    end
    if result.code ~= 0 or image_type(png) ~= "image/png" then return cb("could not convert it") end
    cb(nil, png)
  end))
  if not ok then cb("could not convert it") end
end

-- Whether the file is no longer what was attached. `cb(changed)`. Looks at size and time first, and only reads
-- the file again when those differ.
function M.changed(file, cb)
  local stat = uv.fs_stat(file.path)
  if not stat or stat.type ~= "file" then return cb(true) end
  if stat.size == file.size and stat.mtime.sec == file.mtime.sec and stat.mtime.nsec == file.mtime.nsec then
    return cb(false)
  end
  if stat.size ~= file.size then return cb(true) end
  M.hash(file, function(err, hash) cb(err ~= nil or hash ~= file.hash) end)
end

---------------------------------------------------------------- the clipboard
local tools = {
  { "wl-paste", "--type", "image/png" },
  { "xclip", "-selection", "clipboard", "-t", "image/png", "-o" },
  { "pngpaste", "-" },
  -- Every Mac has this one. It cannot print the bytes, so it writes them to the path it is given.
  { "osascript", "-e", "on run argv", "-e", "set png_data to (the clipboard as «class PNGf»)",
    "-e", "set fp to open for access POSIX file (item 1 of argv) with write permission",
    "-e", "write png_data to fp", "-e", "close access fp", "-e", "end run", to_path = true },
}

-- Put the image on the clipboard in a file of ours, which goes when it is no longer needed. `cb(err, path)`.
-- The first tool that is installed is used. The command is a list, never a shell line.
function M.clipboard(cb)
  local argv
  for _, tool in ipairs(tools) do
    if not argv and vim.fn.executable(tool[1]) == 1 then argv = tool end
  end
  if not argv then return cb(M.no_tool) end
  local dir = vim.fn.stdpath("state") .. "/neotea/clipboard"
  vim.fn.mkdir(dir, "p", 448)
  for name, kind in vim.fs.dir(dir) do
    local path = dir .. "/" .. name
    local stat = kind == "file" and uv.fs_stat(path)
    if stat and os.time() - stat.mtime.sec > 86400 then uv.fs_unlink(path) end
  end
  local path = ("%s/clipboard-%s-%s.png"):format(dir, os.date("%Y%m%d-%H%M%S"), vim.text.hexencode(uv.random(3)))
  local fd = uv.fs_open(path, "w", 384)
  if not fd then return cb("Cannot save the clipboard image") end
  if argv.to_path then argv = vim.list_extend(vim.list_slice(argv), { path }) end
  local size, big, job = 0, false, nil
  local ok, started = pcall(vim.system, argv, { timeout = 10000, stdout = function(_, data)
    if not data or big then return end
    size = size + #data
    if size > M.max.image then
      big = true
      return job:kill(15)
    end
    uv.fs_write(fd, data, -1)
  end }, vim.schedule_wrap(function(result)
    local written = uv.fs_fstat(fd).size
    uv.fs_close(fd)
    local function fail(message)
      uv.fs_unlink(path)
      cb(message)
    end
    if big or written > M.max.image then return fail("The clipboard image exceeds the " .. megabytes(M.max.image) .. " attachment limit.") end
    if result.code ~= 0 or written == 0 then return fail("The clipboard has no image (using " .. argv[1] .. ")") end
    cb(nil, path)
  end))
  if not ok then
    uv.fs_close(fd)
    uv.fs_unlink(path)
    return cb("Cannot run " .. argv[1])
  end
  job = started
end

return M
