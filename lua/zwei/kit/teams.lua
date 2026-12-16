local u = require("zwei.kit").util

local ID <const> = "com.microsoft.teams2"

local links <const> = require "zwei.kit.links"

local function users(s) return (s:gsub("%s*[,;]%s*", ",")) end

return {
  name = "teams",
  title = "Microsoft Teams",
  app = { ID, "com.microsoft.teams" },
  url = "https://www.microsoft.com/microsoft-teams/download-app",
  summary = "Chats, calls and meeting links",
  actions = {
    { "open", "Open Teams", run = function() u.open(zwei.has("app:" .. ID) and ID or "com.microsoft.teams") end },
    {
      "chat",
      "Open Chat",
      params = { { "users", "string", hint = "emails, comma separated" }, { "message", "string", opt = true } },
      summary = "Opens a draft; nothing is sent",
      run = function(p)
        zwei.open(zwei.url.build("msteams:/l/chat/0/0", { users = users(p.users), message = p.message }))
      end,
    },
    {
      "call",
      "Start Call",
      params = { { "users", "string", hint = "emails, comma separated" } },
      run = function(p) zwei.open(zwei.url.build("msteams:/l/call/0/0", { users = users(p.users) })) end,
    },
    {
      "join",
      "Join Meeting",
      params = { { "url", "url", "Meeting Link" } },
      run = function(p) return zwei.open(u.need(links.teams(p.url), "Use a Teams meeting link")) end,
    },
  },
}
