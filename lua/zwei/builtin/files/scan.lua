local fs, path = zwei.fs, zwei.path
local N <const> = _zwei_native
local M = {}

function M.absolute(p)
  if type(p) ~= "string" then return nil end
  p = path.expand(p)
  if p:sub(1, 1) ~= "/" or p:find("%z") then return nil end
  local parts = {}
  for part in p:gmatch("[^/]+") do
    if part == ".." then return nil end
    if part ~= "." then parts[#parts + 1] = part end
  end
  return "/" .. table.concat(parts, "/")
end

local function lower(s)
  if s:find("[\128-\255]") then return zwei.str.case(s, "lower") end
  return s:lower()
end

local function within(p, dir)
  if p == dir or dir == "/" then return true end
  p, dir = lower(p), lower(dir)
  return p == dir or p:sub(1, #dir + 1) == dir .. "/"
end

local function ondisk(dir, root)
  local real, skip = root, select(2, root:gsub("[^/]+", ""))
  for part in dir:gmatch("[^/]+") do
    if skip > 0 then
      skip = skip - 1
    else
      local want, hit = lower(part)
      for _, e in ipairs(fs.list(real, { hidden = true }) or {}) do
        if e.name == part then
          hit = part
          break
        end
        if not hit and lower(e.name) == want then hit = e.name end
      end
      if not hit then return nil end
      real = (real == "/" and "" or real) .. "/" .. hit
    end
  end
  return real
end

local bundles <const> =
  { app = true, bundle = true, framework = true, photoslibrary = true, xcodeproj = true, pkg = true }

local function stat(p, stats)
  if stats[p] == nil then stats[p] = fs.stat(p) or false end
  return stats[p]
end

local function allowed(p, root, rules, folder, stats)
  for _, s in ipairs(rules.skip) do
    if s:sub(1, 1) == "/" and within(p, s) then return false end
  end
  if p == root then return folder and stat(root, stats) end
  local prefix = root == "/" and "" or root
  local limit = rules.depth + (folder and 0 or 1)
  local depth, info, bundle = 0
  for part in p:sub(#prefix + 1):gmatch("[^/]+") do
    depth = depth + 1
    if depth > limit or bundle or (not rules.hidden and part:sub(1, 1) == ".") then return false end
    for _, s in ipairs(rules.skip) do
      if s == part then return false end
    end
    prefix = prefix .. "/" .. part
    info = stat(prefix, stats)
    if not info or info.link then return false end
    bundle = info.dir and bundles[(path.ext(part) or ""):lower()]
  end
  return (not folder or not bundle) and info
end

local function resolve(a)
  local aliases, skip = {}, {}
  for _, s in ipairs(a.skip) do
    if s:sub(1, 1) == "/" then
      local target = N.fs_real(s)
      if target and target ~= s then skip[#skip + 1] = target end
    end
    skip[#skip + 1] = s
  end
  local count = #skip
  for _, r in ipairs(a.roots) do
    local root = M.absolute(r)
    local real = root and N.fs_real(root)
    if real and real ~= root then
      aliases[root] = real
      for i = 1, count do
        local s = skip[i]
        if s:sub(1, 1) == "/" then
          if within(real, s) then
            skip[#skip + 1] = root
          elseif within(s, real) then
            skip[#skip + 1] = path.join(root, s:sub(#real + 1))
          end
        end
      end
    end
  end
  a.skip = skip
  return aliases
end

local function locations(a)
  local roots, dirs, seen, stats = {}, {}, {}, {}
  for _, value in ipairs(a.roots) do
    local root = M.absolute(value)
    if root then
      local dir = root
      if a.within then
        if within(a.within, root) then
          dir = ondisk(a.within, root)
        elseif not within(root, a.within) then
          dir = nil
        end
      end
      local info = dir and allowed(dir, root, a, true, stats)
      if info and info.dir then
        roots[#roots + 1] = root
        if not seen[dir] then
          dirs[#dirs + 1], seen[dir] = dir, true
        end
      end
    end
  end
  return { roots = roots, dirs = dirs }
end

local function hits(a, aliases)
  local seen, entries, stats = {}, {}, {}
  for _, value in ipairs(a.paths) do
    local original = M.absolute(value)
    if original and not seen[original] then
      seen[original] = true
      for _, root in ipairs(a.roots) do
        local p, real = original, aliases[root]
        if real and within(original, real) then p = path.join(root, original:sub(#real + 1)) end
        if
          within(p, root)
          and (not a.within or within(p, a.within))
          and (not a.scope or (lower(path.dir(p)) .. "/"):find(a.scope, 1, true))
        then
          local info = allowed(p, root, a, false, stats)
          if
            info
            and (not a.folders or info.dir)
            and (not a.files or not info.dir)
            and (not a.extensions or not info.dir and a.extensions[(path.ext(p) or ""):lower()])
          then
            if p == original or not seen[p] then
              entries[#entries + 1] = { path = p, name = path.base(p), dir = info.dir }
              seen[p] = true
            end
            break
          end
        end
      end
      if #entries >= a.limit and (not a.text or a.text == "") then break end
    end
  end
  if not a.text or a.text == "" then return table.move(entries, 1, math.min(#entries, a.limit), 1, {}) end
  return zwei.str.rank(a.text, entries, "name", a.limit)
end

local function folders(a)
  local out, seen = {}, {}
  local function add(d, section)
    d = M.absolute(d)
    if d and not seen[d] and fs.stamp(d) then
      seen[d] = true
      out[#out + 1] = { path = d, section = section }
    end
  end
  for _, d in ipairs(a.recent) do
    if #out >= a.limit then break end
    add(d, "Recent")
  end
  for _, d in ipairs(a.locations) do
    add(d, "Locations")
  end
  if a.volumes then
    for _, v in ipairs(fs.list("/Volumes")) do
      if v.name ~= "Macintosh HD" and v.dir then add(v.path, "Volumes") end
    end
  end
  return out
end

function M.work(a)
  if a.locations then return folders(a) end
  if a.hits then
    local keys = {}
    for _, hit in ipairs(a.hits) do
      local m = a.sort ~= "name" and fs.stat(hit.path)
      if m and a.sort == "date" then
        hit.modified = m.mtime
      elseif m and not m.dir then
        hit.bytes = m.size
      end
      keys[hit] = { hit.modified or hit.bytes or -1, lower(hit.name) }
    end
    table.sort(a.hits, function(x, y)
      local l, r = keys[x], keys[y]
      if l[1] ~= r[1] then return l[1] > r[1] end
      if l[2] ~= r[2] then return l[2] < r[2] end
      return x.path < y.path
    end)
    return a.hits
  end
  if a.watch then
    local paths = {}
    for _, p in ipairs(a.watch) do
      paths[p] = N.fs_real(p) or false
    end
    return paths
  end
  if a.apps then
    local apps = {}
    for _, p in ipairs(a.apps) do
      if fs.exists(p .. "/Contents/Info.plist") then apps[#apps + 1] = p end
    end
    return apps
  end
  if a.roots then
    local aliases = resolve(a)
    return a.paths and hits(a, aliases) or locations(a)
  end
  if a.paths then
    local entries = {}
    for i, p in ipairs(a.paths) do
      local st = fs.stat(p)
      entries[i] = { path = p, dir = st and st.dir or false, missing = not st }
    end
    return entries
  end
  local entries, err, offset, more = N.fs_list(a.dir, a)
  return { entries = entries, error = err, offset = offset, more = more }
end

return M
