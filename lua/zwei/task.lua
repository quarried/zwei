local N <const> = _zwei_native

local M = { resumes = 0 }
local Task = {}
Task.__index = Task

local tasks <const>, callbacks <const> = {}, {}
local stopping = false

local function message(err)
  local ok, s = pcall(tostring, err)
  return ok and s or "Could not format a Lua error"
end

function M.traceback(err, level) return debug.traceback(message(err), level or 2) end

local function reset_owner(owner, ...)
  N.owner(owner)
  return ...
end

local function with_owner(t, fn, ...)
  local owner = N.owner()
  if owner ~= t.owner then N.owner(t.owner) end
  return reset_owner(owner, fn(...))
end

local function cancel_children(t)
  if t.children then
    local children = t.children
    t.children = nil
    for child in pairs(children) do
      child:cancel()
    end
  end
end

local function settle(t, ok, ...)
  if t.finished or coroutine.status(t.co) ~= "dead" then return end
  t.finished = true
  if t.parent then
    if t.parent.children then t.parent.children[t] = nil end
    t.parent = nil
  end
  cancel_children(t)
  if ok and not t.cancelled then
    t.result = table.pack(...)
  else
    t.err = t.cancelled and "cancelled" or (...) or message(...)
    if not ok then
      local trace = not t.cancelled and #t.waiters == 0 and debug.traceback(t.co, message(t.err))
      local owner = t.owner
      with_owner(t, coroutine.close, t.co)
      t.owner = owner
      if trace then
        if not t.act then
          N.report(t.owner, trace)
        elseif t.starting then
          t.trace = trace
        else
          M.fail(t.owner, t.err, trace)
        end
      end
    end
  end
  tasks[t.co] = nil
  local on_done, waiters = t.on_done, t.waiters
  t.on_done, t.waiters = nil, {}
  if stopping then return end
  if on_done then on_done() end
  M.notify(waiters)
end

local function step(t, ...) settle(t, with_owner(t, coroutine.resume, t.co, ...)) end

local function launch(parent, act, fn, ...)
  if stopping or (parent and parent.cancelled) then
    return setmetatable({ finished = true, cancelled = true, err = "cancelled" }, Task)
  end
  local t = setmetatable(
    { co = coroutine.create(fn), waiters = {}, owner = N.owner(), parent = parent, act = act, starting = act },
    Task
  )
  if parent then
    parent.children = parent.children or {}
    parent.children[t] = true
  end
  tasks[t.co] = t
  step(t, ...)
  t.starting = nil
  return t
end

function M.go(fn, ...) return launch(nil, false, fn, ...) end
function M.child(fn, ...) return launch(M.current(), false, fn, ...) end

function M.plain(err)
  local s = message(err)
  s = s:match("^(.-)\nstack traceback:") or s
  local bug = false
  while true do
    local rest = s:match('^%[string ".-"%]:%d+: (.*)$') or s:match("^[^%s:]+:%d+: (.*)$")
    if not rest then break end
    s, bug = rest, true
  end
  return s, bug
end

function M.fail(owner, err, trace)
  if select(2, M.plain(err)) then N.report(owner, trace) end
end

function M.act(fn, ...)
  local t = launch(nil, true, fn, ...)
  if t.trace then
    M.fail(t.owner, t.err, t.trace)
    t.trace = nil
  end
  return t
end

function M.current()
  local co, main = coroutine.running()
  if not main then return tasks[co] end
end

local scope <const> = {
  __close = function(s)
    if s.task then s.task.owner = s.previous end
    N.owner(s.previous)
  end,
}

function M.bind(fn, owner)
  if type(fn) ~= "function" then return fn end
  owner = owner or N.owner()
  if not owner then return fn end
  return function(...)
    local previous = N.owner()
    if previous == owner then return fn(...) end
    local t = M.current()
    local restore <close> = setmetatable({ task = t, previous = previous }, scope)
    if t then t.owner = owner end
    N.owner(owner)
    return fn(...)
  end
end

function M.suspend(start)
  local co, main = coroutine.running()
  local t = not main and tasks[co]
  if not t then error("can't wait here: wrap the call in zwei.go(function() ... end)", 3) end
  if t.cancelled then error("cancelled", 0) end
  local early, waiting, completed
  local abort = start(function(...)
    if completed or t.finished or t.cancelled or stopping then return end
    completed = true
    if waiting then
      M.resumes = M.resumes + 1
      t.abort = nil
      step(t, ...)
    else
      early = table.pack(...)
    end
  end)
  if t.cancelled or stopping then
    if abort and not completed then pcall(abort) end
    error("cancelled", 0)
  end
  if early then return table.unpack(early, 1, early.n) end
  t.abort, waiting = abort, true
  return coroutine.yield()
end

function M.call(start, cb)
  if not cb then return M.suspend(start) end
  if stopping then return { cancel = function() end } end
  local op, fn, abort = {}, M.tasked(cb)
  function op.cancel()
    local stop = abort
    callbacks[op], fn, abort = nil, nil, nil
    if stop then stop() end
  end
  callbacks[op] = true
  local ok, stop = pcall(start, function(...)
    local resume = fn
    callbacks[op], fn, abort = nil, nil, nil
    if resume then return resume(...) end
  end)
  if not ok then
    op.cancel()
    error(stop, 0)
  end
  if fn and type(stop) == "function" then abort = stop end
  return op
