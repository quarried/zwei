local u = require("zwei.kit").util

local ID <const> = "com.apple.findmy"

return {
  name = "findmy",
  title = "Find My",
  app = ID,
  summary = "Jump to people, devices or items",
  actions = {
    { "open", "Open Find My", run = function() u.open(ID) end },
    {
      "show",
      "Show Tab",
      params = { { "tab", "enum", choices = { "people", "devices", "items" } } },
      run = function(p) u.open(ID, "findmy://" .. p.tab) end,
    },
  },
}
