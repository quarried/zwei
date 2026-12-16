local N <const> = _zwei_native
local M = {}
local recent, limit = {}, 0

local function trim(n)
  limit = n
  while #recent > limit do
    table.remove(recent, 1)
  end
end

local function restore(text)
  if not zwei.visible() then
    zwei.show(text)
  else
    N.host("ui.search", { text = text })
  end
  return false
end

local function edit(a, prompt)
  if type(a) ~= "table" then return { error = "Choose a search to edit" } end
  local saved, old = zwei.opt.launcher.searches, a.old
  local stale = { error = "This search changed. Open it again." }
  if old ~= nil and (type(old) ~= "string" or type(a.previous) ~= "string" or saved[old] ~= a.previous) then
    return stale
  end
  local name
  if a.remove == true then
    if not old then return stale end
  else
    name = type(a.name) == "string" and zwei.str.trim(a.name) or ""
    if name == "" or type(a.text) ~= "string" or not a.text:find("%S") then
      return { error = "Enter a name and a query" }
    end
    if zwei.url._verification(name) or zwei.url._verification(a.text) then
      return { error = "Add verification codes in Passwords" }
    end
    if name ~= old and saved[name] ~= nil then
      if not prompt then return { error = "That name is in use. Choose another name." } end
      if not zwei.confirm("Replace “" .. name .. "”?", { ok = "Replace", danger = true, default = "cancel" }) then
        return
      end
      local current = zwei.opt.launcher.searches
      if current[name] ~= saved[name] or old and current[old] ~= a.previous then return stale end
      saved = current
    end
    saved[name] = a.text
  end
  if old and old ~= name then saved[old] = nil end
  require("zwei.builtin.zwei.personal").retarget(
    old and "search:" .. old,
    name and "search:" .. name,
    { ["launcher.searches"] = saved }
  )
  return { ok = true, name = name }
end

local function save(text, old)
  if zwei.url._verification(text) then zwei.fail("Add verification codes in Passwords") end
  local r = zwei.form(
    { { "Name", old, key = "name" }, { "Query", text, key = "text" } },
    { title = old and "Edit Saved Search" or "Save Search", icon = "symbol:bookmark", ok = "Save" }
  )
  if not r then return end
  local result = edit({ name = r.name, text = r.text, old = old, previous = text }, true)
  if not result then return end
  if result.error then zwei.fail(result.error) end
  zwei.toast("Saved “" .. result.name .. "”")
end

local function remove(name, text)
  if not zwei.confirm("Delete “" .. name .. "”?", { ok = "Delete", danger = true, default = "cancel" }) then
    return
  end
  local result = edit { old = name, previous = text, remove = true }
  if result.error then zwei.fail(result.error) end
end

local function saved()
  local out, searches = {}, zwei.opt.launcher.searches
  local names = zwei.tbl.keys(searches)
  for _, name in ipairs(names) do
    local text, id = searches[name], "search:" .. name
    if type(text) == "string" and text ~= "" then
      out[#out + 1] = {
        title = name,
        id = id,
        subtitle = text,
        icon = "symbol:bookmark",
        keywords = { "saved search", text },
        action = "Search",
        run = function() return restore(text) end,
        actions = {
          {
            "Edit Search…",
            icon = "symbol:pencil",
            key = "cmd+e",
            keep_open = true,
            run = function() save(text, name) end,
          },
          { "Copy Query", icon = "symbol:doc.on.doc", key = "cmd+c", run = function() zwei.clip.set(text) end },
          {
            "Delete Search…",
            icon = "symbol:trash",
            key = "cmd+delete",
            keep_open = true,
            run = function() remove(name, text) end,
          },
        },
      }
    end
  end
  return out
end

local function forget(text)
  local index = zwei.tbl.index(recent, text)
  if index then table.remove(recent, index) end
  N.refresh("search.history")
end

