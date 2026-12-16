local u = require("zwei.kit").util

local ID <const> = "com.apple.FaceTime"

return {
  name = "facetime",
  title = "FaceTime",
  app = ID,
  summary = "Start FaceTime video or audio calls",
  actions = {
    { "open", "Open FaceTime", run = function() u.open(ID) end },
    {
      "call",
      "Call",
      params = { { "to", "string", hint = "phone or email" }, { "audio", "bool", "Audio Only", default = false } },
      summary = "macOS asks before the call starts",
      run = function(p)
        local scheme = p.audio and "facetime-audio://" or "facetime://"
        u.need(zwei.open(scheme .. zwei.url.encode(p.to)), "Could not open FaceTime")
      end,
    },
  },
}
