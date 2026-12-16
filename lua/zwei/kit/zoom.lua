local u = require("zwei.kit").util

local ID <const> = "us.zoom.xos"

local links <const> = require "zwei.kit.links"

return {
  name = "zoom",
  title = "Zoom",
  app = ID,
  url = "https://zoom.us/download",
  summary = "Join meetings by id or link",
  actions = {
    { "open", "Open Zoom", run = function() u.open(ID) end },
    {
      "join",
      "Join Meeting",
      params = {
        { "meeting", "string", hint = "meeting id or zoom.us link" },
        { "password", "string", opt = true, secret = true },
      },
      run = function(p)
        local link = u.need(links.zoom(p.meeting, p.password), "Use a Zoom meeting link or a 9–11 digit meeting ID")
        return zwei.open(link)
      end,
    },
  },
}
