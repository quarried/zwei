local app, path = zwei.app, zwei.path
local N <const> = _zwei_native

local function open(target, opts)
  local opened, err = app.open(target, opts)
  if not opened then error(err or "Could not open application", 0) end
end

local function controls(a, live, multiple)
  local function perform(action, arg)
    if not live or live.path ~= a.path or not live[action](live, arg) then
      zwei.refresh("apps")
      error("The app may have closed or restarted. Try again.", 0)
    end
    zwei.refresh("apps")
  end
  local list = {}
  if multiple then
    list[1] = { "Switch to This Instance", icon = "symbol:macwindow", run = function() perform("focus") end }
  end
  local disabled = not live and "Not running"
  local hidden = live and live.hidden
  list[#list + 1] = {
    hidden and "Show" or "Hide",
    key = not multiple and "cmd+h" or nil,
    icon = hidden and "symbol:eye" or "symbol:eye.slash",
    disabled = disabled,
    run = function() perform(hidden and "show" or "hide") end,
  }
  list[#list + 1] = {
    "Quit",
    key = not multiple and "cmd+q" or nil,
    icon = "symbol:xmark.circle",
    disabled = disabled,
    run = function() perform("quit") end,
  }
  list[#list + 1] = {
    "Force Quit",
    key = not multiple and "cmd+alt+q" or nil,
    icon = "symbol:bolt.circle",
    disabled = disabled,
    run = function()
      local name = a.name .. (multiple and (" (PID " .. live.pid .. ")") or "")
      if not zwei.confirm("Force quit " .. name .. "?", { ok = "Force Quit", default = "cancel", danger = true }) then
        return false
      end
      perform("quit", true)
    end,
  }
  return list
end

