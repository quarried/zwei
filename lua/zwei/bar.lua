local N <const> = _zwei_native
local task <const> = zwei._task
local view <const> = require "zwei.view"

local M = {}
local items, queue, ready = {}, {}, zwei._ready == true
local dirty, queued = {}, false
local buckets = {}
local Item = {}
Item.__index = Item

local TEXT <const> = { title = true, tooltip = true, tip = true, every = true }

N.opt_page { id = "bar", title = "Menu Bar", icon = "menubar.rectangle", group = "Zwei", order = 3 }

local function report(it, err) N.report("bar " .. it.id, err) end

local function call(it, fn, ...)
  local ok, r = xpcall(fn, debug.traceback, ...)
  if not ok then
    report(it, r)
    return nil
  end
  return r
end

local function clock()
  local t = N.host("bar", { op = "clock" })
  return type(t) == "number" and t or os.time()
end

local function resolve(it)
  local v = {}
  for k, x in pairs(it.cur) do
    v[k] = x
  end
  if it.spec.state then
    local r = call(it, it.spec.state, it)
    if type(r) == "table" then
      for k, x in pairs(r) do
        v[k] = x
      end
    end
  end
  return v
end

local function field(it, v, k)
  local x = v[k]
  if x == nil then x = it.spec[k] end
  return x
end

local function enabled(it)
  if it.feature and not require("zwei.pkg").enabled(it.feature) then return false end
  if it.key and not N.opt_get(it.key) then return false end
  if type(it.spec.show) == "string" then
    local show = N.opt_get(it.spec.show)
    if show == "never" or show == false then return false end
  end
  return true
end

local function visible(it, v)
  if v.hidden ~= nil then return not v.hidden end
  local show = it.spec.show
  if type(show) == "function" then return call(it, show, it) and true or false end
  if type(show) == "string" then
    local o = N.opt_get(show)
    if o == "active" then return v.active == true end
    return o == true or o == "always"
  end
  return true
end

local function payload(it, v)
  local sp = it.spec
  local anim = field(it, v, "animate")
  local w = tonumber(field(it, v, "w")) or 22
  return {
    title = tostring(field(it, v, "title") or ""),
    icon = field(it, v, "icon") or "",
    tooltip = field(it, v, "tooltip") or field(it, v, "tip") or "",
    hidden = not visible(it, v),
    drawn = sp.draw ~= nil and w > 0,
    w = w,
    template = field(it, v, "color") ~= true,
    scroll = sp.scroll ~= nil,
    mono = field(it, v, "mono") ~= false,
    name = it.name,
    order = sp.order or 500,
    fps = type(anim) == "number" and anim or field(it, v, "fps") or 30,
    frames = field(it, v, "frames") or 0,
  }
end

local function drawn_changed(a, b)
  if not a then return true end
  for k, x in pairs(b) do
    if not TEXT[k] and a[k] ~= x then return true end
  end
  for k, x in pairs(a) do
    if not TEXT[k] and b[k] ~= x then return true end
  end
  return false
end

local arm

local function rebucket(it, v, shown)
  local e = v.every
  if e == nil then e = it.spec.every end
  if not shown then e = nil end
  if type(e) == "function" then e = call(it, e, it) end
  if type(e) ~= "number" or not (e > 0 and e < math.huge) then e = nil end
  if e == it.every then return end
  local old = it.every and buckets[it.every]
  if old then
    old.items[it] = nil
    if not next(old.items) then
      if old.timer then N.timer_cancel(old.timer) end
      buckets[it.every] = nil
    end
  end
  it.every = e
  if e then
    local b = buckets[e]
    if not b then
      b = { items = {} }
      buckets[e] = b
      arm(e)
    end
    b.items[it] = true
  end
end

local mark

