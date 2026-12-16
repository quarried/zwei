local flow = require "zwei.flow"
local f = flow.new {
  name = "Writing Layout",
  icon = "rectangle.split.2x1",
  summary = "A hotkey opens Safari and Notes side by side",
}

local key = f:hotkey { "ctrl+alt+cmd+l" }
local safari = f:launch { "Safari" }
local left = f:window { "left", app = "Safari" }
local notes = f:launch { "Notes" }
local right = f:window { "right", app = "Notes" }

f:wire(key, safari, left, notes, right)

return f

--[[ zwei:layout
key 80 140
safari 360 60
left 640 60
notes 360 220
right 640 220
]]
