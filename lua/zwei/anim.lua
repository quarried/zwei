local N <const> = _zwei_native

local M = {}
local active, retired = {}, 0
local tweens, springs = {}, {}
local last = N.now and N.now() or 0

local E <const> = {}
E.linear = function(t) return t end
E["in"] = function(t) return t * t * t end
E.out = function(t)
  t = 1 - t
  return 1 - t * t * t
end
E.inout = function(t) return t < 0.5 and 4 * t * t * t or 1 - (-2 * t + 2) ^ 3 / 2 end
E.back = function(t)
  local c = 1.70158
  t = t - 1
  return 1 + (c + 1) * t * t * t + c * t * t
end
E.bounce = function(t)
  local n, d = 7.5625, 2.75
  if t < 1 / d then return n * t * t end
  if t < 2 / d then
    t = t - 1.5 / d
    return n * t * t + 0.75
  end
  if t < 2.5 / d then
    t = t - 2.25 / d
    return n * t * t + 0.9375
  end
  t = t - 2.625 / d
  return n * t * t + 0.984375
end
E.elastic = function(t)
  if t == 0 or t == 1 then return t end
  return 2 ^ (-10 * t) * math.sin((t * 10 - 0.75) * (2 * math.pi / 3)) + 1
end

M.eases = E

function M.ease(name, t) return (E[name] or E.out)(math.max(0, math.min(1, t))) end

local function motion()
  if not zwei.headless and N.host("ui.reduceMotion", {}) then return 0 end
  local ok, v = pcall(N.opt_get, "appearance.motion")
  return ok and v or 1
end

local Tween = {}
Tween.__index = Tween

local function finite(v) return type(v) == "number" and v > -math.huge and v < math.huge end

local function compact()
  if retired * 2 < #active or retired == 0 then return end
  local live = {}
  for _, tw in ipairs(active) do
    if tw then
      tw.index = #live + 1
      live[tw.index] = tw
    end
  end
  active, retired = live, 0
end

function Tween:stop()
  if self.finished then return end
  self.finished = true
  active[self.index], retired = false, retired + 1
  local group = tweens[self.obj]
  group[self] = nil
  if not next(group) then tweens[self.obj] = nil end
  return self
end

function M.stop(obj)
  springs[obj] = nil
  if tweens[obj] then
    for tw in pairs(tweens[obj]) do
      tw:stop()
    end
  end
end

local function replace(obj, to)
  local done
  if tweens[obj] then
    for tw in pairs(tweens[obj]) do
      for k in pairs(to) do
        tw.to[k], tw.from[k] = nil, nil
      end
      if not next(tw.to) then
        tw:stop()
        if tw.on_done then
          done = done or {}
          done[#done + 1] = tw.on_done
        end
      end
    end
  end
  return done
end

function M.tween(obj, to, secs, ease)
  secs = (secs or 0.25) * motion()
  assert(finite(secs), "anim.tween: use a finite duration")
  local tw = setmetatable({
    obj = obj,
    to = {},
    from = {},
    t0 = N.now(),
    secs = secs,
    ease = type(ease) == "function" and ease or E[ease or "out"] or E.out,
  }, Tween)
  for k, v in pairs(to) do
    if not finite(v) then error("anim.tween: " .. tostring(k) .. " must animate to a finite number", 2) end
    local from = tonumber(obj[k])
    tw.to[k], tw.from[k] = v, finite(from) and from or v
  end
  local done = replace(obj, to)
  local group = springs[obj]
  if group then
    for k in pairs(to) do
      group[k] = nil
    end
    if not next(group) then springs[obj] = nil end
  end
  if secs <= 0 or not next(tw.to) then
    for k, v in pairs(to) do
      obj[k] = v
    end
    tw.finished = true
  else
    compact()
    tw.index = #active + 1
    active[tw.index] = tw
    tweens[obj] = tweens[obj] or {}
    tweens[obj][tw] = true
    N.host("ui.redraw", {})
  end
  if done then
    for _, fn in ipairs(done) do
      zwei.go(fn)
    end
  end
  return tw
end

function Tween:done(fn)
  if self.finished then
    zwei.go(fn)
  else
    self.on_done = zwei._task.bind(fn)
  end
  return self
end

function M.spring(obj, to, o)
  o = o or {}
  local stiffness, damping = o.stiffness or 260, o.damping or 26
  assert(
    finite(stiffness) and stiffness > 0 and finite(damping) and damping >= 0,
    "anim.spring: check stiffness and damping"
  )
  for k, v in pairs(to) do
    if not finite(v) then error("anim.spring: " .. tostring(k) .. " must animate to a finite number", 2) end
  end
  local done = replace(obj, to)
  local instant = motion() <= 0
  local group = springs[obj] or {}
  for k, v in pairs(to) do
    if instant then
      obj[k], group[k] = v, nil
    else
      local s = group[k] or { v = 0 }
      s.target, s.stiffness, s.damping = v, stiffness, damping
      group[k] = s
    end
  end
  springs[obj] = next(group) and group or nil
  N.host("ui.redraw", {})
  if done then
    for _, fn in ipairs(done) do
      zwei.go(fn)
    end
  end
end

function M.after(secs, fn) return zwei.timer.after(secs * motion(), fn) end

function M.tick()
  local now = N.now()
  local dt = math.min(0.05, now - last)
  last = now
  local frame = active
  for i = 1, #frame do
    local tw = frame[i]
    if tw and not tw.finished then
      local p = math.max(0, math.min(1, (now - tw.t0) / tw.secs))
      local ok, e = pcall(tw.ease, p)
      if not ok or not finite(e) then e = p end
      if not tw.finished then
        for k, to in pairs(tw.to) do
          local from = tw.from[k]
          local value = from + (to - from) * e
          tw.obj[k] = p < 1 and finite(value) and value or to
        end
        if p >= 1 then
          tw:stop()
          if tw.on_done then zwei.go(tw.on_done) end
        end
      end
    end
  end
  compact()
  local h = dt / 4
  for obj, group in pairs(springs) do
    for key, s in pairs(group) do
      local x = finite(obj[key]) and obj[key] or s.target
      for _ = 1, 4 do
        local a = -s.stiffness * (x - s.target) - s.damping * s.v
        s.v = s.v + a * h
        x = x + s.v * h
      end
      if not finite(x) or math.abs(x - s.target) < 0.01 and math.abs(s.v) < 0.01 then
        x = s.target
        group[key] = nil
      end
      obj[key] = x
    end
    if not next(group) then springs[obj] = nil end
  end
end

function M.busy() return #active > retired or next(springs) ~= nil end

return M