end

function M.wait(secs)
  return M.suspend(function(done)
    local id = N.timer(secs, false, done)
    return function() N.timer_cancel(id) end
  end)
end

function M.await(fn, ...)
  local args = table.pack(...)
  return M.suspend(function(done)
    args[args.n + 1] = done
    local cancel = fn(table.unpack(args, 1, args.n + 1))
    if type(cancel) == "function" then return cancel end
  end)
end

function Task:done() return self.finished == true end

function Task:cancel()
  if self.finished or self.cancelled then return end
  self.cancelled = true
  if self.abort then with_owner(self, pcall, self.abort) end
  self.abort = nil
  cancel_children(self)
  if coroutine.status(self.co) == "suspended" then with_owner(self, coroutine.close, self.co) end
  settle(self, false, "cancelled")
end

function M.cancel_all()
  stopping = true
  for op in pairs(callbacks) do
    pcall(op.cancel)
  end
  for _, t in pairs(tasks) do
    t:cancel()
  end
end

function M.subscribe(list, done)
  list[#list + 1] = done
  return function()
    if list.closed then return end
    for i, w in ipairs(list) do
      if w == done then
        table.remove(list, i)
        return
      end
    end
  end
end

function M.notify(list, ...)
  list.closed = true
  for _, w in ipairs(list) do
    local ok, err = xpcall(w, M.traceback, ...)
    if not ok then N.report(N.owner() or "task", err) end
  end
end

function Task:join()
  assert(self ~= M.current(), "a task cannot join itself")
  if not self.finished then M.suspend(function(done) return M.subscribe(self.waiters, done) end) end
  if self.err then return nil, self.err end
  return table.unpack(self.result, 1, self.result.n)
end

local function as_task(v) return getmetatable(v) == Task and v or M.child(v) end

function M.all(list)
  local out, errs = {}, {}
  local ts = {}
  for i, v in ipairs(list) do
    ts[i] = as_task(v)
  end
  for i, t in ipairs(ts) do
    local v = t:join()
    out[i] = v
    if t.err then errs[i] = t.err end
  end
  return out, next(errs) and errs or nil
end

function M.race(list)
  assert(#list > 0, "race needs at least one task")
  local ts = {}
  for i, v in ipairs(list) do
    assert(v ~= M.current(), "a task cannot race itself")
    ts[i] = as_task(v)
  end
  local winner = M.suspend(function(done)
    local drops = {}
    local function detach()
      for _, drop in ipairs(drops) do
        drop()
      end
    end
    for i, t in ipairs(ts) do
      if t.finished then
        detach()
        done(i)
        return
      end
      drops[i] = M.subscribe(t.waiters, function()
        detach()
        done(i)
      end)
    end
    return detach
  end)
  for _, t in ipairs(ts) do
    if t ~= ts[winner] then t:cancel() end
  end
  return ts[winner]:join(), winner
end

function M.timeout(secs, fn, ...)
  local work = M.child(fn, ...)
  local clock = M.child(M.wait, secs)
  local _, which = M.race { work, clock }
  if which == 2 then return nil, "timeout" end
  return work:join()
end

function M.tasked(fn, act)
  fn = M.bind(fn)
  return fn and function(...) return (act and M.act or M.go)(fn, ...) end
end

local running <const> = {}

function M.run(fn, ...)
  local t = launch(nil, true, fn, ...)
  if not t.finished then return false end
  if t.err then
    local msg, bug = M.plain(t.err)
    if bug and t.trace then N.report(t.owner, t.trace) end
    return true, false, msg
  end
  return true, table.unpack(t.result, 1, t.result.n)
end

local AUTOMATION <const> = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"

function M.error_row(err, owner)
  local msg, bug = M.plain(err)
  if bug then N.report(owner or "source", message(err)) end
  local row = { title = msg, icon = "symbol:exclamationmark.triangle", disabled = msg }
  if msg:find("Automation", 1, true) then
    row.action, row.fix = "Open Automation Settings", function() zwei.open(AUTOMATION) end
  end
  return row
end

local function guarded(fn, ...)
  local ok, r = xpcall(fn, M.traceback, ...)
  if ok then return r end
  local t = M.current()
  if t and t.cancelled then error(r, 0) end
  return { M.error_row(r, t and t.owner) }
end

function M.items(fn, set)
  M.go(function()
    local r = guarded(fn)
    set(type(r) == "table" and r or {})
  end)
end

function M.query(fn, text, ctx)
  local key <const> = ctx._client .. ":" .. ctx._source_uid
  local prev = running[key]
  if prev then prev:cancel() end
  local t <const> = M.go(function()
    local r = guarded(fn, text, ctx)
    if type(r) == "table" then ctx.set(r) end
  end)
  if not t.finished then
    running[key] = t
    t.on_done = function()
      if running[key] == t then running[key] = nil end
    end
  end
end

function M.cancel_query(uid, client)
  for slot = client or 0, client or 1 do
    local t = running[slot .. ":" .. uid]
    if t then t:cancel() end
  end
end

return M
