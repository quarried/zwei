local flow = require "zwei.flow"
local f = flow.new {
  name = "Tally a Work Session",
  icon = "plus.circle",
  summary = "Adds one to a locally stored count and shows the total",
}

local start = f:command { "Tally a Work Session" }
local count = f:store { "sessions", mode = "add", value = 1 }
local done = f:toast { "Completed sessions: {input}" }

f:wire(start, count, done)

return f

--[[ zwei:layout
start 80 140
count 330 140
done 580 140
]]
