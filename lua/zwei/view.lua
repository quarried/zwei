local N <const> = _zwei_native
local task <const> = zwei._task
local ui <const> = require "zwei.ui"
local anim <const> = require "zwei.anim"

local M = {}
local apps = {}
local seq = 0
local targets = {}

local function call(self, name, ...)
  local f = self[name]
  if type(f) == "function" then return f(self, ...) end
end

local function redraw(self)
  if apps[self._id] == self then N.host("ui.redraw", { app = self._id, tree = self.ui ~= nil }) end
end

local function run(self, fn, ...)
  local t = task.act(fn, ...)
  if not t:done() then t.on_done = function()
    if not t.cancelled then redraw(self) end
  end end
  return t
end

local function accepted(job) return job ~= nil and not job.err and (not job.result or job.result[1] ~= false) end

local function start(self, name, ...)
  local key = "_" .. name
  if self[key] then self[key]:cancel() end
  local t = run(self, call, self, name, ...)
  if not t:done() then
    if apps[self._id] ~= self then return t:cancel() end
    self[key] = t
    t.on_done = function()
      if self[key] == t then self[key] = nil end
      if not t.cancelled then redraw(self) end
    end
  end
end

local function create(V)
  seq = seq + 1
  local self = setmetatable({ _id = seq, redraw = redraw }, { __index = V })
  apps[seq] = self
  return self
end

function M.push(V, args)
  local self = create(V)
  local view = N.view_push {
    title = V.title,
    placeholder = V.placeholder,
    icon = V.icon,
    data = { kind = "app", app = self._id, icon = V.icon, input = V.search or false },
    close = function() M.unmount(self) end,
  }
  start(self, "load", args)
  return self, view
end

function M.app(id) return apps[id] end

function M.mount(V, args)
  local self = create(V)
  start(self, "load", args)
  return self
end

function M.unmount(self)
  if apps[self._id] ~= self then return end
  apps[self._id] = nil
  if self._load then self._load:cancel() end
  if self._query then self._query:cancel() end
  self._nodes, self._menu = nil, nil
  call(self, "close")
end

local function size(self)
  local s = self.size
  if type(s) == "function" then s = s(self) end
  if type(s) == "table" then return s[1] or s.w, s[2] or s.h end
end

local function render(self)
  local w, h = size(self)
  local tree
  if self.ui then
    tree, self._nodes, self._offset = ui.build(self:ui(), self._offset)
  else
    tree = {
      t = "canvas",
      id = 1,
      focus = true,
      animate = self.live or false,
      menu = self.menu ~= nil,
      drops = self.drop ~= nil,
      wheel = self.wheelmoved ~= nil,
      drag = self.dragmoved ~= nil,
    }
    self._nodes = {
      [1] = {
        draw = function(cw, ch) return call(self, "draw", cw, ch) end,
        update = function(dt) return call(self, "update", dt) end,
        menu = self.menu and function() return self:menu() end,
        app = true,
      },
    }
  end
  return { tree = tree, w = w, h = h, escape = self.escape or false, shortcuts = self.shortcuts }
end

zwei._rpc["ui.render"] = function(a)
  local self = apps[a.app]
  if not self then return {} end
  self._menu = nil
  local ok, result = xpcall(render, debug.traceback, self)
  if ok then return result end
  local message = tostring(result)
  N.report(self.title or "view", message)
  local root = ui.col {
    pad = 20,
    ui.text { "This view failed to draw", style = "headline" },
    ui.text { message:match("^[^\n]*"), color = "dim", lines = 4 },
    ui.button { "Retry", on = function() end },
  }
  local tree
  tree, self._nodes, self._offset = ui.build(root, self._offset)
  return { tree = tree, w = 420 }
end

local mouse <const> = {
  mousepressed = true,
  mousereleased = true,
  mousemoved = true,
  wheelmoved = true,
  dropped = true,
  dragmoved = true,
  zoomed = true,
  mouseleft = true,
}

zwei._rpc["ui.event"] = function(a)
  local self = apps[a.app]
  if not self then return { render = false } end
  local n = self._nodes and self._nodes[a.node]
  local t = a.type
  if t == "query" then
    start(self, "query", a.text)
    return { render = true }
  end
  if a.node and a.node ~= 0 and (not n or n.disabled) then return { render = false, handled = false } end
  if t == "keypressed" then
    local job
    local h = n and n.keypressed
    if h then
      job = run(self, h, a.key, a)
    elseif self.keypressed then
      job = run(self, self.keypressed, self, a.key, a)
    end
    local handled = accepted(job)
    return { handled = handled, render = handled and self.ui ~= nil }
  end
  if mouse[t] then
    if not n then return { render = false, handled = false } end
    if t == "mouseleft" then
      self._pointer, self._x, self._y = nil, nil, nil
    elseif a.x then
      self._pointer, self._x, self._y = a.node, a.x, a.y
    end
    zwei.gfx.pointer(self._x or -1e9, self._y or -1e9)
    local h = n and n[t]
    local method = t == "dropped" and "drop" or t
    if not h and n.app and self[method] then h = function(...) return call(self, method, ...) end end
    if not h then return { render = false, handled = false } end
    local job
    if t == "wheelmoved" then
      job = run(self, h, a.dx, a.dy, a)
    elseif t == "dropped" then
      job = run(self, h, a, a.x, a.y)
    else
      job = run(self, h, a.x, a.y, a.button, a)
    end
    return {
      render = t ~= "mousemoved" and t ~= "dragmoved" and self.ui ~= nil,
      popup = n.menu ~= nil and job.result and job.result[1] == "menu" or nil,
      handled = accepted(job),
    }
  end
  if not n then return { render = false } end
  if t == "click" and n.on then
    run(self, n.on, self)
  elseif t == "change" then
    if n.p and n.p.editable == false then return { render = false } end
    if n.bind then ui.write(n.bind, a.value) end
    if n.change then run(self, n.change, a.value) end
  elseif t == "submit" then
    if n.submit then run(self, n.submit, a.value) end
  elseif t == "menu" then
    local items = type(n.menu) == "function" and n.menu() or n.menu
    self._menu = { node = a.node }
    return { menu = require("zwei.menu").describe(items, self._menu), render = false }
  elseif t == "menupick" then
    local menu = self._menu
    self._menu = nil
    if not menu or menu.node ~= a.node then return { render = false } end
    local item = require("zwei.menu").at(menu, a.path)
    if item and item.run then run(self, item.run) end
  end
  return { render = true }
end

function M.target(prefix, fn) targets[prefix] = fn end

function zwei._draw(target, w, h, dt)
  anim.tick()
  local kind, rest = target:match("^(%a+):(.*)$")
  if kind == "node" then
    local app, node = rest:match("^(%d+):(%d+)$")
    local self = apps[tonumber(app)]
    local n = self and self._nodes and self._nodes[tonumber(node)]
    if not n then return false end
    if self._pointer == tonumber(node) then
      zwei.gfx._frame(self._x, self._y)
    else
      zwei.gfx._frame()
    end
    if n.update then n.update(dt) end
    if n.draw then n.draw(w, h) end
    return (self.live or (n.p and n.p.animate) or anim.busy()) and true or false
  end
  local fn = targets[kind]
  if fn then
    zwei.gfx._frame()
    return fn(rest, w, h, dt) and true or anim.busy()
  end
  return false
end

return M
