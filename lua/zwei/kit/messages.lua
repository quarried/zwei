local u = require("zwei.kit").util

local ID <const> = "com.apple.MobileSMS"

local SEND <const> = [[
on run argv
  tell application id "com.apple.MobileSMS"
    set svc to 1st account whose service type = iMessage
    send (item 2 of argv) to participant (item 1 of argv) of svc
  end tell
end run]]

return {
  name = "messages",
  title = "Messages",
  app = ID,
  summary = "Send or draft iMessages",
  actions = {
    { "open", "Open Messages", run = function() u.open(ID) end },
    {
      "compose",
      "New Message",
      params = { { "to", "string", hint = "phone or email" }, { "text", "string", opt = true } },
      summary = "Opens a draft without sending",
      run = function(p)
        local url = "sms:" .. zwei.url.encode(p.to) .. (p.text and ("&body=" .. zwei.url.encode(p.text)) or "")
        u.open(ID, url)
      end,
    },
    {
      "send",
      "Send iMessage",
      params = { { "to", "string", hint = "phone or email" }, { "text", "string" } },
      summary = "Sends immediately",
      confirm = function(p) return "Send this message to " .. zwei.str.oneline(p.to, 80) .. "?" end,
      run = function(p) u.osa(SEND, p.to, p.text) end,
    },
  },
}
