local B = require "zwei.kit.browser"

local IDS <const> = { "com.apple.Safari", "com.apple.SafariTechnologyPreview" }
local k = B.webkit { name = "safari", title = "Safari", apps = IDS, summary = "Tabs, URLs and the reading list" }

table.insert(k.actions, {
  "reading",
  "Add to Reading List",
  params = { { "url", "url" } },
  run = function(p) B.tell(B.pick(IDS), 'tell application id "APP" to add reading list item (item 1 of argv)', p.url) end,
})

return k
