local flow = require "zwei.flow"
local f = flow.new {
  name = "Copy Text from Screen",
  icon = "text.viewfinder",
  summary = "Select part of the screen and copy the text in it",
}

local trigger = f:command { "Copy Text from Screen", icon = "text.viewfinder" }
local shot = f:screenshot { "region" }
local read = f:ocr {}
local copy = f:copy { "{input}" }
local done = f:toast { "Copied text from screen" }

f:wire(trigger, shot, read, copy, done)

return f

--[[ zwei:layout
trigger 80 140
shot 360 140
read 640 140
copy 920 140
done 1200 140
]]