local function listen(it, on)
  if not on then
    for _, off in ipairs(it.events or {}) do
      off()
    end
    it.events = nil
  elseif not it.events and it.spec.on then
    it.events = {}
    local events = it.spec.on
    for _, ev in ipairs(type(events) == "string" and { events } or events) do
      it.events[#it.events + 1] = zwei.on(ev, function() mark(it) end)
    end
  end
end

local function apply(it)
  if items[it.id] ~= it then return end
  local on = enabled(it)
  listen(it, on)
  if not on then
    if it.made and not it.sent.hidden then
      N.host("menu.set", { id = it.id, hidden = true })
      it.sent.hidden = true
    end
    rebucket(it, {}, false)
    return
  end
  local v = resolve(it)
  local old = it.s
  it.s = v
  local p = payload(it, v)
  if not it.made then
    if not ready then return end
    p.id = it.id
    N.host("menu.add", p)
    it.made, it.sent = true, p
    it.force = true
  else
    local diff, any = { id = it.id }, false
    for k, x in pairs(p) do
      if it.sent[k] ~= x then
        diff[k], it.sent[k], any = x, x, true
      end
    end
    if any then N.host("menu.set", diff) end
  end
  if p.drawn and not p.hidden and (it.force or drawn_changed(old, v)) then N.host("ui.redraw", { menu = it.id }) end
  it.force = nil
  rebucket(it, v, not p.hidden)
end

local function flush()
  queued = false
  local d = dirty
  dirty = {}
  for it in pairs(d) do
    zwei._guarded("bar", apply, it)
  end
end

mark = function(it)
  dirty[it] = true
  if not queued then
    queued = true
    N.timer(0, false, flush)
  end
end

arm = function(e)
  local b = buckets[e]
  if not b then return end
  local delay = e - (clock() % e) + 0.004
  b.timer = N.timer(delay, false, function()
    b.timer = nil
    if buckets[e] ~= b then return end
    for it in pairs(b.items) do
      dirty[it] = true
    end
    flush()
    if buckets[e] == b and not b.timer then arm(e) end
  end)
end

function Item:set(t)
  for k, v in pairs(t) do
    self.cur[k] = v
  end
  mark(self)
  return self
end

function Item:update()
  mark(self)
  return self
end

function Item:redraw()
  self.force = true
  mark(self)
  return self
end

function Item:animate(secs)
  local now = N.now()
  self.pulse_at, self.pulse_len = now, secs or 1
  N.host("ui.redraw", { menu = self.id })
  return self
end

function Item:open() N.host("bar", { op = "open", id = self.id }) end
function Item:close() N.host("bar", { op = "close", id = self.id }) end

local function unmount(it)
  for _, app in ipairs(it.views or {}) do
    view.unmount(app)
  end
  it.views = {}
end

function Item:remove()
  if items[self.id] ~= self then return end
  if self.ttl then self.ttl:stop() end
  for _, off in ipairs(self.offs) do
    off()
  end
  listen(self, false)
  rebucket(self, {}, false)
  unmount(self)
  if self.app then view.unmount(self.app) end
  items[self.id] = nil
  if self.made then N.host("menu.remove", { id = self.id }) end
end

local function key(id) return "bar." .. id:gsub("[^%w_]", "_") end

function M.add(spec)
  local owner = spec.pkg or N.owner()
  local packages = require "zwei.pkg"
  local legacy = spec._namespace or spec.id
  local legacy_title = owner and packages._feature_title(legacy, owner)
  local feature = legacy_title and legacy or nil
  local id = assert(spec.id or owner, "a bar item needs an id")
  if items[id] then items[id]:remove() end
  local name = spec.name
  if not name then
    local p = owner and packages.get(owner)
    name = legacy_title or (p and p.spec.title) or id
  end
  local it = setmetatable(
    { id = id, spec = spec, pkg = owner, feature = feature, name = name, cur = {}, offs = {}, views = {} },
    Item
  )
  if not spec.ephemeral then
    it.key = key(id)
    N.opt_define {
      key = it.key,
      default = spec.default ~= false,
      type = "bool",
      title = name,
      group = "Items",
      order = spec.order or 500,
    }
  end
  items[id] = it
  local function watch(k)
    if k then it.offs[#it.offs + 1] = zwei.option.watch(k, function() mark(it) end) end
  end
  watch(it.key)
  if owner and owner ~= "user" then watch(owner) end
  if feature then watch(feature) end
  if type(spec.show) == "string" then watch(spec.show) end
  for _, k in ipairs(spec.opts or {}) do
    watch(k)
  end
  if ready then
    mark(it)
  else
    queue[#queue + 1] = it
  end
  return it
end

function M.get(id) return items[id] end

function M.update(id)
  local it = items[id]
  if it then it:update() end
end

function M._refresh(pkg)
  for _, it in pairs(items) do
    if it.pkg == pkg then it:update() end
  end
end

function M.list()
  local out = {}
  for id, it in pairs(items) do
    out[#out + 1] = {
      id = id,
      name = it.name,
      pkg = it.pkg,
      shown = it.sent and not it.sent.hidden or false,
      every = it.every,
      key = it.key,
    }
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

function M.stats() return N.host("bar", { op = "stats" }) or {} end
function M.battery() return N.host("bar", { op = "battery" }) end
function M.focus() return N.host("bar", { op = "focus" }) or {} end
function M.zones(ids) return N.host("bar", { op = "zones", ids = ids }) or {} end

function M.status(id, t)
  local sid = "status." .. id
  local it = items[sid]
  if t == nil then
    if it then it:remove() end
    return nil
  end
  if not it then
    it = M.add {
      id = sid,
      ephemeral = true,
      order = t.order or 900,
      name = t.name or id,
      draw = function(w, h, self)
        local p = self.s.progress
        if not p then return end
        zwei.gfx.ring(w / 2, h / 2, h * 0.3, p, { width = 2.2, color = "text", track = { "text", 0.25 } })
      end,
      menu = function(self) return self.s.menu end,
      click = function(self)
        if self.s.run then
          self.s.run()
        else
          return "menu"
        end
      end,
    }
  end
  if it.ttl then it.ttl:stop() end
  it.ttl = t.ttl and zwei.timer.after(t.ttl, function() M.status(id, nil) end) or nil
  local v = { title = t.title, icon = t.icon, tooltip = t.tooltip, progress = t.progress, menu = t.menu, run = t.run }
  v.w = t.progress and 22 or 0
  it.cur = v
  mark(it)
  return it
end

local function wrap(it, V)
  if type(V) == "function" then
    local fn = V
    V = fn(it)
    if type(V) == "table" and V.t then V = { ui = function() return fn(it) end } end
  end
  return V
end

local function describe(it, list, pre, map, refresh)
  if type(list) == "function" then list = call(it, list, it) end
  local out = {}
  for i, e in ipairs(list or {}) do
    if e == "-" or (type(e) == "table" and e.separator) then
      out[#out + 1] = { separator = true }
    elseif type(e) == "string" or e.header then
      out[#out + 1] = { header = type(e) == "string" and e or e.header }
    else
      local ref = pre .. i
      map[ref] = e
      local name = e[1] or e.title or e.name
      local d = {
        ref = ref,
        name = name,
        identity = tostring(e.id or name or ""),
        icon = e.icon,
        key = e.key,
        detail = e.detail,
        badge = e.badge,
        disabled = zwei.has.why(e),
      }
      if e.view then
        if refresh then
          d.view = 0
        else
          local app = view.mount(wrap(it, e.view), it)
          it.views[#it.views + 1] = app
          d.view, d.w = app._id, e.w
        end
      elseif e.slider ~= nil then
        local v = e.slider
        if type(v) == "string" then v = N.opt_get(v) end
        if type(v) == "function" then v = v() end
        d.slider, d.min, d.max, d.step = tonumber(v) or 0, e.min or 0, e.max or 1, e.step
      else
        local checked = e.checked
        if e.toggle then checked = N.opt_get(e.toggle) == true end
        if type(checked) == "function" then checked = checked() end
        d.checked = checked or nil
        d.mixed = e.mixed
        if e.items then d.children = describe(it, e.items, ref .. ".", map, refresh) end
      end
      out[#out + 1] = d
    end
  end
  return out
end

local function touch(it)
  for _, x in pairs(items) do
    if x.pkg == it.pkg then mark(x) end
  end
end

local function run(it, fn, ...)
  local t = task.act(fn, ...)
  if t:done() then
    touch(it)
  else
    t.waiters[#t.waiters + 1] = function() touch(it) end
  end
  return t
end

local function act(it, mode, session)
  local sp = it.spec
  if mode == "panel" and sp.panel then
    if it.app then view.unmount(it.app) end
    local V = wrap(it, sp.panel)
    it.app = view.mount(V, it)
    return { panel = it.app._id }
  end
  if not sp.menu then return {} end
  unmount(it)
  it.map, it.menu_session, it.menu_pending = {}, session, nil
  local m = describe(it, sp.menu, "", it.map)
  return #m > 0 and { menu = m } or {}
end

zwei._rpc["bar.click"] = function(a)
  local it = items[a.id]
  if not it or not enabled(it) then return {} end
  local sp = it.spec
  local right = a.button == "right"
  local h = sp.click
  if right then h = sp.right end
  if a.force then h = sp.panel and "panel" or "menu" end
  if h == nil then h = (right and sp.menu) and "menu" or (sp.panel and "panel" or "menu") end
  if type(h) == "function" then
    local t = run(it, h, it, a)
    local r = t:done() and t.result and t.result[1]
    if r ~= "menu" and r ~= "panel" then return { handled = true } end
    h = r
  end
  return act(it, h, a.session)
end

zwei._rpc["bar.menu"] = function(a)
  local it = items[a.id]
  if not it or not enabled(it) or it.menu_session ~= a.session or not it.spec.menu or #it.views > 0 then return {} end
  local pending = {}
  local menu = describe(it, it.spec.menu, "", pending, true)
  it.menu_pending = pending
  return { menu = menu }
end

zwei._rpc["bar.menu.commit"] = function(a)
  local it = items[a.id]
  if not it or it.menu_session ~= a.session or not it.menu_pending then return false end
  if a.accept then it.map = it.menu_pending end
  it.menu_pending = nil
  return true
end

zwei._rpc["bar.pick"] = function(a)
  local it = items[a.id]
  local e = it and it.menu_session == a.session and it.map and it.map[a.ref]
  if not e or not enabled(it) or zwei.has.why(e) then return end
  if e.toggle then zwei.option.set(e.toggle, not N.opt_get(e.toggle)) end
  if e.run then
    run(it, e.run, e, it)
  else
    touch(it)
  end
end

zwei._rpc["bar.slide"] = function(a)
  local it = items[a.id]
  local e = it and it.menu_session == a.session and it.map and it.map[a.ref]
  if not e or e.slider == nil or zwei.has.why(e) or not enabled(it) then return end
  local value = tonumber(a.value)
  if not value or not (value >= (e.min or 0) and value <= (e.max or 1)) then return end
  if type(e.slider) == "string" then zwei.option.set(e.slider, value) end
  if e.on then run(it, e.on, value, it) end
end

zwei._rpc["bar.closed"] = function(a)
  local it = items[a.id]
  if not it then return end
  if a.panel and it.app then
    view.unmount(it.app)
    it.app = nil
  end
  if a.menu and it.menu_session == a.session then
    it.map, it.menu_session, it.menu_pending = nil, nil, nil
    unmount(it)
  end
  mark(it)
end

zwei._rpc["bar.scroll"] = function(a)
  local it = items[a.id]
  if it and enabled(it) and it.spec.scroll then run(it, it.spec.scroll, a.dy, it) end
end

zwei._rpc["bar.visible"] = function(a)
  local it = items[a.id]
  if it and it.key then zwei.option.set(it.key, a.on and true or false) end
end

view.target("bar", function(rest, w, h)
  local id, frame = rest:match("^(.-):(%-?%d+)$")
  local it = items[id or rest]
  if not it or not it.spec.draw then return false end
  local now = N.now()
  it.t, it.frame, it.pulse = now, frame and tonumber(frame) >= 0 and tonumber(frame) or nil, nil
  if it.pulse_at then
    local p = (now - it.pulse_at) / it.pulse_len
    if p < 1 then
      it.pulse = p
    else
      it.pulse_at = nil
    end
  end
  local more = call(it, it.spec.draw, w, h, it)
  local anim = it.s and field(it, it.s, "animate")
  return more == true or it.pulse ~= nil or (anim ~= nil and anim ~= false)
end)

zwei.on("zwei.ready", function()
  ready = true
  table.sort(queue, function(a, b) return (a.spec.order or 500) > (b.spec.order or 500) end)
  for _, it in ipairs(queue) do
    apply(it)
  end
  queue = {}
end)

local function reset_clock()
  for e in pairs(buckets) do
    local b = buckets[e]
    if b.timer then
      N.timer_cancel(b.timer)
      b.timer = nil
    end
    for it in pairs(b.items) do
      dirty[it] = true
    end
    arm(e)
  end
  flush()
end
zwei.on("sys.wake", reset_clock)
zwei.on("sys.clock", reset_clock)

M.Item, M._flush = Item, flush
return M
