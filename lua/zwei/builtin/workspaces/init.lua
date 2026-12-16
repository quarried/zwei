local ICON <const> = "symbol:square.grid.2x2"
local SOURCE <const> = "workspaces.saved"
local function workspace() return require "zwei.builtin.workspaces.workspace" end
local function create() workspace().edit() end
local function running() workspace().capture() end
local function browse()
  zwei.push {
    title = "Workspaces",
    icon = ICON,
    source = SOURCE,
    placeholder = "Find a workspace",
    empty = {
      icon = "square.grid.2x2",
      title = "No Workspaces",
      subtitle = "Open a set of apps, documents, folders and websites together.",
      action = { "Create Workspace…", run = create },
    },
  }
end

return {
  name = "workspaces",
  title = "Workspaces",
  icon = ICON,
  order = 25,
  summary = "Open related apps, files, folders and websites together",
  options = {
    { "focus", "Last", title = "Bring to Front", choices = { "First", "Last", "None" }, group = "Opening" },
    { "saved", {}, type = "map", hidden = true, title = "Saved Workspaces" },
  },
  commands = {
    {
      "Workspaces",
      alias = "ws",
      icon = ICON,
      keywords = { "group", "session", "launch together" },
      run = browse,
      drill = browse,
      drill_title = "Show Workspaces",
      actions = {
        { "Create Workspace…", key = "cmd+n", icon = "symbol:plus", run = create },
        { "Save Running Apps as Workspace…", icon = "symbol:app.badge", run = running },
      },
    },
    { "Create Workspace", icon = "symbol:plus.square.on.square", keywords = { "new", "launch group" }, run = create },
    { "Save Running Apps as Workspace", icon = ICON, keywords = { "capture", "session", "save apps" }, run = running },
  },
  sources = {
    {
      name = SOURCE,
      _targets = "workspace:",
      title = "Workspaces",
      icon = ICON,
      items = function()
        local saved = zwei.opt.workspaces.saved
        if not next(saved) then return {} end
        return workspace().items(saved)
      end,
    },
  },
  actions = {
    {
      "Add to Workspace…",
      icon = ICON,
      accepts = { "files", "url" },
      when = function(p) return p.files or p.url and p.url:lower():match("^https?://") end,
      run = function(p) workspace().add(p.files or { p.url }) end,
    },
  },
  setup = function()
    zwei.option.watch(SOURCE, function() zwei.refresh(SOURCE) end)
  end,
}
