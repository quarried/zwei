local u = require("zwei.kit").util

local ID <const> = "com.tinyspeck.slackmacgap"

local function open(kind, p) u.need(zwei.open(zwei.url.build("slack://" .. kind, p)), "Could not open Slack") end

return {
  name = "slack",
  title = "Slack",
  app = ID,
  url = "https://slack.com/downloads/mac",
  summary = "Workspaces, channels and DMs",
  actions = {
    {
      "open",
      "Open Slack",
      params = { { "team", "string", "Workspace ID", opt = true } },
      run = function(p) open("open", { team = p.team }) end,
    },
    {
      "channel",
      "Open Channel",
      params = { { "team", "string", "Workspace ID" }, { "id", "string", "Channel ID" } },
      run = function(p) open("channel", { team = p.team, id = p.id }) end,
    },
    {
      "user",
      "Open DM",
      params = { { "team", "string", "Workspace ID" }, { "id", "string", "User ID" } },
      run = function(p) open("user", { team = p.team, id = p.id }) end,
    },
    {
      "link",
      "Open Link",
      params = { { "url", "url", hint = "slack.com archive link" } },
      run = function(p) u.open(ID, u.need(require("zwei.kit.links").slack(p.url), "Enter a Slack link")) end,
    },
  },
}
