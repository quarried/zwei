local flow = require "zwei.flow"
local f = flow.new {
  name = "Copy a Date Stamp",
  icon = "calendar.badge.clock",
  summary = "Choose a format for today's date and copy it",
}

local start = f:command { "Copy a Date Stamp" }
local style = f:pick { "Date Format", items = { "YYYY-MM-DD", "Long date", "ISO timestamp" } }
local route = f:switch { cases = { "Long date", "ISO timestamp" } }
local day = f:now { "date" }
local long = f:now { "%A, %B %d, %Y" }
local iso = f:now { "iso" }
local copy = f:copy {}

f:wire(start, style, route)
f:wire(route.no, day)
f:wire(day, copy)
f:wire(route["Long date"], long)
f:wire(long, copy)
f:wire(route["ISO timestamp"], iso)
f:wire(iso, copy)

return f

--[[ zwei:layout
start 80 140
style 330 140
route 580 140
day 830 140
long 830 280
iso 830 420
copy 1080 140
]]
