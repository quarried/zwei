local N <const> = _zwei_native
local task <const> = require "zwei.task"

local zwei = { version = N.version, paths = N.paths, headless = N.headless(), _rpc = {}, _deferred = {} }
_G.zwei = zwei
package.loaded.zwei = zwei

setmetatable(zwei._rpc, {
  __index = function(t, method)
    if type(method) == "string" and method:sub(1, 5) == "flow." then
      require "zwei.flow"
      return rawget(t, method)
    end
  end,
})

local modules <const> = {}
for name in
  ([[anim app audio auto bar calc clip designer dev drag files flow fs game gfx help http json key kit love media menu mouse nl notify
  path pkg power preview proc screen spans sql store str sys tbl time timer ui url win]]):gmatch("%a+")
do
  modules[name] = true
end

setmetatable(zwei, {
  __index = function(t, k)
    if modules[k] then
      local m = require("zwei." .. k)
      rawset(t, k, m)
      return m
    end
    if k == "sh" then return require("zwei.proc").sh end
  end,
})

zwei.go, zwei.wait, zwei.await = task.go, task.wait, task.await
zwei.all, zwei.race, zwei.timeout = task.all, task.race, task.timeout
zwei._task = task

function zwei.worker(module, args, cb)
  if type(args) == "function" then
    cb, args = args, nil
  end
  if args == nil then args = {} end
  return task.call(function(done)
    local id = N.worker(module, args, function(r)
      if r.ok then
        done(r.value)
      else
        done(nil, r.error)
      end
    end)
    return function() N.worker_cancel(id) end
  end, cb)
end