local function actions(a, instances)
  local list = {
    {
      "Show in Finder",
      key = "cmd+enter",
      icon = "symbol:folder",
      run = function()
        if not zwei.open(a.path, { reveal = true }) then error("Could not find " .. a.name, 0) end
      end,
    },
    {
      "Copy Path",
      key = "cmd+shift+c",
      icon = "symbol:doc.on.doc",
      run = function() zwei.clip.copy(a.path, { toast = "path" }) end,
    },
    { "Open New Instance", icon = "symbol:plus.square.on.square", run = function() open(a.path, { new = true }) end },
    "-",
  }
  if instances and #instances > 1 then
    for _, live in ipairs(instances) do
      local state = live.active and " · Active" or live.hidden and " · Hidden" or ""
      list[#list + 1] = {
        a.name .. " · PID " .. live.pid .. state,
        icon = "symbol:macwindow",
        items = controls(a, live, true),
      }
    end
  else
    for _, action in ipairs(controls(a, instances and instances[1])) do
      list[#list + 1] = action
    end
  end
  list[#list + 1] = "-"
  list[#list + 1] = {
    "Hide from Search",
    icon = "symbol:eye.slash",
    keep_open = true,
    _manage = true,
    run = function()
      zwei.option.toggle("apps.exclude", a.path, true)
      zwei.toast("Hidden from search · Restore in Search settings")
    end,
  }
  return list
end

local extra = {}
local SKIP <const> = {
  "%.app/",
  "^/System/",
  "/Library/",
  "/%.",
  "/Cellar/",
  "/Caskroom/",
  "/gems/",
  "/node_modules/",
  "/DerivedData/",
  "/build/",
  "/target/",
  "/Developer/",
  "/Xcode%.app/",
  "/%.Trash/",
  "/Volumes/",
}

local function same(a, b)
  if #a ~= #b then return false end
  for i, x in ipairs(a) do
    if x.path ~= b[i].path or x.name ~= b[i].name then return false end
  end
  return true
end

local function scan()
  local r = zwei.proc.run(
    { "/usr/bin/mdfind", "-0", "kMDItemContentType == 'com.apple.application-bundle'" },
    { timeout = 8 }
  )
  if not r.ok then return true end
  local known, paths, found = {}, {}, {}
  for _, a in ipairs(app.list()) do
    known[a.path], known[a._real or a.path] = true, true
  end
  for p in r.stdout:gmatch("[^%z]+") do
    local ok = not known[p] and p:lower():match("%.app$")
    for _, pat in ipairs(SKIP) do
      if ok and p:find(pat) then ok = false end
    end
    if ok then
      known[p] = true
      paths[#paths + 1] = p
    end
  end
  local valid = #paths > 0 and zwei.worker("zwei.builtin.files.scan", { apps = paths }) or {}
  table.sort(valid)
  for _, p in ipairs(valid) do
    found[#found + 1] = { name = path.stem(p):gsub("%.localized$", ""), path = p }
  end
  if not same(found, extra) then
    extra = found
    zwei.refresh("apps")
  end
  return true
end

local function sweep() zwei.go(zwei.store.cache, "apps.sweep", 300, scan, { mem = true }) end

local exclusions_cache

local function exclusions()
  local list = zwei.opt.apps and zwei.opt.apps.exclude or {}
  local gen, key = N.apps_gen(), table.concat(list, "\0")
  if exclusions_cache and exclusions_cache.gen == gen and exclusions_cache.key == key then
    return exclusions_cache.hidden, exclusions_cache.count
  end
  local hidden, count = {}, 0
  local function hide(name)
    name = name:lower()
    if not hidden[name] then
      hidden[name], count = true, count + 1
    end
  end
  for _, name in ipairs(list) do
    hide(name)
    if not zwei.headless and name:match("^[%w_-]+%.[%w_.-]+$") then
      for _, p in ipairs(N.host("app.paths", { id = name }) or {}) do
        hide(p)
      end
    end
  end
  exclusions_cache = { gen = gen, key = key, hidden = hidden, count = count }
  return hidden, count
end

local function items()
  local o = zwei.opt.apps
  if o.spotlight then sweep() end
  local exclude = exclusions()
  local paths, marks = o.paths, o.show_running
  local out = {}
  local pkg <const> = require "zwei.pkg"
  local alias, shortcuts = pkg.aliases(), pkg._shortcuts()
  local all, seen, live = {}, {}, {}
  local running = app.running()
  for _, a in ipairs(running) do
    if a.path and a.path ~= "" then
      local copies = live[a.path] or {}
      copies[#copies + 1] = a
      live[a.path] = copies
    end
  end
  local function include(a)
    local p = a.path
    if seen[p] then return end
    seen[p] = true
    all[#all + 1] = a
  end
  for _, a in ipairs(app.list()) do
    if not (a._real and live[a._real] and not live[a.path]) then include(a) end
  end
  if o.spotlight then
    for _, a in ipairs(extra) do
      include(a)
    end
  end
  for _, a in ipairs(running) do
    if a.path and live[a.path] and live[a.path][1] == a then
      include { name = a.name and a.name ~= "" and a.name or path.stem(a.path), path = a.path }
    end
  end
  local counts = {}
  for _, a in ipairs(all) do
    counts[a.name:lower()] = (counts[a.name:lower()] or 0) + 1
  end
  for _, a in ipairs(all) do
    local instances = live[a.path]
    local id = a.id or (instances and instances[1].id)
    if
      not exclude[a.name:lower()]
      and not exclude[path.base(a.path):lower()]
      and not exclude[a.path:lower()]
      and not (a._real and exclude[a._real:lower()])
      and not (id and exclude[id:lower()])
    then
      out[#out + 1] = {
        title = a.name,
        id = a.path,
        icon = "app:" .. a.path,
        file = a.path,
        subtitle = (paths or counts[a.name:lower()] > 1) and path.short(path.dir(a.path)) or nil,
        mark = instances and marks and "running" or nil,
        shortcut = shortcuts[a.path],
        score = instances and o.running_boost or nil,
        alias = pkg._aliases(alias[a.path:lower()], id and alias[id:lower()], alias[a.name:lower()]),
        run = function() open(a.path) end,
        actions = function() return actions(a, instances) end,
      }
    end
  end
  return out
end

local function menu_items(front)
  local out = {}
  for _, m in ipairs(front:menu()) do
    if m.enabled ~= false and m.path and #m.path > 0 then
      local prefix = table.concat(m.path, " › ", 1, #m.path - 1)
      out[#out + 1] = {
        title = m.title,
        id = table.concat(m.path, "\31"),
        subtitle = prefix,
        keywords = prefix,
        badge = m.key and zwei.key.display(m.key) or nil,
        icon = "app:" .. (front.path or ""),
        run = function()
          if not front:click(m.path) then error("This menu item is no longer available", 0) end
        end,
      }
    end
  end
  return out
end

return {
  _exclusions = exclusions,
  name = "apps",
  title = "Applications",
  icon = "symbol:square.grid.2x2",
  order = 10,
  weight = 1.2,
  options = {
    { "exclude", {}, type = "list", provider = "app_names", title = "Hidden Apps", group = "Results" },
    { "show_running", true, title = "Mark Running Apps", group = "Results" },
    { "paths", false, title = "Show Locations", group = "Results" },
    { "spotlight", true, title = "Find Additional Apps with Spotlight", group = "Results" },
    { "running_boost", 0, min = 0, max = 50, step = 5, title = "Running App Boost", group = "Results" },
  },
  sources = {
    { name = "apps", title = "Applications", icon = "symbol:app", weight = 1.25, ttl = 20, items = items },
  },
  commands = {
    {
      "Search Menu Items",
      icon = "symbol:filemenu.and.selection",
      keywords = { "menu", "command" },
      needs = { "perm:accessibility" },
      run = function()
        local target = app.front()
        if not target or target.path == app.self() then target = app.prev() end
        if not target then error("Switch to an app and try again", 0) end
        zwei.push {
          title = target.name .. " Menus",
          icon = target.icon,
          placeholder = "Search menus",
          items = function() return menu_items(target) end,
          empty = {
            icon = "filemenu.and.selection",
            title = "No Menu Items",
            subtitle = target.name .. " has no menus Zwei can read.",
          },
        }
      end,
    },
    {
      "Quit All Apps",
      icon = "symbol:xmark.rectangle",
      keywords = { "close" },
      run = function()
        if not zwei.confirm("Quit all apps?", { ok = "Quit All", danger = true }) then return end
        local me = app.self()
        local failed = {}
        for _, a in ipairs(app.running()) do
          if a.regular and a.path and a.path ~= me and a.id ~= "com.apple.finder" and not a:quit() then
            failed[#failed + 1] = a.name
          end
        end
        if #failed > 0 then error("Could not quit " .. table.concat(failed, ", "), 0) end
      end,
    },
  },
  actions = {
    {
      "Open With",
      accepts = { "files" },
      icon = "symbol:arrow.up.forward.app",
      run = function(p)
        local choices = {}
        for _, a in ipairs(items()) do
          choices[#choices + 1] = { id = a.id, title = a.title, subtitle = a.subtitle, icon = a.icon, value = a.file }
        end
        local choice =
          zwei.pick(choices, { title = "Open With", icon = "symbol:arrow.up.forward.app", placeholder = "Application" })
        if choice then open(choice.value, { files = p.files }) end
      end,
    },
  },
  setup = function()
    local function refresh()
      exclusions_cache = nil
      zwei.refresh("apps")
    end
    zwei.option.watch("apps", refresh)
    if zwei.headless then return end
    zwei.on("app.launch", refresh)
    zwei.on("app.quit", refresh)
    local function changed(paths)
      for _, p in ipairs(paths) do
        local lower = p:lower()
        if not lower:find(".app/", 1, true) or lower:match("%.app/contents/info%.plist$") then
          N.apps_rescan()
          return
        end
      end
    end
    local flags = { recursive = true, names = true, hidden = false }
    zwei.fs.watch("/Applications", changed, flags)
    local home_apps = path.expand("~/Applications")
    local watching
    local function watch_home_apps()
      local exists = zwei.fs.exists(home_apps)
      if exists and not watching then
        watching = zwei.fs.watch(home_apps, changed, flags)
        if watching._failed then watching = nil end
      elseif not exists and watching then
        watching:stop()
        watching = nil
      end
    end
    watch_home_apps()
    zwei.fs.watch(path.dir(home_apps), function(paths)
      for _, p in ipairs(paths) do
        if p == home_apps then
          watch_home_apps()
          N.apps_rescan()
          return
        end
      end
    end, { names = true, hidden = false })
    zwei.timer.every(60, function()
      watch_home_apps()
      N.apps_rescan()
    end)
  end,
}
