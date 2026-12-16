local flow = require "zwei.flow"
local f = flow.new {
  name = "Tidy Desktop Screenshots",
  icon = "camera.on.rectangle",
  summary = "Every hour, moves screenshots from the Desktop to Pictures",
}

local hourly = f:schedule { every = "1h" }
local folder = f:mkdir { "~/Pictures/Screenshots" }
local shots = f:glob { "~/Desktop/Screenshot*.png" }
local move = f:move { "~/Pictures/Screenshots" }

f:wire(hourly, folder, shots, move)

return f

--[[ zwei:layout
hourly 80 140
folder 360 140
shots 640 140
move 920 140
]]
