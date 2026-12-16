local flow = require "zwei.flow"
local f = flow.new {
  name = "Append a Work Log Entry",
  icon = "note.text.badge.plus",
  summary = "Adds a dated note to a local Markdown work log",
}

local start = f:command { "Append a Work Log Entry" }
local form = f:form {
  "Work Log Entry",
  fields = { "Category: Progress, Decision, Follow-up", "Note" },
}
local has_note = f:when { "input.Note:match('%S') ~= nil" }
local location = f:lua {
  function(input, ctx)
    ctx.vars.log = zwei.path.join(zwei.paths.data, "work-log.md")
    return input
  end,
}
local line = f:text { "- {date} · {input.Category}: {input.Note|trim}" }
local append = f:write { "{var.log}", append = true }
local done = f:toast { "Added to work-log.md" }
local empty = f:toast { "Enter a note to save" }
local failed = f:toast { "Could not write work-log.md" }

f:wire(start, form, has_note, location, line, append, done)
f:wire(has_note.no, empty)
f:wire(append.err, failed)

return f

--[[ zwei:layout
start 80 140
form 330 140
has_note 580 140
location 830 140
line 1080 140
append 1330 140
done 1580 140
empty 830 280
failed 1580 280
]]
