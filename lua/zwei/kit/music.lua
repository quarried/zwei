local u = require("zwei.kit").util

local T <const> = { check = true }
local ID <const> = "com.apple.Music"

local PLAYLIST <const> = [[
on run argv
  tell application id "com.apple.Music" to play playlist (item 1 of argv)
end run]]

local BY_ID <const> = [[
on run argv
  tell application id "com.apple.Music" to play (first user playlist whose persistent ID is (item 1 of argv))
end run]]

local SEARCH <const> = [[
on run argv
  set US to character id 31
  set RS to character id 30
  set out to ""
  tell application id "com.apple.Music"
    set hits to search library playlist 1 for (item 1 of argv)
    set n to 0
    repeat with t in hits
      set n to n + 1
      if n > 60 then exit repeat
      set out to out & (name of t) & US & (artist of t) & US & (album of t) & US & (persistent ID of t) & RS
    end repeat
  end tell
  return out
end run]]

local TRACK <const> = [[
on run argv
  tell application id "com.apple.Music" to play (first track of library playlist 1 whose persistent ID is (item 1 of argv))
end run]]

local PLAYLISTS <const> = [[
var app = Application("com.apple.Music");
return app.userPlaylists().map(function (p) {
  return { name: p.name(), id: p.persistentID(), count: p.tracks.length, smart: p.smart() };
});]]

local actions = u.player(ID, { { "artist", "artist of t" }, { "album", "album of t" } })
for _, a in ipairs {
  {
    "shuffle",
    "Shuffle",
    params = { { "on", "bool", "Shuffle" } },
    run = function(p) zwei.auto.tell(ID, "set shuffle enabled to " .. tostring(p.on), T) end,
  },
  {
    "loop",
    "Repeat",
    params = { { "mode", "enum", choices = { "off", "one", "all" } } },
    run = function(p) zwei.auto.tell(ID, "set song repeat to " .. p.mode, T) end,
  },
  { "playlist", "Play Playlist", params = { { "name", "string" } }, run = function(p) u.osa(PLAYLIST, p.name) end },
  { "track", "Play Track", params = { { "id", "string", "Persistent ID" } }, run = function(p) u.osa(TRACK, p.id) end },
} do
  actions[#actions + 1] = a
end

return {
  name = "music",
  title = "Music",
  app = ID,
  summary = "Playback, playlists and library search",
  actions = actions,
  sources = {
    {
      "playlists",
      "Playlists",
      returns = "{name, id, count, smart}",
      ttl = 60,
      run = function()
        if not u.running(ID) then error("Open Music to browse your library", 0) end
        return u.jxa(PLAYLISTS) or {}
      end,
      item = function(pl)
        return {
          title = pl.name,
          subtitle = zwei.str.plural(pl.count, "track"),
          icon = "symbol:music.note.list",
          badge = pl.smart and "Smart" or nil,
          action = "Play",
          run = function() u.osa(BY_ID, pl.id) end,
          actions = {
            {
              "Copy Playlist Name",
              key = "cmd+c",
              icon = "symbol:doc.on.doc",
              run = function() zwei.clip.copy(pl.name) end,
            },
          },
        }
      end,
    },
    {
      "search",
      "Search Library",
      params = { { "query", "string" } },
      returns = "{title, artist, album, id}",
      run = function(p)
        if not u.running(ID) then error("Open Music to browse your library", 0) end
        return u.rows(u.osa(SEARCH, p.query), { "title", "artist", "album", "id" })
      end,
      item = function(t)
        return {
          title = t.title,
          subtitle = zwei.str.join(" · ", t.artist, t.album),
          icon = "symbol:music.note",
          action = "Play",
          run = function() u.osa(TRACK, t.id) end,
          actions = {
            {
              "Copy Track",
              key = "cmd+c",
              icon = "symbol:doc.on.doc",
              run = function() zwei.clip.copy(zwei.str.join(" — ", t.title, t.artist)) end,
            },
          },
        }
      end,
    },
  },
}
