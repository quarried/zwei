local N <const> = _zwei_native

local probes <const> = {}
local cache = {}
local apps, app_gen, rescan, shortcuts, shortcuts_at
local UNCACHED <const> = { opt = true, shortcut = true, kit = true }

local function clear_apps()
  apps = nil
  for req in pairs(cache) do
    if req:sub(1, 4) == "app:" then cache[req] = nil end
  end
end

local function installed(name)
  if name:find(".", 1, true) and not zwei.headless then return N.host("app.path", { id = name }) ~= nil end
  if not apps then
    apps = {}
    for _, a in ipairs(zwei.app.list(rescan)) do
      apps[a.name:lower()] = true
    end
    rescan = false
  end
  return apps[name:lower()] == true
end

local panes <const> = {
  accessibility = { "Accessibility", "Privacy_Accessibility", "Allow Accessibility…" },
  screen = { "Screen Recording", "Privacy_ScreenCapture", "Open Screen Recording Settings" },
  automation = { "Automation", "Privacy_Automation" },
  disk = { "Full Disk Access", "Privacy_AllFiles" },
  contacts = { "Contacts", "Privacy_Contacts" },
  calendar = { "Calendar", "Privacy_Calendars" },
  reminders = { "Reminders", "Privacy_Reminders" },
  notifications = { "notification", nil },
}

local SUFFIX <const> = { mac = true, macos = true, osx = true, app = true, desktop = true, client = true }

local function title(id)
  if not id:find(".", 1, true) then return id end
  local parts = {}
  for p in id:gmatch("[^.]+") do
    parts[#parts + 1] = p
  end
  local i = #parts
  if i == 0 then return id end
  while i > 1 and SUFFIX[parts[i]:lower()] do
    i = i - 1
  end
  local n = parts[i]:gsub("%d+$", ""):gsub("[-_]", " ")
  return (n:gsub("^%l", string.upper))
end

function probes.app(v) return installed(v), title(v) .. " isn't installed" end

local BREW <const> = { op = "--cask 1password-cli", rg = "ripgrep" }

function probes.cli(v)
  local cmd = "brew install " .. (BREW[v] or v)
  return N.which(v) ~= nil,
    "Needs " .. v .. " on your PATH",
    {
      "Copy Install Command",
      function()
        zwei.clip.set(cmd)
        zwei.toast("Copied " .. cmd)
      end,
    }
end

function probes.perm(v)
  if zwei.headless then return false, "Only available in the Zwei app" end
  local kind = v:match("^[^:]+")
  if not kind then return false, "Specify a permission" end
  local pane = panes[kind] or { kind }
  local ok = N.host("perm", { name = v }) == "granted"
  return ok,
    "Needs " .. pane[1] .. " access",
    { pane[3] or "Open Privacy Settings", function() N.host("perm.ask", { name = v, pane = pane[2] }) end }
end

function probes.hw(v)
  if v == "battery" then return N.has_battery(), "This Mac has no battery" end
  if v == "lid" then return zwei.sys.lid() ~= nil, "This Mac has no lid" end
  return false, "Unknown hardware " .. v
end

function probes.os(v)
  local have = N.host("os.version", {}) or "26.0"
  local function parts(s)
    local a, b = s:match("^(%d+)%.?(%d*)")
    return tonumber(a) or 0, tonumber(b) or 0
  end
  local ha, hb = parts(have)
  local wa, wb = parts(v)
  return ha > wa or (ha == wa and hb >= wb), "Requires macOS " .. v .. " or later"
end

function probes.host() return not zwei.headless, "Only available in the Zwei app" end

function probes.pkg(v) return require("zwei.pkg").enabled(v), "Needs the " .. v .. " package" end

function probes.opt(v)
  local ok, value = pcall(N.opt_get, v)
  return ok and value ~= false and value ~= nil and value ~= "", "Turn on " .. v .. " in Settings"
end

function probes.shortcut(v)
  local stale = not shortcuts or os.time() - shortcuts_at >= 60
  if stale then shortcuts_at = os.time() end
  local names = zwei.auto.shortcuts(stale)
  if stale or not shortcuts or shortcuts[1] ~= names then
    shortcuts = { names }
    for _, name in ipairs(names) do
      shortcuts[name] = true
    end
  end
  if shortcuts[v] then return true end
  return false,
    "Needs a Shortcut named “" .. v .. "”",
    { "Open Shortcuts", function() zwei.open("shortcuts://create-shortcut") end }
end

local function one(req)
  if type(req) ~= "string" then return false, "Expected a requirement name" end
  if req:sub(1, 4) == "app:" then
    local gen = N.apps_gen()
    if gen ~= app_gen then
      app_gen = gen
      clear_apps()
    end
  end
  local c = cache[req]
  if c then return c[1], c[2], c[3] end
  local kind, value = req:match("^([%w_]+):?(.*)$")
  local probe = probes[kind]
  if not probe then return false, "Unknown requirement " .. req end
  local ok, reason, fix = probe(value)
  ok = ok and true or false
  if not UNCACHED[kind] and (ok or kind ~= "cli") then
    cache[req] = { ok, not ok and reason or nil, not ok and fix or nil }
  end
  return ok, not ok and reason or nil, not ok and fix or nil
end

local has = {}

function has.all(needs)
  if not needs then return true end
  if type(needs) == "string" then return one(needs) end
  if type(needs) ~= "table" then return false, "Expected a requirement or a list" end
  if needs.any then
    if type(needs.any) ~= "table" then return false, "Expected a list of requirements" end
    local reason, fix
    for _, req in ipairs(needs.any) do
      local ok, r, f = one(req)
      if ok then return true end
      reason, fix = reason or r, fix or f
    end
    return false, reason, fix
  end
  for _, req in ipairs(needs) do
    local ok, reason, fix = has.all(req)
    if not ok then return false, reason, fix end
  end
  return true
end

function has.why(x)
  if x.needs then
    local ok, why, fix = has.all(x.needs)
    if not ok then return why or "Unavailable", fix end
  end
  if x.disabled then return x.disabled == true and "Unavailable" or x.disabled end
end

function has.define(kind, fn)
  probes[kind] = fn
  has.reset(kind)
end

function has.reset(kind)
  if not kind then
    cache, apps, rescan, shortcuts = {}, nil, true, nil
    return
  end
  if kind == "app" then
    apps, rescan = nil, true
  end
  if kind == "shortcut" then shortcuts = nil end
  for req in pairs(cache) do
    if req == kind or req:sub(1, #kind + 1) == kind .. ":" then cache[req] = nil end
  end
end

return setmetatable(has, { __call = function(_, req) return has.all(req) end })
