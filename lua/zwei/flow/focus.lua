local pending <const> = {}
local release <const> = { __close = function(req) pending[req.id] = nil end }

local function status()
  local current = zwei.bar.focus()
  if current.error or current.on == nil or (current.on and not current.mode) then
    error(current.error or "Check Focus access in System Settings", 0)
  end
  return current
end

local function set(id, on, shortcut)
  local owned = zwei.store("workflow-focus")
  if not on and not owned[id] then return end
  local before = status()
  if on and before.on then
    if owned[id] and owned[id] ~= before.mode then owned[id] = nil end
    return
  end
  if not on and (not before.on or before.mode ~= owned[id]) then
    owned[id] = nil
    return
  end
  local _, err = zwei.sys.focus(on, shortcut)
  if err then error(err, 0) end
  for i = 1, 10 do
    local now = status()
    if now.on == on then
      owned[id] = on and now.mode or nil
      return
    end
    if not on and now.mode ~= owned[id] then
      owned[id] = nil
      return
    end
    if i < 10 then zwei.wait(0.1) end
  end
  error("Couldn’t verify the change. Check Focus in Control Center.", 0)
end

return function(flow, on, shortcut)
  local id = (flow.path or flow.meta.name or "flow") .. "\n" .. (shortcut or "Set Focus")
  if pending[id] then
    pending[id].want = on
    return
  end
  local req <close> = setmetatable({ id = id, want = on }, release)
  pending[id] = req
  repeat
    local target = req.want
    set(id, target, shortcut)
  until target == req.want
end
