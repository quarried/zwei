local K = require "zwei.kit"
local dc = K.discord
local links_url <const> = require "zwei.kit.links"

local ICON <const> = "symbol:bubble.left.and.bubble.right"

local saved <const> = zwei.store("discord", { links = {} })

local function links() return saved.links end

local function items()
  local out = {}
  for _, l in ipairs(links()) do
    out[#out + 1] = {
      id = "discord:" .. l.url,
      title = l.title,
      subtitle = l.url,
      icon = ICON,
      url = l.url,
      run = function() dc.go(l.url) end,
      actions = {
        {
          "Remove",
          key = "cmd+backspace",
          icon = "symbol:trash",
          run = function()
            local list = links()
            for j = #list, 1, -1 do
              if list[j].url == l.url then table.remove(list, j) end
            end
            zwei.store.save(saved)
            zwei.refresh()
          end,
        },
      },
    }
  end
  return out
end

local function add()
  local url = zwei.ask(
    "Discord link",
    { default = links_url.default("discord"), placeholder = "https://discord.com/channels/…", icon = ICON }
  )
  if not url or url == "" then return end
  url = zwei.str.trim(url)
  if not links_url.discord(url) then
    return zwei.toast("Use a channel or invite link, such as https://discord.com/channels/…", { kind = "error" })
  end
  local title = zwei.ask("Name", { placeholder = "#general on My Server", icon = ICON })
  if not title or title == "" then return end
  local list = links()
  local e = zwei.tbl.find(list, function(x) return x.url == url end)
  if e then
    e.title = title
  else
    list[#list + 1] = { title = title, url = url }
  end
  zwei.store.save(saved)
  zwei.refresh()
  zwei.toast("Saved " .. title, { icon = ICON })
end

return {
  name = "discord",
  title = "Discord",
  icon = ICON,
  order = 64,
  needs = "kit:discord",
  hotkeys = {
    { "mute", "", title = "Toggle Mute", run = dc.mute },
    { "deafen", "", title = "Toggle Deafen", run = dc.deafen },
  },
  commands = {
    {
      "Discord: Toggle Mute",
      icon = "symbol:mic.slash",
      needs = "perm:accessibility",
      keywords = { "microphone" },
      run = dc.mute,
    },
    {
      "Discord: Toggle Deafen",
      icon = "symbol:speaker.slash",
      needs = "perm:accessibility",
      keywords = { "audio" },
      run = dc.deafen,
    },
    { "Discord: Direct Messages", icon = ICON, keywords = { "dm" }, run = dc.dms },
    {
      "Discord: Channels",
      icon = ICON,
      keywords = { "server" },
      view = {
        title = "Discord Channels",
        icon = ICON,
        placeholder = "Saved servers and channels",
        items = items,
        empty = {
          icon = "bubble.left.and.bubble.right",
          title = "No Saved Channels",
          subtitle = "Copy a channel link in Discord, then save it here.",
          action = { "Save Channel Link", run = add },
        },
      },
    },
    { "Discord: Save Channel Link", icon = "symbol:plus", keywords = { "bookmark", "favorite" }, run = add },
    {
      "Discord: Open Link…",
      icon = ICON,
      run = function()
        local url = zwei.ask("Discord link or invite", { default = links_url.default("discord"), icon = ICON })
        if url and url ~= "" then dc.go(url) end
      end,
    },
  },
  sources = {
    { name = "discord.channels", title = "Discord Channels", icon = ICON, ttl = 30, weight = 0.9, items = items },
  },
}
