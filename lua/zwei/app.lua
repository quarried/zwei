local N <const> = _zwei_native
local task <const> = zwei._task

local M = {}
local App = {}

local function identity(a) return { pid = a.pid, id = a.id, bundle_path = a.path, _started = a._started } end

App.__index = function(a, k)
  if k == "running" then return N.host("app.running.one", identity(a)) ~= nil end
  if k == "icon" then return "app:" .. (a.path or "") end
  return App[k]
end

local function wrap(t)
  if not t then return nil end
  return setmetatable(t, App)
end

local installed, gen

function M.list(refresh)
  if refresh then N.apps_rescan() end
  local list, g = N.apps_list(gen)
  if list then
    installed, gen = {}, g
    for i, a in ipairs(list) do
      installed[i] = wrap(a)
    end
  end
  return installed
end

function M.running(id)
  if id then return N.host("app.running.one", { id = id }) ~= nil end
  local out = {}
  for i, a in ipairs(N.host("app.running", {}) or {}) do
    out[i] = wrap(a)
  end
  return out
end

function M.front() return wrap(N.host("app.front", {})) end

local me
function M.self()
  if me == nil then me = not zwei.headless and N.host("app.bundle", {}) or false end
  return me or nil
end

local prev
if not zwei.headless then
  zwei.on("app.focus", function(a)
    if type(a) == "table" and a.path and a.path ~= M.self() then prev = a end
  end)
end

function M.prev() return prev and wrap(zwei.tbl.copy(prev)) or nil end

function M.find(q)
  local want = q:lower()
  for _, a in ipairs(M.running()) do
    if a.id == q or a.path == q or (a.name or ""):lower() == want then return a end
  end
  for _, a in ipairs(M.list()) do
    if a.name:lower() == want or a.path == q then return a end
  end
  local path = N.host("app.path", { id = q })
  if path then return wrap { name = zwei.path.stem(path), path = path, id = q } end
end

local function until_(secs, ok)
  for _ = 1, math.ceil(secs / 0.05) do
    if ok() then return true end
    task.wait(0.05)
  end
  return ok()
end

local function focused(a)
  local f = M.front()
  return f
    and a.pid
    and f.pid == a.pid
    and (not a.path or a.path == f.path)
    and (not a.id or a.id == f.id)
    and (not a._started or a._started == f._started)
end

function M.open(target, o, cb)
  if type(o) == "function" then
    cb, o = o, nil
  end
  o = o or {}
  if cb and o.wait and not o.hide then
    return task.call(function(done)
      local t = task.go(function() done(M.open(target, o)) end)
      return function() t:cancel() end
    end, cb)
  end
  local a, err = task.call(function(done)
    N.host_async(
      "app.open",
      { target = target, files = o.files, hide = o.hide, new = o.new, args = o.args },
      function(r, why)
        if type(r) == "table" and r.error then
          done(nil, r.error)
        else
          done(wrap(r), why)
        end
      end
    )
  end, cb)
  if a and o.wait and not o.hide and not cb then
    if not until_(o.wait, function() return focused(a) end) then
      return nil, "Couldn’t bring " .. (a.name or target) .. " to the front"
    end
  end
  return a, err
end

function M.keys(id, chord, o)
  local back = (not o or o.restore ~= false) and M.front()
  local a, err = M.open(id, { wait = 2 })
  if not a then return false, err end
  if not focused(a) then return false, "The frontmost app changed" end
  local ok = zwei.key.tap(chord, identity(a))
  if back and back.pid ~= a.pid and back.path ~= M.self() then
    task.wait(0.1)
    if focused(a) then back:focus() end
  end
  if not ok then return false, "Couldn't send " .. chord .. " to " .. (a.name or id) end
  return true
end

local function op(name)
  return function(a, arg)
    local args = identity(a)
    args.arg = arg
    return N.host("app." .. name, args)
  end
end

function App.quit(a, o)
  if type(o) ~= "table" then o = { force = o == true } end
  local args = identity(a)
  args.arg = o.force or false
  local asked = N.host("app.quit", args)
  if not o.wait or not asked then return asked end
  return until_(o.wait, function() return N.host("app.running.one", identity(a)) == nil end)
end

function App.restart(a, o)
  o = o or {}
  if not a:quit { wait = o.wait or 5, force = o.force } then return nil, a.name .. " didn't quit" end
  return M.open(a.path or a.id, { wait = o.wait or 5 })
end
App.hide = op("hide")
App.show = op("show")
App.focus = function(a) return zwei.win._host("app.focus", identity(a)) end
App.menu = function(a) return zwei.win._host("app.menu", identity(a)) or {} end
App.click = function(a, path)
  local args = identity(a)
  args.path = path
  return zwei.win._host("app.click", args)
end
App.windows = function(a)
  local pid = N.host("app.running.one", identity(a))
  return pid and zwei.win.list { pid = pid } or {}
end
App.reveal = function(a) zwei.open(a.path, { reveal = true }) end

M.wrap = wrap

return M
