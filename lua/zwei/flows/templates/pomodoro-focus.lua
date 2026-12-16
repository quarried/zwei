local flow = require "zwei.flow"
local f = flow.new {
  name = "Pomodoro Focus",
  icon = "timer",
  summary = "Runs Set Focus during work sessions without replacing an active Focus",
}

local started = f:event { "pomodoro.start" }
local work = f:when { 'input == "work"' }
local focus_on = f:dnd { true, managed = true }
local stopped = f:event { "pomodoro.stop" }
local end_work = f:when { 'input == "work"' }
local focus_off = f:dnd { false, managed = true }

f:wire(started, work, focus_on)
f:wire(stopped, end_work, focus_off)

return f

--[[ zwei:layout
started 80 80
work 360 80
focus_on 640 80
stopped 80 240
end_work 360 240
focus_off 640 240
]]
