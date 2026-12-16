local scoped <const> = {}
local unwatch

local function active(key, app)
  if not key.app then return true end
  if not app then return false end
  local match = (app.name or ""):lower() == key.app or (app.id or ""):lower() == key.app or app.path == key.path
  return match ~= key.except
end

local function release(key)
  if key.handle then
    key.handle:off()
    key.handle = nil
  end
end

local function bind(key)
  key.handle = zwei.key.bind(key.chord, key.fire)
  if not key.handle.ok then
    release(key)
    return "Could not register " .. zwei.key.display(key.chord) .. ". Choose another shortcut."
  end
end

local function refresh()
  local app = zwei.app.front()
  for _, key in ipairs(scoped) do
    if not active(key, app) then
      release(key)
      key.failed = nil
    end
  end
  for _, key in ipairs(scoped) do
    if not key.handle and active(key, app) then
      local err = bind(key)
      if err and not key.failed then _zwei_native.report("workflow " .. key.name, err) end
      key.failed = err
    end
  end
end

return function(cfg, emit, flow)
  if zwei.headless or (cfg[1] or "") == "" then return end
  local key = { chord = cfg[1], name = flow.meta.name or "?", except = cfg.except == true }
  if cfg.app and cfg.app ~= "" then
    key.app, key.path = cfg.app:lower(), cfg.app
  end
  local input = cfg.input or "none"
  key.fire = zwei._task.bind(function()
    if not key.handle then return end
    local app = (key.app or input ~= "none") and zwei.app.front() or nil
    if not active(key, app) then return end
    local value
    if app and input ~= "none" then value = app[input == "app name" and "name" or "id"] end
    emit(value)
  end)
  if not key.app or active(key, zwei.app.front()) then
    local err = bind(key)
    if err then error(err, 0) end
  end
  if key.app then
    scoped[#scoped + 1] = key
    unwatch = unwatch or zwei.on("app.focus", refresh)
  end
  return function()
    release(key)
    if key.app then
      for i, other in ipairs(scoped) do
        if key == other then
          table.remove(scoped, i)
          break
        end
      end
      if #scoped == 0 and unwatch then
        unwatch()
        unwatch = nil
      end
    end
  end
end
