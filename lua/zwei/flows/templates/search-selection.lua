local flow = require "zwei.flow"
local f = flow.new {
  name = "Search Selection",
  icon = "magnifyingglass",
  summary = "Searches the web for the text selected in any app",
}

local trigger = f:command { "Search Selection on the Web", icon = "magnifyingglass" }
local text = f:selection {}
local search = f:open { "https://www.google.com/search?q={input|url}" }

f:wire(trigger, text, search)

return f

--[[ zwei:layout
trigger 80 140
text 360 140
search 640 140
]]
