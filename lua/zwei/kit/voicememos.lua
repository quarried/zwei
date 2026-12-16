local u = require("zwei.kit").util

local ID <const> = "com.apple.VoiceMemos"

return {
  name = "voicememos",
  title = "Voice Memos",
  app = ID,
  summary = "Open Voice Memos or start a recording",
  actions = {
    { "open", "Open Voice Memos", run = function() u.open(ID) end },
    {
      "record",
      "New Recording",
      needs = "perm:accessibility",
      run = function()
        local a, err = zwei.app.open(ID, { wait = 2 })
        if not a then error(err or "Voice Memos didn't open", 0) end
        local ok, why = a:click { "File", "New Recording" }
        u.need(ok, why or "Could not choose File › New Recording")
      end,
    },
  },
}
