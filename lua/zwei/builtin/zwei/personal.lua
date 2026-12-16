local N <const> = _zwei_native
local pkg <const> = require "zwei.pkg"
local M = {}

local function application(id) return id:sub(1, 1) == "/" and id:lower():match("%.app$") ~= nil end

local function named(id, cache)
  for _, set in pairs(pkg._targets) do
    if id:sub(1, #set.prefix) == set.prefix then
      if cache and cache[set] then return cache[set][id], set.owner end
      if cache then cache[set] = {} end
      for _, row in ipairs(set.items()) do
        if cache then
          cache[set][row.id] = row
        elseif row.id == id then
          return row, set.owner
        end
      end
      return cache and cache[set][id], set.owner
    end
  end
end

local function target(id, cache) return pkg.commands()[id] or application(id) or named(id, cache) end

local function launch(id)
  local command = pkg.commands()[id]
  if command then
    if command.spec.when and not command.spec.when() then
      zwei.fail(command.item.title .. " isn’t available right now")
    end
    local before = N.view_id()
    local ok, err = pkg.run(id)
    if not ok then zwei.fail(err or "Could not run " .. command.item.title) end
    if N.view_id() ~= before and not zwei.visible() then zwei.show() end
  elseif application(id) then
    if zwei.visible() then zwei.hide() end
    local app, err = zwei.app.open(id)
    if not app then zwei.fail(err or "Could not open " .. zwei.path.stem(id)) end
  else
    local row, owner = named(id)
    if not row or not row.run then zwei.fail("The target of this hotkey is no longer available") end
    local before = N.view_id()
    local result = zwei._task.bind(row.run, owner)(row)
    if N.view_id() ~= before and not zwei.visible() then zwei.show() end
    return result
  end
end

local bound = {}

function M.retarget(old, id, changes)
  changes = changes or {}
  if not old or old == id then return zwei.option._set_many(changes) end
  local list = zwei.opt.launcher.favorites
  local at = zwei.tbl.index(list, old)
  if at then
    local keep = id and not zwei.tbl.index(list, id)
    for i = #list, at, -1 do
      if list[i] == old then
        if i == at and keep then
          list[i] = id
        else
          table.remove(list, i)
        end
      end
    end
    changes["launcher.favorites"] = list
  end
  local shortcuts = zwei.opt.launcher.shortcuts
  if shortcuts[old] then
    if id and not shortcuts[id] then shortcuts[id] = shortcuts[old] end
    shortcuts[old] = nil
    changes["launcher.shortcuts"] = shortcuts
  end
  local aliases, changed = zwei.opt.launcher.aliases, false
  for k, target in pairs(aliases) do
    if target == old then
      aliases[k], changed = id, true
    end
  end
  if changed then changes["launcher.aliases"] = aliases end
  zwei.option._set_many(changes)
end

function M.shortcut_choices()
  local out = {}
  for id, c in pairs(pkg.commands()) do
    out[#out + 1] = { id = id, title = c.item.title }
  end
  for _, a in ipairs(zwei.app.list()) do
    out[#out + 1] = { id = a.path, title = a.name }
  end
  for _, set in pairs(pkg._targets) do
    for _, row in ipairs(set.items()) do
      out[#out + 1] = { id = row.id, title = row.title }
    end
  end
  table.sort(out, function(a, b) return a.title < b.title or (a.title == b.title and a.id < b.id) end)
  return out
end

function M.shortcut_check(a, cache)
  if a.key == "" then return { ok = true } end
  if type(a.id) ~= "string" or not target(a.id, cache) then return { error = "Choose an available item" } end
  local key = a.key
  if
    type(key) ~= "string" or not (key:find("cmd%+") or key:find("alt%+") or key:find("ctrl%+") or key:match("^f%d+$"))
  then
    return { error = "Use a function key or include Command, Control or Option" }
  end
  for id, other in pairs(zwei.opt.launcher.shortcuts) do
    if key == other and a.id ~= id then
      local e = pkg.commands()[id]
      return { error = "Already assigned to " .. (e and e.item.title or zwei.path.base(id)) }
    end
  end
  if key == zwei.opt.launcher.hotkey then return { error = "This hotkey opens Zwei" } end
  local current = bound[a.id]
  local why = N.host("key.check", { chord = key, id = current and current.id })
  if type(why) == "string" and why ~= "" then return { error = why } end
  return { ok = true }
end

function M.bind()
  if zwei.headless then return end
  local shortcuts, cache = zwei.opt.launcher.shortcuts, {}
  for id, binding in pairs(bound) do
    if shortcuts[id] ~= binding.chord or not target(id, cache) then
      binding:off()
      bound[id] = nil
    end
  end
  for _, id in ipairs(zwei.tbl.keys(shortcuts)) do
    local chord = shortcuts[id]
    if not bound[id] and chord ~= "" and target(id, cache) then
      local why = M.shortcut_check({ id = id, key = chord }, cache).error
      local binding = not why and zwei.key.bind(chord, function() launch(id) end)
      if binding and binding.ok then
        bound[id] = binding
      else
        if binding then binding:off() end
        N.report("Hotkeys", why or "Could not bind " .. zwei.key.display(chord))
      end
    end
  end
end

local function set_shortcut(id, title)
  local old = zwei.opt.launcher.shortcuts[id]
  local form = zwei.form({ { "Hotkey", old or "", key = "key", type = "hotkey" } }, { title = title, ok = "Save" })
  if not form or form.key == old then return end
  local why = M.shortcut_check { id = id, key = form.key }.error
  if why then zwei.fail(why) end
  local shortcuts = zwei.opt.launcher.shortcuts
  shortcuts[id] = form.key ~= "" and form.key or nil
  zwei.option.set("launcher.shortcuts", shortcuts)
  if shortcuts[id] and not bound[id] then
    shortcuts[id] = old
    zwei.option.set("launcher.shortcuts", shortcuts)
    zwei.fail("That hotkey is in use. Try another.")
  end
  zwei.toast(shortcuts[id] and "Hotkey saved" or "Hotkey removed")
end

local function alias_matches(target, id, title)
  local key = N.alias_key(target)
  return key == N.alias_key(id) or key == N.alias_key(title)
end

local function add_alias(id, title)
  local raw = zwei.ask("Alias for " .. title, { ok = "Save", placeholder = "Type a short alias" })
  if not raw then return end
  local name = zwei.str.trim(raw)
  if name == "" or name:find("[%s%c]") then zwei.fail("Choose a single word without spaces") end
  local key = N.alias_key(name)
  local aliases = zwei.opt.launcher.aliases
  for alias, target in pairs(aliases) do
    if N.alias_key(alias) == key then
      if
        not alias_matches(target, id, title)
        and not zwei.confirm(
          "Move “" .. alias .. "” from " .. target .. " to " .. title .. "?",
          { ok = "Move Alias", default = "cancel" }
        )
      then
        return
      end
      aliases[alias] = nil
    end
  end
  for _, e in pairs(pkg.commands()) do
    if e.item.id ~= id and e.aliases and e.aliases[key] then zwei.fail("Already used by " .. e.item.title) end
  end
  aliases[name] = id
  zwei.option.set("launcher.aliases", aliases)
  zwei.toast("Type “" .. name .. "” to find " .. title)
end

local function shift(id, by)
  local list = zwei.opt.launcher.favorites
  local i = zwei.tbl.index(list, id)
  if not i or not list[i + by] then return end
  list[i], list[i + by] = list[i + by], list[i]
  zwei.option.set("launcher.favorites", list)
end

function M.actions(item, source, id, raw, stable)
  local file = item.file == id and id:sub(1, 1) == "/" and not application(id)
  if not stable and not file then return end
  local title = item.title or item[1] or id
  local favorites = zwei.opt.launcher.favorites
  local at = zwei.tbl.index(favorites, id)
  local list = {}
  local function add(name, icon, key, run)
    list[#list + 1] = { name, icon = "symbol:" .. icon, key = key, run = run, keep_open = true, _manage = true }
  end
  add(at and "Remove from Favorites" or "Add to Favorites", at and "star.slash" or "star", "alt+cmd+f", function()
    local on = zwei.option.toggle("launcher.favorites", id, not at)
    zwei.toast(on and "Added to Favorites" or "Removed from Favorites")
  end)
  if at and at > 1 then add("Move Favorite Up", "arrow.up", "alt+cmd+up", function() shift(id, -1) end) end
  if at and at < #favorites then
    add("Move Favorite Down", "arrow.down", "alt+cmd+down", function() shift(id, 1) end)
  end
  local command = pkg.commands()[id]
  local app = source == "apps"
  local saved = pkg._targets[source]
  if command or app or saved or source:sub(1, 5) == "flow:" then
    add("Add Alias…", "character.cursor.ibeam", "ctrl+cmd+a", function() add_alias(id, title) end)
    local by = pkg.aliases()
    for _, alias in ipairs(pkg._aliases(by[id:lower()], by[title:lower()]) or {}) do
      add("Remove Alias “" .. alias .. "”", "minus.circle", nil, function()
        local aliases = zwei.opt.launcher.aliases
        if aliases[alias] and alias_matches(aliases[alias], id, title) then
          aliases[alias] = nil
          zwei.option.set("launcher.aliases", aliases)
          zwei.toast("Alias removed")
        end
      end)
    end
  end
  if command or app or saved then
    local key = pkg._shortcuts()[id]
    add(
      key and ("Change Hotkey · " .. zwei.key.display(key) .. "…") or "Set Hotkey…",
      "keyboard",
      "ctrl+cmd+h",
      function() set_shortcut(id, title) end
    )
  end
  if command then
    add("Copy Command Link", "link", nil, function()
      zwei.clip.set("zwei://run/" .. zwei.url.encode(id))
      zwei.toast("Copied command link")
    end)
  end
  if stable then
    add(
      "Forget Ranking for This Result",
      "arrow.counterclockwise",
      nil,
      function() zwei.toast(N.frecency_forget(raw) and "Ranking reset" or "No learned ranking") end
    )
  end
  return list
end

return M
