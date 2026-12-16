local N <const> = _zwei_native
local task <const> = zwei._task

local M = { actions = {}, _targets = {} }
local packages, order, commands, setups = {}, {}, {}, {}
local disabled = {}
local FEATURES <const> = {
  flowmenu = { owner = "flows", title = "Workflows Menu", needs = "host" },
  clipmenu = { owner = "clipboard", title = "Clipboard Menu", needs = "host" },
  nowplaying = { owner = "media", title = "Now Playing", needs = "host" },
  chrome = { owner = "browsers", title = "Google Chrome", needs = "browser:chrome" },
  battery = { owner = "monitor", title = "Battery", needs = "host" },
  focus = { owner = "monitor", title = "Focus", needs = "host" },
}
local FAMILY <const> = {}
for group, names in pairs {
  Search = { "zwei", "help", "apps", "files", "web", "calc", "text", "nl", "clipboard", "emoji", "workspaces" },
  System = { "windows", "system", "screenshot", "media", "monitor", "caffeine" },
  ["Time & Tasks"] = { "agenda", "notes", "pomodoro", "countdown", "worldclock", "fantastical", "todoist", "games" },
  ["App Integrations"] = { "kits", "browsers", "passwords", "finder", "preview", "discord" },
  ["Develop & Automate"] = { "develop", "agents", "flows", "iterm", "textmate" },
} do
  for _, n in ipairs(names) do
    FAMILY[n] = group
  end
end
local builtin = {}
local function feature(name)
  local f = FEATURES[name]
  if f and builtin[f.owner] then return f end
end

function M.feature_enabled(legacy) return not disabled[legacy] end

function M._feature_owner(legacy)
  local f = feature(legacy)
  return f and f.owner
end

function M._feature_title(legacy, owner)
  local f = feature(legacy)
  if f and f.owner == owner then return f.title end
end

local command_lists = {}
local titles = {}
zwei._command_titles = titles

local function slug(s)
  local ascii = s:lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
  if ascii ~= "" then return ascii end
  return (s:gsub("%s+", "_"):gsub(".", function(c) return ("%02x"):format(c:byte()) end))
end

local OPTION_FIELDS <const> = {
  "type",
  "title",
  "choices",
  "provider",
  "min",
  "max",
  "step",
  "unit",
  "group",
  "order",
  "page",
  "tab",
  "subgroup",
  "hidden",
}

local function titled(choices)
  if type(choices) ~= "table" then return choices end
  local out = {}
  for i, c in ipairs(choices) do
    local t = type(c) == "string" and require("zwei.kit").title(c)
    out[i] = t and { value = c, title = t } or c
  end
  return out
end

local function define(prefix, o)
  local def = { key = o.key or (prefix .. "." .. o[1]), default = o[2] }
  if o.default ~= nil then def.default = o.default end
  for _, f in ipairs(OPTION_FIELDS) do
    def[f] = o[f]
  end
  def.choices = titled(def.choices)
  N.opt_define(def)
  return def.key
end

function M.option(spec) return define(N.owner() or "user", spec) end

local function gate(pkg, needs)
  if pkg.reason then return false, pkg.reason, pkg.fix end
  return zwei.has.all(needs)
end

function M._action_gate(a)
  local pkg = packages[a.pkg]
  return gate(pkg or {}, a.needs)
end

local function block(item, reason, fix)
  item.disabled = reason
  if fix then
    item.action, item.fix = fix[1], fix[2]
  end
  return item
end
M._block = block

local function check_command(e)
  local ok, reason, fix = gate(e.pkg, e.spec.needs)
  e.item.disabled, e.item.fix, e.item.action = nil, nil, e.spec.action
  if not ok then block(e.item, reason, fix) end
  return ok
end

