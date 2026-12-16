local u = require("zwei.kit").util

local ID <const> = "cx.c3.theunarchiver"

return {
  name = "unarchiver",
  title = "The Unarchiver",
  app = ID,
  url = "https://theunarchiver.com",
  summary = "Extract archives with The Unarchiver",
  actions = {
    { "extract", "Extract", params = { { "file", "file" } }, run = function(p) u.open(ID, p.file) end },
  },
}
