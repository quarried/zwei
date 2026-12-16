local M = {}

local function read(path)
  local file <close>, err, code = io.open(path, "rb")
  if not file then
    if code == 2 then return nil end
    error("Can’t read " .. zwei.path.base(path) .. ". Check access in System Settings.", 0)
  end
  local text = file:read("a")
  if not text then error("Can’t read " .. zwei.path.base(path), 0) end
  return text
end

local function json(path)
  local raw = read(path)
  if not raw then return nil end
  local value = zwei.json.decode(raw)
  if type(value) ~= "table" then error("Invalid browser data in " .. zwei.path.base(path), 0) end
  return value
end

local function safe(name)
  return type(name) == "string" and name ~= "" and name ~= "." and name ~= ".." and not name:find("[/%c]")
end

local function resolve(info, want)
  if not safe(want) then error("Enter a browser profile name", 0) end
  local low, match = want:lower(), nil
  for key, profile in pairs(info) do
    if key:lower() == low then return key end
    if safe(key) and type(profile.name) == "string" and low == profile.name:lower() then
      match = match == nil and key or false
    end
  end
  if match == false then error("Multiple profiles have this name. Enter the profile folder instead.", 0) end
  return match or want
end

local function chromium(root, want, list)
  local state = (json(root .. "/Local State") or {}).profile or {}
  if type(state) ~= "table" or type(state.info_cache or {}) ~= "table" then error("Invalid browser profile data", 0) end
  local info = state.info_cache or {}
  if list then
    local out = {}
    for _, dir in ipairs(zwei.tbl.keys(info)) do
      local p = info[dir]
      if safe(dir) and type(p) == "table" then
        out[#out + 1] = { dir = dir, name = p.name or dir, user = p.user_name ~= "" and p.user_name or nil }
      end
    end
    return out
  end
  local dir = want and want ~= "" and resolve(info, want) or state.last_used
  if not dir or dir == "" then
    if not zwei.fs.exists(root .. "/Default") then return { path = root } end
    dir = "Default"
  end
  if not safe(dir) then error("Invalid browser profile folder", 0) end
  local path = root .. "/" .. dir
  local st = zwei.fs.stat(path)
  if not st or not st.dir then error("Browser profile not found. Check the folder in Browsers settings.", 0) end
  local name = (info[dir] or {}).name
  return { path = path, dir = dir, name = name and name ~= "" and name or dir }
end

local function gecko(root)
  local profiles = read(root .. "/profiles.ini") or ""
  local default = profiles:match("%[Install[^%]]+%][^%[]-Default=Profiles/([^\r\n]+)")
  if default and safe(default) then
    local path = root .. "/Profiles/" .. default
    if zwei.fs.exists(path .. "/places.sqlite") then return { path = path, name = default } end
  end
  local best, latest
  for _, path in ipairs(zwei.fs.glob(root .. "/Profiles/*/places.sqlite")) do
    local modified = math.max((zwei.fs.stat(path) or {}).mtime or 0, (zwei.fs.stat(path .. "-wal") or {}).mtime or 0)
    if not latest or modified > latest or (modified == latest and path < best) then
      best, latest = path, modified
    end
  end
  if not best then return {} end
  local dir = zwei.path.dir(best)
  return { path = dir, name = zwei.path.base(dir) }
end

local function walk(node, path, out)
  if node.type == "url" and type(node.url) == "string" then
    out[#out + 1] = { title = node.name, url = node.url, folder = path }
  elseif node.type == "folder" and type(node.name) == "string" then
    path = path == "" and node.name or (path .. " › " .. node.name)
  end
  for _, child in ipairs(node.children or {}) do
    walk(child, path, out)
  end
end

function M.work(a)
  if a.gecko then return gecko(a.root) end
  local result = chromium(a.root, a.profile, a.list)
  if not a.bookmarks then return result end
  result.rows = {}
  local data = json(result.path .. "/Bookmarks")
  if not data then return result end
  if type(data.roots) ~= "table" then error("Invalid browser bookmarks", 0) end
  for _, name in ipairs(zwei.tbl.keys(data.roots)) do
    local node = data.roots[name]
    if type(node) == "table" then walk(node, "", result.rows) end
  end
  return result
end

return M
