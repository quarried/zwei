local N <const> = _zwei_native

local M = {}
local Hold = {}
Hold.__index = Hold
local live <const> = {}

function M.hold(kind, reason)
  local ok, id = pcall(N.power_hold, kind, reason or "Zwei")
  if not ok then return nil, id end
  local h = setmetatable({ id = id, kind = kind, reason = reason }, Hold)
  live[id] = h
  return h
end

function Hold:release()
  if not self.id then return end
  N.power_release(self.id)
  live[self.id] = nil
  self.id = nil
end

function M.poke(reason) return N.power_poke(reason or "Zwei") end

function M.holds()
  local out = {}
  for _, h in pairs(live) do
    out[#out + 1] = h
  end
  return out
end

function M.source()
  local r = N.proc_run_sync({ "pmset", "-g", "ps" }, {})
  return r.stdout:find("AC Power", 1, true) and "ac" or "battery"
end

function M.nosleep(on, cb, guard)
  local r = N.proc_run_sync({ "/usr/bin/pmset", "-g" }, {})
  if not r.ok then
    local err = zwei.str.trim(r.stderr or "")
    if err == "" then err = "Could not read sleep settings" end
    if cb then
      cb(nil, err)
      return
    end
    return nil, err
  end
  local cur = r.stdout:match("SleepDisabled%s+(%d)") == "1"
  if on == nil then return cur end
  if on == cur then
    if cb then
      cb(true)
      return
    end
    return true
  end
  local cmd = "/usr/bin/pmset -a disablesleep " .. (on and 1 or 0)
  if on and guard then
    local exists = "/bin/test -f " .. zwei.str.shell(guard)
    cmd = exists .. " && " .. cmd .. " && (" .. exists .. " || /usr/bin/pmset -a disablesleep 0)"
  end
  return zwei.sys.admin(cmd, cb)
end

return M
