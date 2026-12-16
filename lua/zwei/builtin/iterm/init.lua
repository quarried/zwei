local K = require "zwei.kit"
local it = K.iterm

local ICON <const> = "symbol:terminal"

local function here()
  if not zwei.has("kit:finder") then zwei.fail("Open a folder in Finder first") end
  local dir = K.finder.dir()
  local stat = dir and zwei.fs.stat(dir)
  if not stat or not stat.dir then zwei.fail("Choose an available folder in Finder") end
  return dir
end

local function profile() return zwei.opt.iterm.profile ~= "" and zwei.opt.iterm.profile or nil end

return {
  name = "iterm",
  title = "iTerm",
  icon = ICON,
  order = 63,
  needs = "kit:iterm",
  options = {
    { "profile", "", title = "Profile for New Sessions", group = "Sessions" },
  },
  commands = {
    {
      "iTerm: New Window Here",
      icon = ICON,
      subtitle = "At the front Finder folder",
      keywords = { "terminal", "shell" },
      run = function() it.open { dir = here(), profile = profile() } end,
    },
    {
      "iTerm: New Tab Here",
      icon = ICON,
      subtitle = "At the front Finder folder",
      keywords = { "terminal" },
      run = function() it.open { dir = here(), profile = profile(), tab = true } end,
    },
    {
      "iTerm: Run Command…",
      icon = ICON,
      keywords = { "terminal", "shell", "exec" },
      run = function()
        local dir = here()
        local cmd = zwei.ask("Run in " .. zwei.path.short(dir), { placeholder = "npm test", icon = ICON })
        if cmd and cmd:find("%S") then it.run { cmd = cmd, dir = dir, profile = profile() } end
      end,
    },
    {
      "iTerm: Profiles",
      icon = ICON,
      keywords = { "terminal" },
      view = {
        title = "iTerm Profiles",
        icon = ICON,
        placeholder = "Search profiles",
        items = function() return K.items("iterm", "profiles") end,
        empty = {
          icon = "person.crop.square",
          title = "No Profiles",
          subtitle = "Open iTerm once to create its settings.",
        },
      },
    },
    {
      "iTerm: Sessions",
      icon = ICON,
      keywords = { "terminal", "tabs" },
      view = {
        title = "iTerm Sessions",
        icon = ICON,
        placeholder = "Search sessions",
        items = function() return K.items("iterm", "sessions") end,
        empty = {
          icon = "terminal",
          title = "No Sessions",
          subtitle = "iTerm isn't running or has no windows.",
          action = { "New Window", run = function() it.open { dir = here(), profile = profile() } end },
        },
      },
    },
    { "iTerm: Split Vertically", icon = ICON, run = function() it.split("vertical") end },
    { "iTerm: Split Horizontally", icon = ICON, run = function() it.split("horizontal") end },
  },
  actions = {
    {
      "Run in iTerm",
      accepts = { "text" },
      icon = "bundle:com.googlecode.iterm2",
      run = function(p) it.run { cmd = p.text, dir = here(), profile = profile() } end,
    },
  },
}
