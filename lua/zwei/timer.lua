local N <const> = _zwei_native
local task <const> = zwei._task

local M = {}
local Timer = {}
Timer.__index = Timer

local function start(secs, every, fn)
  local t = setmetatable({ secs = secs, every = every, fn = task.bind(fn) }, Timer)
  t.id = N.timer(secs, every, task.tasked(t.fn))
  return t
end

function M.after(secs, fn) return start(secs, false, fn) end
function M.every(secs, fn) return start(secs, true, fn) end

function Timer:stop()
  if self.id then N.timer_cancel(self.id) end
  self.id = nil
end

function Timer:reset(secs)
  self:stop()
  self.secs = secs or self.secs
  self.id = N.timer(self.secs, self.every, task.tasked(self.fn))
end

local off
function M.wall()
  local m, wall = N.now(), os.time()
  if not off or math.abs(m + off - wall) > 1.5 then
    local t = not zwei.headless and N.host("bar", { op = "clock" })
    off = (type(t) == "number" and t or wall) - m
  end
  return m + off
end

local At = {}
At.__index = At

local function arm(t)
  if t.id then N.timer_cancel(t.id) end
  if not t.off then
    local function rearm()
      if t.id then arm(t) end
    end
    t.off, t.clock = zwei.on("sys.wake", rearm), zwei.on("sys.clock", rearm)
  end
  local id
  id = N.timer(math.max(0, t.at - M.wall()), false, function()
    if t.id ~= id then return end
    t.id = nil
    if t.at - M.wall() > 0.001 then return arm(t) end
    t:stop()
    task.act(t.fn)
  end)
  t.id = id
end

function M.at(unix, fn)
  local t = setmetatable({ at = unix, fn = task.bind(fn) }, At)
  arm(t)
  return t
end

function At:stop()
  if self.id then N.timer_cancel(self.id) end
  if self.off then
    self.off()
    self.clock()
  end
  self.id, self.off, self.clock = nil, nil, nil
end

function At:reset(unix)
  self.at = unix or self.at
  arm(self)
end

function M.debounce(secs, fn)
  local t
  return function(...)
    local args = table.pack(...)
    if t then t:stop() end
    t = M.after(secs, function()
      t = nil
      fn(table.unpack(args, 1, args.n))
    end)
  end
end

function M.throttle(secs, fn)
  local last = -math.huge
  return function(...)
    local now = N.now()
    if now - last >= secs then
      last = now
      return fn(...)
    end
  end
end

return M
