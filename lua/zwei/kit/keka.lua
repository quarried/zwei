local u = require("zwei.kit").util

local ID <const> = "com.aone.keka"

return {
  name = "keka",
  title = "Keka",
  app = ID,
  url = "https://www.keka.io",
  summary = "Compress or extract with Keka's defaults",
  actions = {
    { "open", "Open Keka", run = function() u.open(ID) end },
    {
      "process",
      "Compress or Extract",
      params = { { "file", "file" } },
      summary = "Archives are extracted, anything else is compressed",
      run = function(p) u.open(ID, p.file) end,
    },
  },
}
