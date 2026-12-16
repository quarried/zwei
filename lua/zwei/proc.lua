local N <const> = _zwei_native
local task <const> = zwei._task

local M = { which = N.which, path = N.path }
local Proc = {}
Proc.__index = Proc

function M.run(cmd, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  return task.call(function(done)
    local id = N.proc_run(cmd, opts or {}, done)
    return function() N.proc_kill(id) end
  end, cb)
end

function M.sh(cmd, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  local check = opts and opts.check
  local function finish(r)
    if r.ok then return r.stdout:match("^.*%S") or "" end
    local err = r.stderr:match("^.*%S") or ""
    err = err ~= "" and err or ("exit " .. r.code)
    if check then error(err, 0) end
    return nil, err
  end
  if cb then
    return M.run(cmd, opts, function(r) cb(finish(r)) end)
  end
  if not task.current() then return finish(N.proc_run_sync(cmd, opts or {})) end
  return finish(M.run(cmd, opts))
end

function M.json(cmd, opts)
  opts = opts or {}
  local out, err = M.sh(cmd, opts)
  local v
  if out and opts.lines then
    v = {}
    for line in out:gmatch("[^\r\n]+") do
      v[#v + 1], err = zwei.json.decode(line)
      if err then break end
    end
  elseif out then
    if out == "" then return nil end
    v, err = zwei.json.decode(out)
  end
  if out and err then err = "unreadable output from " .. (type(cmd) == "table" and cmd[1] or cmd) .. ": " .. err end
  if err and opts.check then error(err, 0) end
  if err then return nil, err end
  return v
end

function M.spawn(cmd, opts)
  opts = opts or {}
  local p = setmetatable({}, Proc)
  local on_out, on_err, on_exit = task.tasked(opts.on_out), task.tasked(opts.on_err), task.tasked(opts.on_exit)
  p.id, p.pid = N.proc_spawn(cmd, opts, function(kind, data)
    if kind == "out" and on_out then
      on_out(data)
    elseif kind == "err" and on_err then
      on_err(data)
    elseif kind == "exit" then
      p.code = data
      if on_exit then on_exit(data) end
    end
  end)
  return p
end

function Proc:write(s) return N.proc_write(self.id, s) end
function Proc:kill(sig) return N.proc_kill(self.id, sig) end

local function snapshot(pid)
  local fields <const> = "pid=,pcpu=,rss=,lstart=,comm="
  local cmd = pid and { "/bin/ps", "-ww", "-p", tostring(pid), "-o", fields } or { "/bin/ps", "-awwxo", fields }
  local text, err = M.sh(cmd, { timeout = 4, env = { LC_ALL = "C" } })
  local out = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local id, cpu, rss, start, path =
      line:match("^%s*(%d+)%s+([%d.]+)%s+(%d+)%s+(%a+%s+%a+%s+%d+%s+[%d:]+%s+%d+)%s+(.+)$")
    if id and tonumber(id) > 1 and tonumber(cpu) then
      out[#out + 1] = {
        pid = tonumber(id),
        cpu = tonumber(cpu),
        mem = tonumber(rss) * 1024,
        start = start,
        name = path:match("([^/]+)$") or path,
        path = path,
      }
    end
  end
  return out, err
end

function M.list() return snapshot() end

function M.top(n)
  local list, err = M.list()
  table.sort(list, function(a, b) return a.cpu > b.cpu or (a.cpu == b.cpu and a.pid < b.pid) end)
  if n then
    for i = #list, math.max(0, math.floor(n)) + 1, -1 do
      list[i] = nil
    end
  end
  return list, err
end

function M.kill(pid, force, expected)
  if type(pid) ~= "number" or not math.tointeger(pid) or pid <= 1 or pid > 2147483647 then
    return nil, "Invalid process ID"
  end
  pid = math.tointeger(pid)
  if expected then
    local p = snapshot(pid)[1]
    if not p or expected.pid ~= p.pid or expected.start ~= p.start or expected.path ~= p.path then
      return nil, "Process changed or ended. Refresh and try again"
    end
  end
  local _, err = M.sh { "/bin/kill", force and "-9" or "-15", tostring(pid) }
  if err then return nil, err end
  return true
end

zwei.sh = M.sh

return M