local function history()
  local out = {}
  for i = #recent, 1, -1 do
    local text = recent[i]
    out[#out + 1] = {
      title = text,
      id = text,
      icon = "symbol:clock.arrow.circlepath",
      action = "Search",
      run = function() return restore(text) end,
      actions = {
        {
          "Save Search…",
          key = "cmd+s",
          icon = "symbol:bookmark",
          keep_open = true,
          run = function() save(text) end,
        },
        { "Copy Query", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.set(text) end },
        {
          "Remove Search",
          key = "cmd+delete",
          icon = "symbol:minus.circle",
          keep_open = true,
          run = function() forget(text) end,
        },
        {
          "Clear Recent Searches…",
          icon = "symbol:trash",
          keep_open = true,
          run = function()
            if not zwei.confirm("Clear recent searches?", { ok = "Clear", danger = true }) then return end
            recent = {}
            N.refresh("search.history")
          end,
        },
      },
    }
  end
  return out
end

function M.history()
  zwei.push {
    title = "Recent Searches",
    placeholder = "Filter searches",
    source = "search.history",
    icon = "symbol:clock.arrow.circlepath",
    empty = {
      title = "No Recent Searches",
      icon = "clock",
      subtitle = limit > 0 and "Searches you use stay here until you reload or quit."
        or "Turn on Recent Searches in General settings.",
    },
  }
end

function M.saved()
  zwei.push {
    title = "Saved Searches",
    source = "search.saved",
    icon = "symbol:bookmark",
    empty = {
      title = "No Saved Searches",
      icon = "bookmark",
      subtitle = "Press ⌘S in the launcher to save a search.",
      action = { "New Search…", run = function() save("") end },
    },
  }
end

function M.pinned()
  if not zwei.pkg.enabled("files") or not zwei.opt.files.root or not N.source_eligible("files.root") then return {} end
  local paths = {}
  for _, key in ipairs(zwei.opt.launcher.favorites) do
    if key:sub(1, 1) == "/" and not key:lower():match("%.app$") then paths[#paths + 1] = key end
  end
  if #paths == 0 then return {} end
  local entries = zwei.worker("zwei.builtin.zwei.pins", paths)
  local out, browse = {}, require "zwei.builtin.files.browse"
  for _, f in ipairs(entries or {}) do
    out[#out + 1] = browse.item(f.path, f.dir)
  end
  return out
end

M.saved_items = saved
M.history_items = history

zwei._rpc["search.used"] = function(a)
  local q = a.text
  if limit == 0 or type(q) ~= "string" or q == "" or #q > 1024 or q:find("^[%s=>]") or zwei.url._verification(q) then
    return
  end
  local i = zwei.tbl.index(recent, q)
  if i == #recent then return end
  if i then table.remove(recent, i) end
  recent[#recent + 1] = q
  trim(limit)
  N.refresh("search.history")
end

zwei._rpc["search.recall"] = function(a) return { text = recent[#recent + 1 - a.offset] } end
zwei._rpc["search.history"] = M.history
zwei._rpc["search.save"] = function(a) zwei._task.act(save, a.text) end
zwei._rpc["search.edit"] = function(a) return edit(a) end

function M.setup()
  trim(zwei.opt.launcher.history)
  zwei.option.watch("launcher.history", function(n)
    trim(n)
    N.refresh("search.history")
  end)
  for _, key in ipairs { "launcher.favorites", "files.root", "search.disabled", "search.hidden" } do
    zwei.option.watch(key, function() N.refresh("files.pinned") end)
  end
  zwei.option.watch("launcher.searches", function() zwei.refresh("search.saved") end)
  local function rebind()
    if next(zwei.opt.launcher.shortcuts) then require("zwei.builtin.zwei.personal").bind() end
  end
  rebind()
  zwei.on("launcher.targets_changed", rebind)
  zwei.option.watch("launcher.shortcuts", function() require("zwei.builtin.zwei.personal").bind() end)
end

function zwei._launcher_actions(...) return require("zwei.builtin.zwei.personal").actions(...) end

for _, op in ipairs { "shortcut_check", "shortcut_choices" } do
  zwei._rpc["search." .. op] = function(a) return require("zwei.builtin.zwei.personal")[op](a) end
end

return M
