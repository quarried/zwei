local M = {}
local labels <const> = { opened = "Recent Files", recent = "Recent Folders" }

local function limit(key) return math.floor(key == "opened" and zwei.opt.files.recent_files or zwei.opt.files.recent) end

function M.list(key)
  local list = zwei.store("files")[key]
  return type(list) == "table" and list or {}
end

function M.remember(key, path)
  local cap = limit(key)
  if cap == 0 then return end
  local list = { path }
  for _, p in ipairs(M.list(key)) do
    if p ~= path and #list < cap then list[#list + 1] = p end
  end
  zwei.store("files")[key] = list
  zwei.refresh("files:commands")
end

function M.trim()
  local keep
  for key in pairs(labels) do
    local list, cap = M.list(key), limit(key)
    if #list > cap then
      keep = keep or zwei.tbl.merge({}, zwei.store("files"))
      keep[key] = cap > 0 and zwei.tbl.slice(list, 1, cap) or nil
    end
  end
  if keep then
    local ok, err = zwei.store._erase("files", keep)
    if not ok then _zwei_native.report("Files", err) end
  end
end

local function forget(key, path)
  local keep = zwei.tbl.merge({}, zwei.store("files"))
  keep[key] = path and zwei.tbl.filter(M.list(key), function(p) return p ~= path end) or nil
  local ok, err = zwei.store._erase("files", keep)
  if not ok then error(err, 0) end
  if not path then zwei.toast(key == "opened" and "Recent files cleared" or "Recent folders cleared") end
  zwei.refresh()
  return false
end

function M.clear(key)
  return {
    "Clear " .. labels[key],
    icon = "symbol:clock.arrow.circlepath",
    when = function() return #M.list(key) > 0 end,
    run = function() return forget(key) end,
  }
end

function M.actions(row, key)
  local actions = row.actions
  row.actions = function()
    local list = actions()
    list[#list + 1] = "-"
    list[#list + 1] = {
      "Remove from " .. labels[key],
      icon = "symbol:minus.circle",
      run = function() return forget(key, row.file) end,
    }
    list[#list + 1] = M.clear(key)
    return list
  end
end

return M
