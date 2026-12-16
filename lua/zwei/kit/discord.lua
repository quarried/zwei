local u = require("zwei.kit").util

local ID <const> = "com.hnc.Discord"

local links <const> = require "zwei.kit.links"

local function keys(chord)
  if not u.running(ID) then error("Discord isn't running", 0) end
  local ok, err = zwei.app.keys(ID, chord)
  u.need(ok, err or "Couldn't bring Discord to the front")
end

return {
  name = "discord",
  title = "Discord",
  app = ID,
  url = "https://discord.com/download",
  summary = "Deep links to servers and channels, mute and deafen",
  actions = {
    { "open", "Open Discord", run = function() u.open(ID) end },
    {
      "go",
      "Open Link",
      params = { { "url", "string", "Link", hint = "discord.com/channels/… or invite" } },
      run = function(p) return zwei.open(u.need(links.discord(p.url), "Use a Discord channel or invite link")) end,
    },
    {
      "channel",
      "Open Channel",
      params = { { "server", "string", "Server ID" }, { "channel", "string", "Channel ID", opt = true } },
      run = function(p)
        zwei.open(
          "discord://-/channels/"
            .. zwei.url.encode(p.server)
            .. (p.channel and ("/" .. zwei.url.encode(p.channel)) or "")
        )
      end,
    },
    { "dms", "Direct Messages", run = function() zwei.open("discord://-/channels/@me") end },
    {
      "mute",
      "Toggle Mute",
      needs = "perm:accessibility",
      summary = "Sends ⌘⇧M to Discord",
      run = function() keys("cmd+shift+m") end,
    },
    {
      "deafen",
      "Toggle Deafen",
      needs = "perm:accessibility",
      summary = "Sends ⌘⇧D to Discord",
      run = function() keys("cmd+shift+d") end,
    },
  },
}