local function command(pkg, c)
  local namespace = pkg.name
  local legacy = c._namespace
  if not pkg.spec.plugin and pkg.name == "browsers" and legacy == "kits" then
    namespace = legacy
  elseif not pkg.spec.plugin and FEATURES[legacy] and FEATURES[legacy].owner == namespace then
    if not feature(legacy) or not M.feature_enabled(legacy) then return end
    namespace = legacy
  end
  local source_name = namespace .. ":commands"
  local fresh = not pkg.command_sources[namespace]
  if fresh then
    pkg.command_sources[namespace] = true
    pkg.command_sources[#pkg.command_sources + 1] = namespace
  end
  local title = c[1] or c.title
  assert(type(title) == "string" and title:find("%S"), "a command needs a title")
  local item = {
    id = namespace .. "." .. slug(c.id or title),
    title = title,
    icon = c.icon or pkg.spec.icon or "symbol:command",
    subtitle = c.subtitle,
    keywords = c.keywords,
    actions = c.actions,
    keep_open = c.keep_open,
    _plugin_symbol = pkg.spec.plugin or pkg.name == "user",
    preview = c.preview,
    action = c.action,
    score = c.score,
    drill = c.drill,
    drill_title = c.drill_title,
  }
  if c.alias then
    local kw = {}
    for _, list in ipairs { c.alias, c.keywords } do
      for _, k in ipairs(type(list) == "table" and list or { list }) do
        kw[#kw + 1] = k
      end
    end
    item.keywords = kw
  end
  if c.view then
    item.run = function() zwei.push(type(c.view) == "function" and c.view() or c.view) end
  else
    item.run = c.run
  end
  item.run, item.drill = task.bind(item.run, pkg.name), task.bind(item.drill, pkg.name)
  local ok, reason, fix = gate(pkg, c.needs)
  if not ok then block(item, reason, fix) end
  local entry = {
    item = item,
    spec = c,
    pkg = pkg,
    namespace = namespace,
    source = source_name,
    ltitle = title:lower(),
    lid = item.id:lower(),
  }
  if c.alias then
    entry.aliases = {}
    for _, alias in ipairs(type(c.alias) == "table" and c.alias or { c.alias }) do
      if type(alias) == "string" then entry.aliases[N.alias_key(alias)] = true end
    end
  end
  local previous = commands[item.id]
  if previous and titles[previous.ltitle] == previous.source then titles[previous.ltitle] = nil end
  titles[entry.ltitle] = source_name
  commands[item.id] = entry
  command_lists[namespace] = command_lists[namespace] or {}
  local list = command_lists[namespace]
  if previous and previous.slot then
    list[previous.slot], entry.slot = entry, previous.slot
  else
    list[#list + 1], entry.slot = entry, #list + 1
  end
  local at = pkg.slots[item.id]
  if at then
    pkg.commands[at] = entry
    return entry, fresh
  end
  pkg.commands[#pkg.commands + 1] = entry
  pkg.slots[item.id] = #pkg.commands
  if c.state or c.when then pkg.live = true end
  return entry, fresh
end

function zwei._alias_sources(key, target)
  local found = {}
  for id, entry in pairs(commands) do
    if
      entry.pkg.enabled
      and ((entry.aliases and entry.aliases[key]) or (target and (target == entry.lid or target == entry.ltitle)))
    then
      found[entry.source] = true
    end
  end
  if target then
    found.apps = true
    for name, set in pairs(M._targets) do
      if target:sub(1, #set.prefix) == set.prefix then found[name] = true end
    end
  end
  return found
end

local alias_cache
local function aliases()
  if alias_cache then return alias_cache end
  local by = {}
  for alias, target in pairs(zwei.option.get("launcher.aliases", {})) do
    local k = tostring(target):lower()
    by[k] = by[k] or {}
    table.insert(by[k], alias)
  end
  for _, names in pairs(by) do
    table.sort(names)
  end
  alias_cache = by
  return by
end

M.aliases = aliases

local shortcut_cache
function M._shortcuts()
  shortcut_cache = shortcut_cache or N.opt_get("launcher.shortcuts")
  return shortcut_cache
end

local function combined(a, b, extra)
  if not a and not b then return extra end
  if not extra and not (a and b) then return a or b end
  local out = {}
  if a then table.move(a, 1, #a, 1, out) end
  if b then table.move(b, 1, #b, #out + 1, out) end
  if type(extra) == "table" then
    table.move(extra, 1, #extra, #out + 1, out)
  elseif extra then
    out[#out + 1] = extra
  end
  return out
end
M._aliases = combined

local function publish(pkg, namespace)
  local legacy = feature(namespace)
  local owner = packages[namespace] or pkg
  N.source {
    name = namespace .. ":commands",
    title = legacy and legacy.title or owner.spec.title or owner.name,
    weight = legacy and 1 or owner.spec.weight,
    ttl = (pkg.live or owner.live) and 1 or nil,
    items = function()
      local out = {}
      local alias, shortcuts = aliases(), M._shortcuts()
      for _, e in ipairs(command_lists[namespace]) do
        local c = e.spec
        local shown = true
        if c.when then
          local ok, v = pcall(c.when)
          shown = ok and v
        end
        if shown then
          e.item.alias = combined(alias[e.ltitle], alias[e.lid], c.alias)
          e.item.shortcut = shortcuts[e.item.id]
          local ok = check_command(e)
          if c.state and ok then
            local good, label = pcall(c.state)
            e.item.subtitle = good and label or c.subtitle
          end
          out[#out + 1] = e.item
        end
      end
      return out
    end,
  }
end

local function source(pkg, s)
  local ok, reason, fix = gate(pkg, s.needs)
  pkg.source_allowed[s.name] = ok
  if ok and s._targets and builtin[pkg.name] then
    local read = task.bind(s.items, pkg.name)
    M._targets[s.name] = { prefix = s._targets, items = read, owner = pkg.name }
    s = zwei.tbl.copy(s)
    s.items = function()
      local rows, by, keys = read(), aliases(), M._shortcuts()
      for _, row in ipairs(rows) do
        row.alias = combined(by[row.id:lower()], by[row.title:lower()], row.alias)
        row.shortcut = keys[row.id]
      end
      return rows
    end
  else
    M._targets[s.name] = nil
  end
  if ok then return N.source(s) end
  N.source {
    name = s.name,
    title = s.title,
    prefix = s.prefix,
    root = s.root,
    icon = s.icon,
    items = { block({ title = s.title or s.name, icon = s.icon }, reason, fix) },
  }
end

local function hotkey(pkg, h)
  local key = h.key or (pkg.name .. ".hotkey." .. h[1])
  local bound
  local function bind()
    if bound then bound:off() end
    local chord = N.opt_get(key)
    bound = chord ~= "" and zwei.key.bind(chord, task.bind(h.run, pkg.name)) or nil
  end
  zwei.option.watch(key, bind)
  setups[#setups + 1] = bind
end

local function remember(spec)
  local name = assert(spec.name, "a package needs a name")
  local pkg = {
    name = name,
    spec = spec,
    commands = {},
    slots = {},
    command_sources = {},
    source_allowed = {},
    enabled = not (disabled[name] or disabled[spec.install_name]),
  }
  if not packages[name] then order[#order + 1] = name end
  packages[name] = pkg
  return pkg
end

local function add(spec)
  local pkg = remember(spec)
  local name = pkg.name
  pkg.group = spec.group or (builtin[name] and FAMILY[name]) or nil
  N.opt_page { id = name, title = spec.title, icon = spec.icon, group = pkg.group, order = spec.order }
  for _, o in ipairs(spec.options or {}) do
    define(name, o)
  end
  for _, h in ipairs(spec.hotkeys or {}) do
    N.opt_define {
      key = h.key or (name .. ".hotkey." .. h[1]),
      default = h[2] or "",
      type = "hotkey",
      title = h.title,
      group = h.group or "Hotkeys",
    }
  end
  if pkg.enabled then
    local ok, reason, fix = zwei.has.all(spec.needs)
    if not ok then
      pkg.reason, pkg.fix = reason, fix
    end
    for _, c in ipairs(spec.commands or {}) do
      command(pkg, c)
    end
    for _, namespace in ipairs(pkg.command_sources) do
      publish(pkg, namespace)
    end
    for _, s in ipairs(spec.sources or {}) do
      source(pkg, s)
    end
    for _, a in ipairs(spec.actions or {}) do
      a.pkg = name
      a.run, a.when = task.bind(a.run, name), task.bind(a.when, name)
      M.actions[#M.actions + 1] = a
    end
    if spec.intents then
      zwei.nl.remove(name)
      for _, i in ipairs(spec.intents) do
        zwei._guarded(name .. " intent", zwei.nl.define, i, name)
      end
    end
    if spec.spans then zwei.spans.add(name, spec.spans) end
    if not pkg.reason then
      for _, h in ipairs(spec.hotkeys or {}) do
        hotkey(pkg, h)
      end
      for event, fn in pairs(spec.events or {}) do
        zwei.on(event, fn)
      end
      for _, m in ipairs(spec.menus or {}) do
        setups[#setups + 1] = function() zwei.menu.add(m) end
      end
      if spec.bar then
        local list = spec.bar[1] and spec.bar or { spec.bar }
        for _, b in ipairs(list) do
          b.pkg = name
          zwei.bar.add(b)
        end
      end
      if spec.setup then setups[#setups + 1] = task.bind(function() task.go(spec.setup, pkg) end, name) end
    end
  end
  return pkg
end

local fields <const> = { "commands", "sources", "actions", "hotkeys", "options", "menus", "intents" }

function M.add(spec)
  assert(type(spec) == "table" and type(spec.name) == "string" and spec.name:find("%S"), "a package needs a name")
  for _, field in ipairs(fields) do
    local list = spec[field]
    if list then
      assert(type(list) == "table", field .. " must be a list")
      for i, entry in ipairs(list) do
        assert(type(entry) == "table", field .. "[" .. i .. "] must be a table")
        if field == "commands" or field == "actions" then
          local title = entry[1] or entry.title
          assert(type(title) == "string" and title:find("%S"), field .. "[" .. i .. "] needs a title")
        elseif field == "sources" then
          assert(type(entry.name) == "string" and entry.name ~= "", "a source needs a name")
        end
      end
    end
  end
  return task.bind(add, spec.name)(spec)
end

function M.command(spec)
  local owner = N.owner() or "user"
  local pkg = packages[owner] or M.add { name = owner, title = owner == "user" and "Commands" or owner }
  local entry, fresh = command(pkg, spec)
  if not entry then return end
  if fresh then
    publish(pkg, entry.namespace)
  else
    N.refresh(entry.source)
  end
  return entry.item
end

function M.get(name)
  local f = feature(name)
  return packages[name] or (f and packages[f.owner])
end

function M.prefix_title(prefix)
  for _, name in ipairs(order) do
    local p = packages[name]
    for _, s in ipairs(p.enabled and p.spec.sources or {}) do
      if s.prefix == prefix then return s.title end
    end
  end
end

function M.enabled(name)
  local f = feature(name)
  local p = M.get(name)
  return p ~= nil
    and p.enabled
    and not p.reason
    and (not f or (M.feature_enabled(name) and zwei.has.all(f.needs) == true))
end

function M.list()
  local out = {}
  for _, name in ipairs(order) do
    local p = packages[name]
    out[#out + 1] = {
      name = name,
      title = p.spec.title or name,
      icon = p.spec.icon,
      summary = p.spec.summary,
      group = p.group,
      order = p.spec.order,
      enabled = p.enabled,
      reason = p.reason,
      plugin = p.spec.plugin or false,
      version = p.spec.version,
      author = p.spec.author,
      homepage = p.spec.homepage,
      commands = #p.commands,
      path = p.spec.path,
      install_name = p.spec.install_name,
      load_error = p.load_error,
      builtin = not p.spec.plugin and name ~= "user",
    }
  end
  return out
end

local RENAMED <const> = {
  ["chrome.chrome_search_tabs"] = "kits.search_tabs",
  ["chrome.chrome_search_history"] = "browsers.search_browser_history",
  ["chrome.chrome_search_bookmarks"] = "browsers.search_bookmarks",
  ["chrome.chrome_switch_profile"] = "browsers.switch_browser_profile",
  ["chrome.chrome_new_incognito_window"] = "browsers.new_private_window",
  ["chrome.chrome_copy_url"] = "browsers.copy_tab_url",
  ["chrome.chrome_copy_as_markdown_link"] = "browsers.copy_tab_as_markdown_link",
  ["chrome.chrome_open_current_tab_in_safari"] = "browsers.open_tab_in_another_browser",
  ["kits.search_1password"] = "passwords.search_1password",
}

local function find(name)
  name = RENAMED[name] or name
  local hit = commands[name]
  if hit then return hit end
  local want, short = name:lower(), slug(name)
  local rank = 0
  for id, e in pairs(commands) do
    local score = e.lid == want and 3 or e.ltitle == want and 2 or id:match("[^.]+$") == short and 1 or 0
    if score > rank or (score == rank and hit and id < hit.item.id) then
      hit, rank = e, score
    end
  end
  if hit then return hit end
  local pkg = packages[want]
  if pkg and pkg.commands[1] then return pkg.commands[1] end
  local legacy = feature(want)
  local owner = legacy and packages[legacy.owner]
  if owner then
    for _, e in ipairs(owner.commands) do
      if e.namespace == want then return e end
    end
  end
end

local function invoke(e, show, wait, ...)
  if not check_command(e) then return false, e.item.disabled end
  local run = e.item.run
  if type(run) ~= "function" then
    local drill = e.item.drill
    if type(drill) ~= "function" then return false, "No action for " .. e.item.title end
    run = function(...)
      local id = N.view_id()
      drill(...)
      if show and N.view_id() ~= id and not zwei.visible() then zwei.show() end
    end
  end
  if wait then
    local ok, result, err = pcall(run, e.item, ...)
    if not ok then return nil, task.plain(result) end
    if result == false and err then return nil, err end
    return true
  end
  local t = task.act(run, e.item, ...)
  if t.err then return false, task.plain(t.err) end
  if t.result and t.result[1] == false and t.result[2] then return false, t.result[2] end
  return true
end

function M._run_wait(name, args, ctx)
  local e = find(name)
  if not e then return require("zwei.flow.commands").run(name, args, ctx) end
  return invoke(e, true, true, args)
end

function M.lookup(name, args)
  local e = find(name)
  if not e then return require("zwei.flow.commands").lookup(name, args) end
  return e.item.title, function() return invoke(e, true, false, args) end
end

function M.run(name, args)
  local title, run = M.lookup(name, args)
  if not title then return false, run end
  return run()
end

function M.open(name)
  local e = find(name)
  if not e then return false end
  return invoke(e, false, false)
end

function M.commands() return commands end

function M.install(source) return zwei._rpc["pkg.install"] { source = source } end
function M.remove(name) return zwei._rpc["pkg.remove"] { name = name } end

local function set_disabled(name, off)
  local list = zwei.tbl.filter(N.opt_get("packages.disabled"), function(n) return n ~= name end)
  if off then list[#list + 1] = name end
  zwei.option.set("packages.disabled", list)
  N.reload()
end
function M.enable(name) set_disabled(name, false) end
function M.disable(name) set_disabled(name, true) end

local function plugin_metadata(p, reserved)
  local spec = N.pkg_disabled_info(p.name) or {}
  local alias = spec.name
  if
    type(alias) ~= "string"
    or alias == ""
    or (alias ~= p.name and (reserved[alias] or FEATURES[alias:lower()] or packages[alias]))
  then
    alias = p.name
  end
  spec.name, spec.plugin, spec.path, spec.install_name = alias, true, p.path, p.name
  return spec
end

local function load_package(name, fn, plugin, reserved)
  local owner, registered = N.owner(), name
  local ok, err = zwei._guarded(name, function()
    N.owner(name)
    local spec = fn()
    if not plugin and type(spec) ~= "table" then return end
    assert(type(spec) == "table", "init.lua must return a package spec")
    spec.name = spec.name or name
    if plugin then
      assert(type(spec.name) == "string" and spec.name ~= "", "Give the package a name in init.lua")
      if spec.name ~= name and (reserved[spec.name] or FEATURES[spec.name:lower()] or packages[spec.name]) then
        error("Package name '" .. spec.name .. "' is already in use. Choose another name in init.lua.", 0)
      end
      registered = spec.name
      spec.plugin, spec.path, spec.install_name = true, plugin.path, name
    end
    M.add(spec)
  end)
  N.owner(owner)
  if plugin and not ok then
    local pkg = packages[registered]
    if not pkg or pkg.spec.install_name ~= name then pkg = remember(plugin_metadata(plugin, reserved)) end
    local message = tostring(err)
    pkg.reason = (message:match("^(.-)\nstack traceback:") or message):gsub("\n%s*", " ")
    pkg.load_error = true
  end
end

local function remember_disabled(p, names, legacy)
  if not disabled[p.name] and not legacy then return false end
  local spec = plugin_metadata(p, names)
  if not disabled[p.name] and not disabled[spec.name] then return false end
  local pkg = remember(spec)
  pkg.reason = spec.load_reason
  pkg.load_error = spec.load_reason ~= nil or nil
  return true
end

function M.boot(init, enable, owner)
  for _, name in ipairs(N.opt_get("packages.disabled")) do
    if name ~= enable and name ~= owner then disabled[name] = true end
  end
  local reserved, builtins, plugins = { user = true }, N.packages(), N.pkg_list()
  for _, name in ipairs(builtins) do
    builtin[name], reserved[name] = true, true
  end
  for name in pairs(FEATURES) do
    reserved[name] = true
  end
  require "zwei.kit"
  local collecting = collectgarbage("isrunning")
  if collecting then collectgarbage("stop") end
  for _, name in ipairs(builtins) do
    if not feature(name) then load_package(name, function() return require("zwei.builtin." .. name) end) end
  end
  if collecting then collectgarbage("restart") end
  local names = {}
  for name in pairs(reserved) do
    names[name] = true
  end
  for _, p in ipairs(plugins) do
    names[p.name] = true
  end
  local legacy = false
  for name in pairs(disabled) do
    if not names[name] then
      legacy = true
      break
    end
  end
  for _, p in ipairs(plugins) do
    if reserved[p.name] or FEATURES[p.name:lower()] then
      N.report(p.name, "Installed package conflicts with a reserved name. Rename the folder or uninstall it.")
    elseif not remember_disabled(p, names, legacy) then
      load_package(p.name, function() return dofile(p.path .. "/init.lua") end, p, names)
    end
  end
  if N.fs_exists(N.paths.init) then
    N.owner("user")
    if init then
      zwei._guarded("init.lua", function()
        init = init:gsub("^\239\187\191", ""):gsub("^#![^\n]*", "")
        assert(load(init, "@" .. N.paths.init, "t"))()
      end)
    else
      zwei._guarded("init.lua", dofile, N.paths.init)
    end
    N.owner(nil)
  end
  for _, fn in ipairs(setups) do
    zwei._guarded("setup", fn)
  end
  setups = {}
  local function refresh_commands()
    alias_cache, shortcut_cache = nil, nil
    N.refresh("apps")
    for name in pairs(M._targets) do
      N.refresh(name)
    end
    for _, name in ipairs(order) do
      if packages[name].enabled then
        for _, namespace in ipairs(packages[name].command_sources) do
          N.refresh(namespace .. ":commands")
        end
      end
    end
  end
  zwei.option.watch("launcher.aliases", refresh_commands)
  zwei.option.watch("launcher.shortcuts", refresh_commands)
end

zwei._rpc.teardown = function()
  for _, name in ipairs(order) do
    local p = packages[name]
    if p.enabled and p.spec.teardown then zwei._guarded(name, task.bind(p.spec.teardown, name), p) end
  end
  task.cancel_all()
  local store = package.loaded["zwei.store"]
  if store then store.flush(true) end
end

zwei._rpc["packages"] = M.list
zwei._rpc["packages.feature_owner"] = function(a) return M._feature_owner(a.name) end

local function needs_app(needs)
  if type(needs) == "string" then return needs:sub(1, 4) == "app:" end
  if type(needs) == "table" then
    for _, req in ipairs(needs.any or needs) do
      if needs_app(req) then return true end
    end
  end
  return false
end

zwei._rpc["apps.changed"] = function()
  if not zwei.headless then N.host("commands.changed", {}) end
  zwei.emit("apps.changed")
  for _, name in ipairs(order) do
    local pkg = packages[name]
    if pkg.enabled and needs_app(pkg.spec.needs) then
      local ok, reason, fix = zwei.has.all(pkg.spec.needs)
      if ok == (pkg.reason ~= nil) then
        N.reload()
        return
      end
      pkg.reason, pkg.fix = reason, fix
    end
  end
  for _, name in ipairs(order) do
    local pkg = packages[name]
    if pkg.enabled then
      for _, s in ipairs(pkg.spec.sources or {}) do
        if needs_app(s.needs) and gate(pkg, s.needs) ~= pkg.source_allowed[s.name] then
          task.bind(source, name)(pkg, s)
        end
      end
    end
  end
end

zwei._rpc["commands.titles"] = function()
  local seen, out = {}, {}
  for _, e in pairs(commands) do
    local t = e.item.title
    if type(t) == "string" and not seen[t] then
      seen[t] = true
      out[#out + 1] = t
    end
  end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end

local function install(op)
  return function(a, reply)
    N.pkg_op(op, a.source or a.name or "", function(r)
      if reply then N.reply(reply, r.ok and r.result or { error = r.error }) end
      zwei.emit("pkg.change", op, r)
      if not r.ok then
        zwei.toast(r.error, { kind = "error" })
      elseif op == "update" then
        local changed = false
        for _, p in ipairs(r.result) do
          if p.error then zwei.toast(p.name .. ": " .. p.error, { kind = "error" }) end
          changed = changed or p.changed
        end
        if changed then N.reload() end
      else
        N.reload()
      end
    end)
    return { started = true }
  end
end

for _, op in ipairs { "install", "update", "remove" } do
  zwei._rpc["pkg." .. op] = install(op)
end

return M
