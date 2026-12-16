local N <const> = _zwei_native

local clicks <const>, order <const> = {}, {}
local M = {}

local function forget(id)
  local fn = clicks[id]
  clicks[id] = nil
  if fn then
    for i, key in ipairs(order) do
      if key == id then
        table.remove(order, i)
        break
      end
    end
  end
  return fn
end

local function remember(id, fn)
  forget(id)
  if not fn then return end
  order[#order + 1], clicks[id] = id, fn
  if #order > 50 then clicks[table.remove(order, 1)] = nil end
end

local function send(_, a)
  if type(a) == "string" then a = { body = a } end
  local id = a.id or ("zwei." .. zwei.str.uuid())
  local o = zwei.opt.notify
  if not o.enabled then return id end
  if a.sound == nil and o.sound ~= "" then a.sound = o.sound end
  if zwei.headless then
    N.proc_spawn({
      "osascript",
      "-e",
      "display notification " .. zwei.str.applescript(a.body or "") .. " with title " .. zwei.str.applescript(
        a.title or "Zwei"
      ),
    }, { detach = true }, function() end)
    return id
  end
  remember(id, zwei._task.bind(a.click))
  N.host(
    "notify",
    { id = id, title = a.title or "Zwei", body = a.body, sound = a.sound, subtitle = a.subtitle, actions = a.actions }
  )
  return id
end

function M.clear(id)
  if id then
    forget(id)
  else
    for _, key in ipairs(order) do
      clicks[key] = nil
    end
    for i = #order, 1, -1 do
      order[i] = nil
    end
  end
  N.host("notify.clear", { id = id })
end

zwei._rpc["notify.click"] = function(a)
  local fn = a.id and forget(a.id)
  if fn and not a.dismissed then zwei._task.act(fn, a.action ~= "" and a.action or nil) end
end

return setmetatable(M, { __call = send })
