local u = require("zwei.kit").util

local ID <const> = "com.apple.podcasts"

return {
  name = "podcasts",
  title = "Podcasts",
  app = ID,
  summary = "Open shows and search the directory",
  actions = {
    { "open", "Open Podcasts", run = function() u.open(ID) end },
    {
      "show",
      "Open Show",
      params = { { "url", "url", hint = "podcasts.apple.com link" } },
      run = function(p) u.open(ID, p.url) end,
    },
    {
      "search",
      "Search Podcasts",
      params = { { "query", "string" } },
      run = function(p) u.open(ID, zwei.url.build("https://podcasts.apple.com/search", { term = p.query })) end,
    },
  },
}
