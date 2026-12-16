local flow = require "zwei.flow"
local f = flow.new {
  name = "Clean Clipboard Lines",
  icon = "text.line.first.and.arrowtriangle.forward",
  summary = "Trims, deduplicates and sorts the clipboard lines",
}

local start = f:command { "Clean Clipboard Lines" }
local clip = f:clipboard {}
local lines = f:lines {}
local has_lines = f:when { "#input > 0" }
local unique = f:unique {}
local sort = f:sort {}
local join = f:join { "\n" }
local copy = f:copy {}
local empty = f:toast { "No nonblank lines to copy" }

f:wire(start, clip, lines, has_lines, unique, sort, join, copy)
f:wire(has_lines.no, empty)

return f

--[[ zwei:layout
start 80 140
clip 330 140
lines 580 140
has_lines 830 140
unique 1080 140
sort 1330 140
join 1580 140
copy 1830 140
empty 1080 280
]]
