local u = require("zwei.kit").util

local ID <const> = "com.apple.Terminal"

local RUN <const> = [[
on run argv
  tell application id "com.apple.Terminal"
    do script (item 1 of argv)
    activate
  end tell
end run]]

local WINDOWS <const> = [[
var app = Application("com.apple.Terminal");
if (!app.running()) return [];
var names = app.windows.name(), ids = app.windows.id();
return names.map(function (n, i) { return { title: n, id: ids[i] }; });]]

local FOCUS <const> = [[
on run argv
  tell application id "com.apple.Terminal"
    set index of window id ((item 1 of argv) as integer) to 1
    activate
  end tell
end run]]

return {
  name = "terminal",
  title = "Terminal",
  app = ID,
  summary = "New windows, run commands, switch windows",
  actions = {
    {
      "open",
      "New Window Here",
      params = { { "dir", "file", "Folder", dir = true, default = "~" } },
      run = function(p) u.open(ID, p.dir) end,
    },
    {
      "run",
      "Run Command",
      params = { { "cmd", "string", "Command" }, { "dir", "file", "Folder", dir = true, opt = true } },
      run = function(p) u.osa(RUN, u.cdline(p.cmd, p.dir)) end,
    },
    {
      "focus",
      "Switch to Window",
      params = { { "id", "number", "Window ID" } },
      run = function(p) u.osa(FOCUS, p.id) end,
    },
  },
  sources = {
    {
      "windows",
      "Windows",
      returns = "{title, id}",
      ttl = 3,
      run = function() return u.jxa(WINDOWS) or {} end,
      item = function(w)
        return { title = w.title, icon = "symbol:terminal", run = function() u.osa(FOCUS, w.id) end }
      end,
    },
  },
}