local function inspect(v, depth, seen)
  local kind = type(v)
  if kind == "string" then return string.format("%q", v) end
  if kind ~= "table" then return tostring(v) end
  seen = seen or {}
  if seen[v] or depth <= 0 then return "{…}" end
  seen[v] = true
  local parts, n = {}, #v
  for i = 1, n do
    parts[#parts + 1] = inspect(v[i], depth - 1, seen)
  end
  local keys = {}
  for k in pairs(v) do
    if not (math.type(k) == "integer" and k >= 1 and k <= n) then keys[#keys + 1] = k end
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do
    local name = type(k) == "string" and k:match("^[%a_][%w_]*$") or "[" .. inspect(k, 1, seen) .. "]"
    parts[#parts + 1] = name .. " = " .. inspect(v[k], depth - 1, seen)
  end
  seen[v] = nil
  return #parts == 0 and "{}" or "{ " .. table.concat(parts, ", ") .. " }"
end

function zwei.inspect(v, depth) return inspect(v, depth or 4) end

local function line(...)
  local parts = table.pack(...)
  for i = 1, parts.n do
    local v = parts[i]
    parts[i] = type(v) == "string" and v or inspect(v, 4)
  end
  return table.concat(parts, " ")
end

zwei.log = setmetatable({
  debug = function(...) N.log("debug", line(...)) end,
  warn = function(...) N.log("warn", line(...)) end,
  error = function(...) N.log("error", line(...)) end,
}, { __call = function(_, ...) N.log("info", line(...)) end })

print = zwei.log

local listeners <const> = {}

function zwei.on(name, fn)
  assert(type(fn) == "function", "zwei.on expects a function")
  local list = listeners[name]
  if not list then
    list = {}
    listeners[name] = list
    N.host("observe", { name = name })
  end
  local entry = { task.bind(fn) }
  list[#list + 1] = entry
  return function()
    for i, e in ipairs(list) do
      if e == entry then return table.remove(list, i) end
    end
  end
end

function zwei.emit(name, ...)
  local list = listeners[name]
  if not list then return end
  for _, e in ipairs({ table.unpack(list) }) do
    task.go(e[1], ...)
  end
end

zwei._rpc.event = function(a) zwei.emit(a.name, a.data) end

local groups <const> = {}
local watchers <const> = {}

local function changed(key)
  local value = N.opt_get(key)
  for _, w in ipairs({ table.unpack(watchers) }) do
    if key == w[1] or key:sub(1, #w[1] + 1) == w[1] .. "." then task.go(w[2], value, key) end
  end
  zwei.emit("opt.change", key, value)
end

local function proxy(prefix)
  return setmetatable({}, {
    __index = function(_, k)
      local key = prefix .. k
      local g = groups[key]
      if g then return g end
      if N.opt_is_group(key) then
        g = proxy(key .. ".")
        groups[key] = g
        return g
      end
      return N.opt_get(key)
    end,
    __newindex = function(_, k, v)
      local caller = debug.getinfo(2, "Sl")
      N.opt_set(prefix .. k, v, false, caller and caller.source, caller and math.max(0, caller.currentline))
      changed(prefix .. k)
    end,
  })
end

zwei.opt = proxy("")

zwei.option = setmetatable({
  set = function(key, value, o)
    N.opt_set(key, value, not o or o.save ~= false)
    changed(key)
  end,
  _set_many = function(values)
    if not next(values) then return end
    N.opt_set_many(values)
    for _, key in ipairs(zwei.tbl.keys(values)) do
      changed(key)
    end
  end,
  reset = function(key)
    N.opt_unset(key)
    changed(key)
  end,
  get = function(key, default)
    if default == nil then return N.opt_get(key) end
    local ok, v = pcall(N.opt_get, key)
    if ok and v ~= nil then return v end
    return default
  end,
  toggle = function(key, value, on)
    local list, out, had = N.opt_get(key) or {}, {}, false
    for _, v in ipairs(list) do
      if v == value then
        had = true
      else
        out[#out + 1] = v
      end
    end
    if on == nil then on = not had end
    if on then out[#out + 1] = value end
    if on ~= had then
      N.opt_set(key, out, true)
      changed(key)
    end
    return on
  end,
  origin = N.opt_origin,
  schema = N.opt_schema,
  watch = function(key, fn)
    assert(type(fn) == "function", "zwei.option.watch expects a function")
    local w = { key, task.bind(fn) }
    watchers[#watchers + 1] = w
    return function()
      for i, x in ipairs(watchers) do
        if x == w then return table.remove(watchers, i) end
      end
    end
  end,
}, { __call = function(_, spec) return require("zwei.pkg").option(spec) end })

local managed_settings
zwei.settings = setmetatable({
  open = function(page, focus) N.host("settings.open", { page = page, focus = focus }) end,
}, {
  __call = function(_, tree)
    if managed_settings then
      assert(type(tree) == "table", "zwei.settings expects a table")
      managed_settings.value = tree
    else
      N.opt_settings(tree, false)
    end
  end,
})
zwei.theme = N.theme
zwei._rpc["option.changed"] = function(a) changed(a.key) end
zwei._rpc["types.options"] = function() return require("zwei.types")() end

for _, m in ipairs { "catalog", "read", "write", "preview", "result" } do
  local key <const> = "designer." .. m
  zwei._rpc[key] = function(...)
    local _ = zwei.designer
    return zwei._rpc[key](...)
  end
end

zwei.has = require "zwei.has"

require "zwei.launcher"

local function guarded(origin, fn, ...)
  local ok, err = xpcall(fn, task.traceback, ...)
  if not ok then N.report(origin, err) end
  return ok, err
end

zwei._guarded = guarded

function zwei._boot(enable, owner)
  local pkg = require "zwei.pkg"
  guarded("options", require, "zwei.options")
  local block, init = N.opt_block()
  if block ~= "" then
    local pending = {}
    managed_settings = pending
    local ok = guarded("init.lua settings", function() assert(load(block, "=settings"))() end)
    managed_settings = nil
    if ok and pending.value then N.opt_settings(pending.value, true) end
  end
  pkg.boot(init, enable, owner)
  zwei._ready = true
  zwei.emit("zwei.ready")
end

return zwei
