local u = require("zwei.kit").util

local ID <const> = "com.apple.news"

return {
  name = "news",
  title = "News",
  app = ID,
  summary = "Open Apple News stories",
  actions = {
    { "open", "Open News", run = function() u.open(ID) end },
    {
      "show",
      "Open Story",
      params = { { "url", "url", hint = "apple.news link" } },
      run = function(p) u.open(ID, p.url) end,
    },
  },
}
