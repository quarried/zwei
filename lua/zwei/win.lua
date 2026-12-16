local N <const> = _zwei_native
local task <const> = zwei._task

local M = {}

local function host(op, args)
  if zwei.headless or not task.current() then return N.host(op, args) end
  return task.call(function(done) N.host_async(op, args, done) end)
end
M._host = host
local Win = {}
Win.__index = Win

local function wrap(t) return t and setmetatable(t, Win) end

function M.list(o)
  local out = {}
  for i, w in ipairs(host("win.list", o or {}) or {}) do
    out[i] = wrap(w)
  end
  return out
end

function M.front() return wrap(host("win.front", {})) end

local function identity(w) return { id = w.id, pid = w.pid, app_id = w.app_id, path = w.path, _started = w._started } end

function Win:focus() return host("win.focus", identity(self)) end
function Win:close() return host("win.close", identity(self)) end
function Win:minimize(on)
  local args = identity(self)
  args.on = on ~= false
  return host("win.minimize", args)
end
function Win:fullscreen(on)
  local args = identity(self)
  args.on = on ~= false
  return host("win.fullscreen", args)
end

local units <const> = {
  left = { 0, 0, 0.5, 1 },
  right = { 0.5, 0, 0.5, 1 },
  top = { 0, 0, 1, 0.5 },
  bottom = { 0, 0.5, 1, 0.5 },
  ["top-left"] = { 0, 0, 0.5, 0.5 },
  ["top-right"] = { 0.5, 0, 0.5, 0.5 },
  ["bottom-left"] = { 0, 0.5, 0.5, 0.5 },
  ["bottom-right"] = { 0.5, 0.5, 0.5, 0.5 },
  ["left-third"] = { 0, 0, 1 / 3, 1 },
  ["center-third"] = { 1 / 3, 0, 1 / 3, 1 },
  ["right-third"] = { 2 / 3, 0, 1 / 3, 1 },
  ["left-two-thirds"] = { 0, 0, 2 / 3, 1 },
  ["right-two-thirds"] = { 1 / 3, 0, 2 / 3, 1 },
  ["max-width"] = "max-width",
  ["max-height"] = "max-height",
  max = { 0, 0, 1, 1 },
  center = "center",
  ["next-screen"] = "next",
  ["prev-screen"] = "prev",
}

M.units = units
M.positions = {
  "left",
  "right",
  "top",
  "bottom",
  "max",
  "max-width",
  "max-height",
  "center",
  "top-left",
  "top-right",
  "bottom-left",
  "bottom-right",
  "left-third",
  "center-third",
  "right-third",
  "left-two-thirds",
  "right-two-thirds",
  "next-screen",
  "prev-screen",
}

function Win:move(to, o)
  o = o or {}
  local frame = to
  if type(to) == "string" then
    frame = units[to]
    if not frame then error("unknown window position " .. to, 2) end
  end
  local args = identity(self)
  args.frame = type(frame) == "table" and frame or nil
  args.preset = type(frame) == "string" and frame or nil
  args.unit = type(to) == "string" or o.unit
  args.gap, args.animate = o.gap or 0, o.animate
  args._track = o._track
  local result = host("win.move", args)
  if type(result) == "table" then return result.ok, result.before end
  return result
end

M.wrap = wrap

local S = {}

function S.show(o) return N.host("switcher.show", o or {}) end
function S.hide() return N.host("switcher.hide", {}) end
function S.state() return N.host("switcher.state", {}) end
function S.items(o) return host("switcher.items", o or {}) or {} end
function S.step(n) return N.host("switcher.step", { by = n or 1 }) end
function S.select(i) return N.host("switcher.step", { to = i }) end
function S.key(chord) return N.host("switcher.key", { key = chord }) end
function S.query(text) return N.host("switcher.query", { text = text or "" }) end
function S.activate(i) return N.host("switcher.activate", { index = i }) end
function S.reload() return N.host("switcher.reload", {}) end
function S.snapshot(path) return N.host("switcher.snapshot", { path = path }) end

function S.mru()
  local out = {}
  for i, a in ipairs(N.host("switcher.mru", {}) or {}) do
    out[i] = zwei.app.wrap(a)
  end
  return out
end

function S.enabled() return zwei.option.get("windows.switcher.enabled", true) ~= false end

function S.toggle(on)
  if on == nil then on = not S.enabled() end
  zwei.option.set("windows.switcher.enabled", on and true or false)
  S.reload()
  return on
end

M.switcher = S
return M
