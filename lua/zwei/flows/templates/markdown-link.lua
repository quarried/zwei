local flow = require "zwei.flow"
local f =
  flow.new { name = "Copy Tab as Markdown", icon = "link", summary = "Copies the front browser tab as a Markdown link" }

local trigger = f:command { "Copy Tab as Markdown Link", icon = "link" }
local tab = f:tab {}
local link = f:text { "[{input.title}]({input.url})" }
local copy = f:copy { "{input}" }
local done = f:toast { "Copied link" }

f:wire(trigger, tab, link, copy, done)

return f

--[[ zwei:layout
trigger 80 140
tab 360 140
link 640 140
copy 920 140
done 1200 140
]]
