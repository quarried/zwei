local flow = require "zwei.flow"
local f = flow.new {
  name = "Draft Project Status",
  icon = "list.bullet.rectangle",
  summary = "Collects a project update and formats it for the selected status",
}

local start = f:command { "Draft Project Status" }
local form = f:form {
  "Project Status",
  fields = { "Project", "Status: On track, Blocked, Done", "Update" },
}
local named = f:when { "input.Project:match('%S') ~= nil" }
local route = f:switch { on = "input.Status", cases = { "Blocked", "Done" } }
local blocked = f:text {
  [[
**{input.Project}** — Blocked
Needs attention: {input.Update}]],
}
local done = f:text {
  [[
**{input.Project}** — Done
Outcome: {input.Update}]],
}
local progress = f:text {
  [[
**{input.Project}** — On track
Next: {input.Update}]],
}
local copy = f:copy {}
local missing = f:toast { "Enter a project name" }

f:wire(start, form, named, route)
f:wire(named.no, missing)
f:wire(route.Blocked, blocked)
f:wire(blocked, copy)
f:wire(route.Done, done)
f:wire(done, copy)
f:wire(route.no, progress)
f:wire(progress, copy)

return f

--[[ zwei:layout
start 80 140
form 330 140
named 580 140
route 830 140
blocked 1080 280
done 1080 420
progress 1080 140
copy 1330 140
missing 830 280
]]
