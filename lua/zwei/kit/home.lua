local u = require("zwei.kit").util

local ID <const> = "com.apple.Home"

return {
  name = "home",
  title = "Home",
  app = ID,
  summary = "Open Home; run scenes through Shortcuts",
  actions = {
    { "open", "Open Home", run = function() u.open(ID) end },
    {
      "scene",
      "Run Scene Shortcut",
      params = { { "shortcut", "string", hint = "a Shortcut that sets the scene" } },
      summary = "Runs a Shortcut that controls your accessories",
      run = function(p) return require("zwei.kit").get("shortcuts").run(p.shortcut) end,
    },
  },
}
