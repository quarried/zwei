local flow = require "zwei.flow"
local f =
  flow.new { name = "Good Morning", icon = "sun.max", summary = "When the Mac wakes in the morning, opens your day" }

local wake = f:event { "sys.wake" }
local morning = f:when { "tonumber(os.date('%H')) < 11" }
local calendar = f:launch { "Calendar" }
local mail = f:launch { "Mail" }
local hello = f:toast { "Good morning" }

f:wire(wake, morning, calendar, mail, hello)

return f

--[[ zwei:layout
wake 80 140
morning 360 140
calendar 640 140
mail 920 140
hello 1200 140
]]
