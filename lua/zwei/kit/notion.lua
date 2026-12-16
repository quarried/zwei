local u = require("zwei.kit").util

local ID <const> = "notion.id"

return {
  name = "notion",
  title = "Notion",
  app = ID,
  url = "https://www.notion.com/desktop",
  summary = "Open pages in the app",
  actions = {
    { "open", "Open Notion", run = function() u.open(ID) end },
    {
      "page",
      "Open Page",
      params = { { "url", "url", hint = "notion.so link" } },
      run = function(p)
        local url = p.url:gsub("^https?://", "notion://")
        if not url:match("^notion://[^/?#]+") then error("Enter a Notion page link", 0) end
        u.need(zwei.open(url), "Could not open the page in Notion")
      end,
    },
    {
      "search",
      "Search",
      run = function()
        local ok, err = zwei.app.keys(ID, "cmd+p", { restore = false })
        u.need(ok, err or "Could not open Notion Search")
      end,
      needs = "perm:accessibility",
    },
  },
}
