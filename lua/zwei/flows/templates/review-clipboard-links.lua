local flow = require "zwei.flow"
local f = flow.new {
  name = "Review Clipboard Links",
  icon = "link.badge.plus",
  summary = "Finds distinct URLs in copied text and lets you copy one",
}

local start = f:command { "Review Clipboard Links" }
local clip = f:clipboard {}
local urls = f:extract { "urls" }
local found = f:when { "#input > 0" }
local unique = f:unique {}
local show = f:show { "Clipboard Links" }
local empty = f:toast { "No URLs in the clipboard text" }

f:wire(start, clip, urls, found, unique, show)
f:wire(found.no, empty)

return f

--[[ zwei:layout
start 80 140
clip 330 140
urls 580 140
found 830 140
unique 1080 140
show 1330 140
empty 1080 280
]]
