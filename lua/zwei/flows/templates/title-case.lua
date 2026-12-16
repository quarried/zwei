local flow = require "zwei.flow"
local f =
  flow.new { name = "Title Case Selection", icon = "textformat", summary = "Rewrites the selected text in Title Case" }

local trigger = f:command { "Title Case Selection", icon = "textformat" }
local text = f:selection {}
local title = f:case { "title" }
local empty = f:toast { "Select text first. If it’s already selected, check Accessibility access for Zwei." }
local paste = f:paste { "{input}" }

f:wire(trigger, text, title, paste)
f:wire(text.no, empty)

return f

--[[ zwei:layout
trigger 80 140
text 360 140
title 640 140
empty 640 300
paste 920 140
]]
