local u = require("zwei.kit").util

local T <const> = { check = true }
local ID <const> = "com.apple.QuickTimePlayerX"

local RECORD <const> = [[
on run argv
  tell application id "com.apple.QuickTimePlayerX"
    set k to item 1 of argv
    if k is "screen" then
      set d to new screen recording
    else if k is "audio" then
      set d to new audio recording
    else
      set d to new movie recording
    end if
    activate
    if (item 2 of argv) is "true" then start d
  end tell
end run]]

local DOCS <const> = [[
var app = Application("com.apple.QuickTimePlayerX");
if (!app.running()) return [];
return app.documents().map(function (d) { var f = d.file(); return { name: d.name(), path: f ? f.toString() : null }; });]]

return {
  name = "quicktime",
  title = "QuickTime Player",
  app = ID,
  summary = "Play media and start recordings",
  actions = {
    { "open", "Open File", params = { { "file", "file" } }, run = function(p) u.open(ID, p.file) end },
    { "play", "Play", run = function() zwei.auto.tell(ID, "play front document", T) end },
    { "pause", "Pause", run = function() zwei.auto.tell(ID, "pause front document", T) end },
    {
      "stop",
      "Stop",
      summary = "Also ends a recording",
      run = function() zwei.auto.tell(ID, "stop front document", T) end,
    },
    {
      "record",
      "New Recording",
      params = { { "kind", "enum", choices = { "screen", "movie", "audio" } }, { "start", "bool", default = false } },
      run = function(p) u.osa(RECORD, p.kind, tostring(p.start)) end,
    },
  },
  sources = {
    {
      "documents",
      "Open Documents",
      returns = "{name, path}",
      ttl = 3,
      run = function() return u.jxa(DOCS) or {} end,
      item = function(d)
        local path = type(d.path) == "string" and d.path or nil
        return {
          title = d.name,
          subtitle = path and zwei.path.short(path) or "Unsaved",
          icon = "symbol:film",
          file = path,
          action = path and "Open" or "Show QuickTime",
          run = function() u.open(ID, path) end,
        }
      end,
    },
  },
}
