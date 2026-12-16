local u = require("zwei.kit").util

local ID <const> = "com.jordanbaird.Ice"

return {
  name = "ice",
  title = "Ice",
  app = ID,
  url = "https://icemenubar.app",
  summary = "Menu bar manager settings",
  actions = {
    { "open", "Open Ice Settings", run = function() u.open(ID) end },
    {
      "restart",
      "Restart Ice",
      run = function()
        local a = zwei.app.find(ID)
        if a and a.running then a:quit { wait = 5 } end
        u.open(ID)
      end,
    },
  },
}
