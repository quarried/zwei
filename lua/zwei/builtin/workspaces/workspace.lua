local ICON <const> = "symbol:square.grid.2x2"
local KEY <const> = "workspaces.saved"
local M = {}

function M.link(value)
  if type(value) ~= "string" or value:find("%c") then return end
  local url = zwei.url.full(value, true)
  if not url or url:find("%s") or url:find("\\", 1, true) then return end
  local host = url:lower():match("^https?://([^/?#]+)")
  if host and not host:find("@", 1, true) then return url end
end

local function target(value)
  if type(value) ~= "string" or value:find("%c") then return end
  if value:sub(1, 1) == "/" or value:sub(1, 2) == "~/" then return value end
  return M.link(value)
end

function M.describe(value)
  value = target(value)
  if not value then
    return {
      title = "Invalid item",
      subtitle = "Remove it or edit the website",
      icon = "symbol:exclamationmark.triangle",
    }
  end
  if value:sub(1, 1) == "/" or value:sub(1, 2) == "~/" then
    local app = value:lower():match("%.app$")
    local path = zwei.path.expand(value)
    return {
      title = app and zwei.path.stem(path) or zwei.path.base(path),
      path = value,
      subtitle = zwei.path.short(path),
      icon = (app and "app:" or "file:") .. path,
    }
  end
  return { title = value:match("^.-://([^/?#]+)"), path = value, subtitle = value, icon = "symbol:globe" }
end

local function available(entry)
  if type(entry) ~= "table" or type(entry.name) ~= "string" or type(entry.targets) ~= "table" then return false end
  for _, v in ipairs(entry.targets) do
    if type(v) ~= "string" then return false end
  end
  return #entry.targets > 0
end

local function current(id, previous)
  local all = zwei.opt.workspaces.saved
  if id then
    local entry = all[id]
    local same = available(entry) and entry.name == previous.name and #entry.targets == #previous.targets
    if same then
      for i, value in ipairs(previous.targets) do
        if entry.targets[i] ~= value then
          same = false
          break
        end
      end
    end
    if not same then zwei.fail("This workspace changed. Open it again.") end
  end
  return all
end

function M.save(id, previous, name, targets)
  local all = current(id, previous)
  name = zwei.str.trim(name)
  if name == "" or name:find("%c") then zwei.fail("Enter a workspace name") end
  if #targets == 0 then zwei.fail("Add an app, file, folder or link") end
  for other, entry in pairs(all) do
    if id ~= other and available(entry) and entry.name:lower() == name:lower() then
      zwei.fail("This name is already in use")
    end
  end
  local list = {}
  for _, value in ipairs(targets) do
    local dest = target(value)
    if not dest then zwei.fail("Use a file path or a web link without sign-in details") end
    list[#list + 1] = dest
  end
  id = id or zwei.str.uuid()
  all[id] = { name = name, targets = zwei.tbl.uniq(list) }
  zwei.option.set(KEY, all)
  return id
end

local function remove(id, previous)
  if not zwei.confirm("Delete “" .. previous.name .. "”?", { ok = "Delete", danger = true }) then return end
  local all = current(id, previous)
  all[id] = nil
  require("zwei.builtin.zwei.personal").retarget("workspace:" .. id, nil, { [KEY] = all })
  zwei.toast("Workspace deleted")
end

local function destinations(entry)
  local rows, names = {}, {}
  for _, value in ipairs(entry.targets) do
    local row = M.describe(value)
    rows[#rows + 1], names[#names + 1] = row, row.title
  end
  return rows, table.concat(names, " · ")
end

local function open(value, background)
  local dest = target(value)
  if not dest then return false end
  if zwei.headless then return zwei.open(dest, { background = background }) end
  return zwei.win._host("open", { target = dest, background = background }) == true
end

local function launch(id, entry)
  current(id, entry)
  local order, focus = entry.targets, zwei.opt.workspaces.focus
  local last = focus == "First" and 1 or focus == "Last" and #order or 0
  local failed = {}
  local function visit(i)
    if not open(order[i], i ~= last) then failed[#failed + 1] = M.describe(order[i]).title end
  end
  if zwei.visible() then zwei.hide() end
  for i = 1, #order do
    if i ~= last then visit(i) end
  end
  if last > 0 then visit(last) end
  if #failed > 0 then
    local more = #failed > 1 and " and " .. (#failed - 1) .. " more" or ""
    zwei.fail("Couldn’t open " .. failed[1] .. more .. ". Edit the workspace to update it.")
  end
end

local function inspect(id, entry)
  local rows = destinations(entry)
  for _, row in ipairs(rows) do
    row.action = "Open Only"
    if not row.path then row.disabled = row.subtitle end
    row.run = function()
      current(id, entry)
      if not open(row.path, false) then zwei.fail("Couldn’t open this item. Edit the workspace to update it.") end
    end
  end
  zwei.push { title = entry.name, icon = ICON, placeholder = "Open a single item", items = rows }
end

function M.items(saved)
  local out = {}
  for id, entry in pairs(saved) do
    if available(entry) then
      local rows, subtitle = destinations(entry)
      local function edit() M.edit(id, entry) end
      local function browse() inspect(id, entry) end
      out[#out + 1] = {
        id = "workspace:" .. id,
        title = entry.name,
        icon = ICON,
        subtitle = subtitle,
        keywords = { "workspace", subtitle },
        action = "Open All",
        run = function() launch(id, entry) end,
        preview = { title = entry.name, icon = ICON, list = rows },
        drill = browse,
        drill_title = "Show Items",
        actions = {
          { "Edit Workspace…", key = "cmd+e", icon = "symbol:pencil", run = edit },
          {
            "Duplicate Workspace…",
            icon = "symbol:plus.square.on.square",
            run = function() M.edit(nil, { name = entry.name .. " Copy", targets = entry.targets }) end,
          },
          {
            "Delete Workspace…",
            key = "cmd+delete",
            icon = "symbol:trash",
            keep_open = true,
            run = function() remove(id, entry) end,
          },
        },
      }
    end
  end
  return zwei.tbl.sort(out, "title")
end

function M.edit(id, entry, extra) return require("zwei.builtin.workspaces.editor").show(id, entry, extra) end

function M.running()
  local rows, seen = {}, {}
  local me = zwei.app.self()
  for _, app in ipairs(zwei.app.running()) do
    if app.path and app.path ~= me and not seen[app.path] then
      rows[#rows + 1] = M.describe(app.path)
      seen[app.path] = true
    end
  end
  if #rows == 0 then zwei.fail("No running apps to add") end
  local selected = zwei.pick(zwei.tbl.sort(rows, "title"), { title = "Choose Running Apps", multi = true, ok = "Add" })
  if selected and #selected > 0 then
    return zwei.tbl.map(selected, function(row) return row.path end)
  end
end

function M.capture()
  local targets = M.running()
  if targets then M.edit(nil, nil, targets) end
end

function M.add(values)
  local saved = zwei.opt.workspaces.saved
  local choices = {}
  for id, entry in pairs(saved) do
    if available(entry) then
      choices[#choices + 1] =
        { title = entry.name, subtitle = zwei.str.plural(#entry.targets, "item"), icon = ICON, key = id }
    end
  end
  if #choices == 0 then return M.edit(nil, nil, values) end
  table.insert(zwei.tbl.sort(choices, "title"), 1, { title = "New Workspace…", icon = "symbol:plus" })
  local selected = zwei.pick(choices, { title = "Add to Workspace", placeholder = "Choose a workspace" })
  if selected then M.edit(selected.key, saved[selected.key], values) end
end

return M
