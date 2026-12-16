local fs <const> = zwei.fs
local path <const> = zwei.path
local M = { max = 1024 * 1024, sample = 16384 }

function M.folder()
  local dir = zwei.str.trim(zwei.opt.notes.directory)
  if dir == "" then return path.join(zwei.paths.data, "notes") end
  dir = path.expand(dir)
  if dir:sub(1, 1) ~= "/" then zwei.fail("Set Quick Notes Folder to an absolute path") end
  return path.join(dir):gsub("(.)/+$", "%1")
end

function M.title(text)
  local line = (text or ""):match("^%s*([^\r\n]+)") or ""
  return zwei.str.oneline(line:gsub("^#+%s+", ""), 65)
end

local function filename(title)
  local name = zwei.str.trim(title:gsub("[%z\1-\31/:%\\]", "-")):gsub("^%.+", "")
  if #name > 200 then name = name:sub(1, utf8.offset(name, 0, 201) - 1) end
  name = name:gsub("[.%s]+$", "")
  if name == "" then name = "Untitled" end
  return name
end

function M.target(dir, title, ext) return path.join(dir, filename(title) .. "." .. (ext or "md")) end

function M.stat(p)
  local s = fs.stat(p)
  return s and not (s.dir or s.link or s.file == false) and s or nil
end

function M.read(p, max)
  if not M.stat(p) then return nil, "This note is no longer a regular file" end
  local data, err = fs.read(p, { max = max + 1 })
  if not data then return nil, err end
  local cropped = #data > max
  if cropped then
    local last = utf8.offset(data, 0, max + 1)
    data = data:sub(1, last - 1)
  end
  if data:find("%z") or not utf8.len(data) then return nil, "This note is not UTF-8 text" end
  return data, nil, cropped
end

function M.full(p)
  local data, err, cropped = M.read(p, M.max)
  if cropped then return nil, "This note exceeds 1 MiB. Open it in your editor." end
  return data, err
end

function M.validate(text)
  if #text > M.max then return nil, "Notes saved in Zwei can be up to 1 MiB" end
  if text:find("%z") or not utf8.len(text) then return nil, "Use UTF-8 text for this note" end
  return true
end

function M.create(dir, title, text)
  local ok, err = M.validate(text)
  if not ok then return nil, err end
  ok, err = fs.mkdir(dir)
  if not ok then return nil, err end
  local tmp
  tmp, err = _zwei_native.fs_temp(dir)
  if not tmp then return nil, err end
  local cleanup <close> = setmetatable({}, { __close = function() fs.rm(tmp) end })
  ok, err = fs.write(tmp, text)
  if not ok then return nil, err end
  for name in fs.names(M.target(dir, title)) do
    local moved, why, occupied = fs.move(tmp, name, { exclusive = true })
    if moved then return name end
    if not occupied then return nil, why end
  end
end

function M.save(p, original, text)
  local ok, err = M.validate(text)
  if not ok then return nil, err end
  if M.full(p) ~= original then return nil, "This note changed on disk. Save a copy to keep your edits.", true end
  if text == original then return true end
  return fs.write(p, text)
end

local function scan(dir, pins)
  local entries, err = fs.list(dir)
  if err then
    if fs.exists(dir) then return nil, err end
    return {}
  end
  local rows = {}
  for _, e in ipairs(entries) do
    local ext = path.ext(e.name)
    ext = ext and ext:lower()
    if not e.dir and (ext == "md" or ext == "markdown") then
      local s = M.stat(e.path)
      if s then rows[#rows + 1] = { path = e.path, title = path.stem(e.name), mtime = s.mtime } end
    end
  end
  table.sort(rows, function(a, b)
    if pins and pins[a.path] ~= pins[b.path] then return pins[a.path] == true end
    if a.mtime ~= b.mtime then return a.mtime > b.mtime end
    return a.path < b.path
  end)
  return rows
end

function M.lower(s)
  if s:find("[\128-\255]") then return zwei.str.case(s, "lower") end
  return s:lower()
end

local function search(notes, a)
  local hits = {}
  for _, e in ipairs(notes) do
    if not a.pinned or a.pins[e.path] then
      local text = M.read(e.path, M.max)
      if text then
        local at = 1
        for _, term in ipairs(a.terms) do
          at = zwei.str._find(text, term)
          if not at then break end
        end
        if at then
          e.excerpt = zwei.str._excerpt(text, at)
          if at >= M.sample then
            local start = utf8.offset(text, 0, at - 1024)
            local stop = utf8.offset(text, 0, math.min(at + 3072, #text + 1))
            e.context = "…" .. text:sub(start, stop - 1) .. (stop <= #text and "…" or "")
          end
          hits[#hits + 1] = e
          if #hits == 120 then break end
        end
      end
    end
  end
  return hits
end

function M.work(a)
  local notes, err = scan(a.dir, a.pins)
  if notes and a.terms then return { notes = search(notes, a) } end
  if notes then
    for i, e in ipairs(notes) do
      e.match = M.lower(e.title)
      if i <= a.limit then
        local part = M.read(e.path, 8192)
        if part then e.content = M.lower(part) end
      end
    end
  end
  return { notes = notes, err = err }
end

return M
