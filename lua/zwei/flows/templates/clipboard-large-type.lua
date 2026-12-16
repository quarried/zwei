local flow = require "zwei.flow"
local f = flow.new {
  name = "Clipboard in Large Type",
  icon = "textformat.size",
  summary = "Shows what you copied in huge letters",
}

local trigger = f:command { "Show Clipboard in Large Type", icon = "textformat.size" }
local clip = f:clipboard {}
local big = f:largetype { "{input}" }

f:wire(trigger, clip, big)

return f

--[[ zwei:layout
trigger 80 140
clip 360 140
big 640 140
]]
