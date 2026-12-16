local N <const> = _zwei_native
local K <const> = require "zwei.kit"
local open_source <const> = require "zwei.builtin.develop.source"

local EDITORS <const> = {
  { "VS Code", kit = "vscode", lua = true },
  { "Zed", kit = "zed", lua = true },
  { "Cursor", kit = "cursor", lua = true },
  { "Neovim", kit = "nvim", run = "nvim .", lua = true },
  { "TextMate", kit = "textmate" },
  { "Xcode", kit = "xcode" },
  { "Terminal", kit = "terminal", term = true },
  { "iTerm", kit = "iterm", term = true },
}

local NAMES <const> = { "Finder" }
for _, t in ipairs(EDITORS) do
  NAMES[#NAMES + 1] = t[1]
end

local function agents() return require("zwei.builtin.agents") end

local function terminal_reason()
  local name, app, why = K.choose "terminal"
  if not name then return why or (app .. " can't run commands from Zwei") end
end

local function editor(name)
  return zwei.tbl.find(EDITORS, function(t) return t[1] == name end)
end

local function editor_reason(t)
  local m = K.meta(t.kit)
  if not m.available then return m.reason end
  if t.run then return terminal_reason() end
end

local OPEN_ICON <const> = "symbol:arrow.up.forward.app"
local OPEN_TITLE <const> = "Choose Editor, Terminal or Agent"
local NEEDS_ZWEI <const> = "Needs the zwei command"

local M = {}

local function open(name, dir, project)
  dir = zwei.path.expand(dir)
  if name == "Finder" then return zwei.open(dir) end
  local t = editor(name)
  if not t then return agents().launch(name, dir) end
  local why = editor_reason(t)
  if why then
    zwei.toast(why, { kind = "warn" })
    return false
  end
  if t.lua and (project or dir == zwei.paths.config or dir:find(zwei.paths.plugins .. "/", 1, true) == 1) then
    if zwei.sys.cli() then
      local _, err = zwei.sys.zwei { "editor", "setup", dir }
      if err then zwei.toast(err, { kind = "warn" }) end
    end
  end
  if t.term then return zwei.term(nil, { dir = dir, app = t.kit }) end
  if t.run then return zwei.term(t.run, { dir = dir }) end
  return K.get(t.kit).open { path = dir }
end

---@async
function M.open(name, dir) return open(name, dir) end

local function editor_menu(dir, prep, project)
  local function go(name)
    return function()
      if prep then prep() end
      open(name, dir, project)
    end
  end
  local out = { { "Finder", icon = "bundle:com.apple.finder", run = go("Finder") } }
  for _, t in ipairs(EDITORS) do
    local why = editor_reason(t)
    out[#out + 1] = { t[1], icon = K.meta(t.kit).icon, disabled = why, run = not why and go(t[1]) or nil }
  end
  out[#out + 1] = { header = "Agents" }
  local why = terminal_reason()
  for _, a in ipairs(agents().menu(dir, prep)) do
    a.disabled = a.disabled or why
    if a.disabled then a.run = nil end
    out[#out + 1] = a
  end
  return out
end

---@param dir string
---@param prep fun()?
---@return zwei.Action[]
function M.menu(dir, prep) return editor_menu(dir, prep) end

local function default(dir, prep)
  return function()
    local name = zwei.opt.develop.open_with
    if prep then
      local t = editor(name)
      local why = t and editor_reason(t)
      if not why and not zwei.sys.cli() then why = NEEDS_ZWEI end
      if why then
        zwei.toast(why, { kind = "warn" })
        return false
      end
      prep()
    end
    return open(name, dir, true)
  end
end

local function open_choices(title, dir, prep)
  local function menu()
    local out = editor_menu(dir, prep, true)
    if prep and not zwei.sys.cli() then
      for _, a in ipairs(out) do
        if a.run then
          a.disabled, a.run = NEEDS_ZWEI, nil
        end
      end
    end
    return out
  end
  local function drill()
    local out, kind = {}, "editor"
    for _, a in ipairs(menu()) do
      if a.header then
        kind = "agent"
      else
        local name = a[1]
        local t = editor(name)
        local keywords = { kind, t and t.kit or nil }
        if name == "Finder" then keywords = { "file manager" } end
        if t and t.term then keywords = { "terminal", "shell" } end
        out[#out + 1] = { title = name, icon = a.icon, keywords = keywords, disabled = a.disabled, run = a.run }
      end
    end
    zwei.push {
      title = "Open " .. title .. " In",
      icon = OPEN_ICON,
      placeholder = "Find an editor, terminal or agent",
      items = out,
    }
  end
  local actions = { { "Open in", icon = OPEN_ICON, items = menu } }
  if not prep then
    if not zwei.headless and zwei.has("pkg:agents") then
      actions[#actions + 1] = {
        "Ask an Agent About This Folder…",
        icon = "symbol:text.bubble",
        run = function() agents().ask_in(dir) end,
      }
    end
    actions[#actions + 1] = {
      "Copy Folder Path",
      icon = "symbol:doc.on.doc",
      key = "shift+cmd+c",
      run = function() zwei.clip.copy(dir) end,
    }
  end
  return actions, drill
end

local function folder(title, dir, icon, prep)
  local actions, drill = open_choices(title, dir, prep)
  if not prep and not zwei.headless and zwei.fs.exists(zwei.path.join(dir, "init.lua")) then
    table.insert(
      actions,
      1,
      { "Open in Zwei", key = "cmd+enter", icon = "symbol:doc.text", run = function() open_source(dir) end }
    )
  end
  return {
    title = title,
    subtitle = zwei.path.short(dir),
    icon = icon or "symbol:folder",
    file = not prep and dir or nil,
    action = "Open in " .. zwei.opt.develop.open_with,
    run = default(dir, prep),
    actions = actions,
    drill = drill,
    drill_title = OPEN_TITLE,
  }
end

local function packages()
  local out = { folder("Config", zwei.paths.config, "symbol:gearshape") }
  for _, p in ipairs(require("zwei.pkg").list()) do
    if p.path then out[#out + 1] = folder(p.title, p.path, p.icon) end
  end
  return out
end

local function package_sources()
  local titles = {}
  for _, p in ipairs(require("zwei.pkg").list()) do
    if p.path then titles[p.path] = p end
  end
  local out = {}
  for _, p in ipairs(N.pkg_list()) do
    local spec = titles[p.path] or p
    local actions, drill = open_choices(spec.title or p.name, p.path)
    out[#out + 1] = {
      id = p.name,
      title = spec.title or p.name,
      subtitle = zwei.path.short(p.path),
      icon = spec.icon or "symbol:doc.text",
      keywords = { p.name },
      action = "Open in Zwei",
      run = function() open_source(p.path) end,
      actions = actions,
      drill = drill,
      drill_title = OPEN_TITLE,
    }
  end
  return out
end

local function source()
  if not zwei.sys.cli() then error(NEEDS_ZWEI, 0) end
  local _, err = zwei.sys.zwei { "editor", "source", zwei.paths.data .. "/source" }
  if err then error(err, 0) end
end

local function builtins()
  local out = {}
  for _, p in ipairs(require("zwei.pkg").list()) do
    if not p.plugin and p.name ~= "user" then
      local dir <const> = zwei.paths.data .. "/source/zwei/builtin/" .. p.name
      local item <const> = folder(p.title, dir, p.icon, source)
      if not zwei.headless then
        item.action = "View in Zwei"
        item.run = function()
          source()
          open_source(dir)
        end
      end
      out[#out + 1] = item
    end
  end
  return out
end

local function create()
  local name = zwei.ask("New package", { placeholder = "name, e.g. weather", verbatim = true })
  name = zwei.str.trim(name or "")
  if name == "" then return end
  local editor_name = zwei.opt.develop.open_with
  local choice = zwei.pick({
    { title = "Zwei", icon = "symbol:doc.text" },
    { title = editor_name, icon = OPEN_ICON },
  }, { title = "Open New Package In", placeholder = "Choose an editor" })
  if not choice then return end

  local result, err = N.pkg_new(name)
  if not result then return zwei.toast(err, { kind = "error" }) end
  local dir = result.path
  if choice.title == "Zwei" then
    open_source(dir)
  else
    M.open(editor_name, dir)
  end
  zwei.reload()
end

local examples <const> = require "zwei.examples.packages"
local function config_actions() return (open_choices("Config", zwei.paths.config)) end
local function config_drill()
  local _, drill = open_choices("Config", zwei.paths.config)
  drill()
end

local function contrast() return require "zwei.builtin.develop.contrast" end

local function tools()
  local rows = {}
  for _, cmd in ipairs(M.spec.commands) do
    if cmd.section then
      local run = cmd.run or function() zwei.push(cmd.view()) end
      rows[#rows + 1] = {
        id = cmd[1],
        title = cmd[1],
        icon = cmd.icon,
        section = cmd.section,
        keywords = cmd.keywords,
        actions = cmd.actions,
        disabled = zwei.has.why(cmd),
        run = run,
        drill = cmd.drill,
        drill_title = cmd.drill_title,
      }
    end
  end
  rows[#rows + 1] = {
    title = "Lua API Reference",
    section = "Reference",
    icon = "symbol:book",
    run = function() require("zwei.help").open("api") end,
  }
  rows[#rows + 1] = {
    title = "Develop Settings…",
    section = "Reference",
    icon = "symbol:gearshape",
    run = function() zwei.settings.open("develop") end,
  }
  return { title = "Developer Tools", placeholder = "Search tools, packages and examples", items = rows }
end

M.spec = {
  name = "develop",
  title = "Develop",
  icon = "symbol:hammer",
  order = 90,
  summary = "Open config and packages, browse examples and builtin source, and check color contrast",
  options = {
    { "open_with", "Finder", type = "enum", choices = NAMES, title = "Open Folders With" },
    { "contrast_level", "AA", choices = { "AA", "AAA" }, title = "Default WCAG Contrast Level" },
  },
  actions = {
    {
      "Check Color Contrast",
      accepts = { "text" },
      icon = "symbol:circle.lefthalf.filled",
      when = function(p) return #p.text <= 48 and p.text:find("^%s*[#Rr]") and contrast().parse(p.text) ~= nil end,
      run = function(p) zwei.push(contrast(), p.text) end,
    },
  },
  commands = {
    {
      "Developer Tools",
      icon = "symbol:hammer",
      alias = "develop",
      keywords = { "lua", "plugins", "packages", "tools" },
      view = tools,
    },
    {
      "Color Contrast Checker",
      section = "Tools",
      icon = "symbol:circle.lefthalf.filled",
      needs = "host",
      view = contrast,
      keywords = { "colour", "WCAG", "accessibility", "CSS", "hex", "RGB", "color picker" },
    },
    {
      "Open Config Folder",
      section = "Config",
      icon = "symbol:folder.badge.gearshape",
      keywords = { "develop", "editor" },
      run = default(zwei.paths.config),
      actions = config_actions,
      drill = config_drill,
      drill_title = OPEN_TITLE,
    },
    {
      "Open init.lua",
      section = "Config",
      icon = "symbol:doc.text",
      keywords = { "config", "edit" },
      run = function() zwei.edit(zwei.paths.init) end,
    },
    {
      "Open Package Folder",
      section = "Packages",
      icon = "symbol:shippingbox",
      keywords = { "develop", "plugin" },
      view = function() return { title = "Package Folders", placeholder = "Search packages", items = packages } end,
    },
    {
      "Open Package in Zwei",
      section = "Packages",
      icon = "symbol:doc.text",
      keywords = { "develop", "plugin", "edit", "source" },
      needs = "host",
      view = function()
        return {
          title = "Open Package in Zwei",
          placeholder = "Search installed packages",
          items = package_sources,
          empty = {
            icon = "symbol:shippingbox",
            title = "No Installed Packages",
            subtitle = "Install a package or create one with New Package…",
          },
        }
      end,
    },
    {
      "View Builtin Source",
      section = "Packages",
      icon = "symbol:chevron.left.forwardslash.chevron.right",
      keywords = { "develop", "example" },
      view = function() return { title = "Builtin Source", placeholder = "Search builtin packages", items = builtins } end,
    },
    {
      "Browse Package Examples",
      section = "Packages",
      icon = examples.icon,
      keywords = { "develop", "plugin templates", "scaffold" },
      run = examples.browse,
    },
    {
      "New Package…",
      section = "Packages",
      icon = "symbol:plus.square.dashed",
      keywords = { "develop", "plugin", "scaffold", "create" },
      needs = "host",
      run = create,
      drill = examples.browse,
      drill_title = "Browse Package Examples",
    },
  },
}

return setmetatable(M.spec, { __index = M })
