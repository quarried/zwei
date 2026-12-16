local flow = require "zwei.flow"
local f =
  flow.new { name = "Join Next Meeting", icon = "video", summary = "Opens the link of your next calendar event" }

local trigger = f:command { "Join Next Meeting", icon = "video" }
local link = f:lua {
  function(input, ctx)
    for _, e in ipairs(zwei.kit.calendar.events { days = 1 }) do
      local url = e.meeting_url or tostring(e.location or ""):match("https?://%S+")
      if url and (e.stop or math.huge) > os.time() then return url end
    end
    return ""
  end,
}
local found = f:when { 'input ~= ""' }
local join = f:open { "{input}" }
local none = f:toast { "No meeting with a link today" }

f:wire(trigger, link, found, join)
f:wire(found.no, none)

return f

--[[ zwei:layout
trigger 80 140
link 360 140
found 640 140
join 920 60
none 920 220
]]
