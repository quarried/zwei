local flow = require "zwei.flow"
local f = flow.new {
  name = "Daily Standup Note",
  icon = "list.bullet.clipboard",
  summary = "Every weekday at 9:00, opens today’s standup note or creates it",
}

local morning = f:at { "09:00", days = "weekdays" }
local exists = f:exists { "~/Documents/Standup {date}.md" }
local note = f:text {
  [[
# Standup {date}

## Yesterday
- 

## Today
- 

## Blockers
- None
]],
}
local save = f:write { "~/Documents/Standup {date}.md" }
local open = f:open { "~/Documents/Standup {date}.md" }

f:wire(morning, exists, open)
f:wire(exists.no, note, save, open)

return f

--[[ zwei:layout
morning 80 140
exists 360 140
note 640 280
save 920 280
open 1200 140
]]
