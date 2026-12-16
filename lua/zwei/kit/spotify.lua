local u = require("zwei.kit").util

local T <const> = { check = true }
local ID <const> = "com.spotify.client"

local PLAY <const> = [[
on run argv
  tell application id "com.spotify.client" to play track (item 1 of argv)
end run]]

local actions = u.player(
  ID,
  { { "artist", "artist of t" }, { "album", "album of t" }, { "uri", "spotify url of t" } },
  { ms = true }
)
for _, a in ipairs {
  {
    "uri",
    "Play URI",
    params = { { "uri", "string", hint = "spotify:track:… or open.spotify.com link" } },
    run = function(p)
      u.osa(PLAY, u.need(require("zwei.kit.links").spotify(p.uri), "Enter a Spotify URI or open.spotify.com link"))
    end,
  },
  {
    "shuffle",
    "Shuffle",
    params = { { "on", "bool", "Shuffle" } },
    run = function(p) zwei.auto.tell(ID, "set shuffling to " .. tostring(p.on), T) end,
  },
  {
    "loop",
    "Repeat",
    params = { { "on", "bool", "Repeat" } },
    run = function(p) zwei.auto.tell(ID, "set repeating to " .. tostring(p.on), T) end,
  },
  {
    "search",
    "Search",
    params = { { "query", "string" } },
    run = function(p) u.need(zwei.open("spotify:search:" .. zwei.url.encode(p.query)), "Could not open Spotify Search") end,
  },
} do
  actions[#actions + 1] = a
end

return {
  name = "spotify",
  title = "Spotify",
  app = ID,
  url = "https://www.spotify.com/download/mac/",
  summary = "Playback, URIs and search",
  actions = actions,
}
