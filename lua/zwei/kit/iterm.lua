local u = require("zwei.kit").util

local ID <const> = "com.googlecode.iterm2"

local NEW <const> = [[
on run argv
  set cmd to item 1 of argv
  set prof to item 2 of argv
  set newtab to (item 3 of argv) is "true"
  tell application id "com.googlecode.iterm2"
    activate
    if newtab and (count of windows) > 0 then
      tell current window
        if prof is "" then
          set t to create tab with default profile
        else
          set t to create tab with profile prof
        end if
      end tell
      set s to current session of t
    else
      if prof is "" then
        set w to create window with default profile
      else
        set w to create window with profile prof
      end if
      set s to current session of w
    end if
    if cmd is not "" then tell s to write text cmd
    return id of s
  end tell
end run]]

local SPLIT <const> = [[
on run argv
  tell application id "com.googlecode.iterm2"
    tell current session of current window
      if (item 1 of argv) is "vertical" then
        set s to split vertically with default profile
      else
        set s to split horizontally with default profile
      end if
    end tell
    if (item 2 of argv) is not "" then tell s to write text (item 2 of argv)
    return id of s
  end tell
end run]]

local SEND <const> = [[
on run argv
  tell application id "com.googlecode.iterm2" to tell current session of current window to write text (item 1 of argv)
end run]]

local SESSIONS <const> = [[
var app = Application("com.googlecode.iterm2");
if (!app.running()) return [];
var out = [];
app.windows().forEach(function (w, wi) {
  w.tabs().forEach(function (t, ti) {
    t.sessions().forEach(function (s) {
      out.push({ title: s.name(), id: s.id(), tty: s.tty(), window: wi + 1, tab: ti + 1 });
    });
  });
});
return out;]]

local FOCUS <const> = [[
on run argv
  tell application id "com.googlecode.iterm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          if id of s is (item 1 of argv) then
            select w
            select t
            select s
            activate
            return
          end if
        end repeat
      end repeat
    end repeat
    error "Session is no longer available"
  end tell
end run]]

local PROFILES <const> = [[
ObjC.import("Foundation");
var d = $.NSUserDefaults.alloc.initWithSuiteName("com.googlecode.iterm2");
var list = ObjC.deepUnwrap(d.objectForKey("New Bookmarks")) || [];
var def = ObjC.unwrap(d.stringForKey("Default Bookmark Guid"));
return list.map(function (p) {
  return { name: p["Name"], guid: p["Guid"], default: p["Guid"] === def, dir: p["Working Directory"] || "" };
});]]

return {
  name = "iterm",
  title = "iTerm",
  app = ID,
  url = "https://iterm2.com",
  summary = "Windows, tabs, splits, profiles",
  actions = {
    {
      "open",
      "New Window Here",
      returns = "session id",
      params = {
        { "dir", "file", "Folder", dir = true, default = "~" },
        { "profile", "string", opt = true },
        { "tab", "bool", "New Tab", default = false },
      },
      run = function(p) return u.osa(NEW, u.cdline(nil, p.dir), p.profile or "", tostring(p.tab)) end,
    },
    {
      "run",
      "Run Command",
      returns = "session id",
      params = {
        { "cmd", "string", "Command" },
        { "dir", "file", "Folder", dir = true, opt = true },
        { "profile", "string", opt = true },
        { "tab", "bool", "New Tab", default = true },
      },
      run = function(p) return u.osa(NEW, u.cdline(p.cmd, p.dir), p.profile or "", tostring(p.tab)) end,
    },
    {
      "split",
      "Split Pane",
      returns = "session id",
      params = {
        { "direction", "enum", choices = { "vertical", "horizontal" }, default = "vertical" },
        { "cmd", "string", "Command", opt = true },
      },
      run = function(p) return u.osa(SPLIT, p.direction, p.cmd or "") end,
    },
    {
      "send",
      "Type in Session",
      params = { { "text", "string" } },
      summary = "Writes a line into the current session",
      run = function(p) u.osa(SEND, p.text) end,
    },
    {
      "focus",
      "Switch to Session",
      params = { { "id", "string", "Session ID" } },
      run = function(p) u.osa(FOCUS, p.id) end,
    },
  },
  sources = {
    {
      "sessions",
      "Sessions",
      returns = "{title, id, tty, window, tab}",
      ttl = 3,
      run = function() return u.jxa(SESSIONS) or {} end,
      item = function(s)
        return {
          title = s.title,
          subtitle = "Window " .. s.window .. " · Tab " .. s.tab .. " · " .. s.tty,
          icon = "symbol:terminal",
          run = function() u.osa(FOCUS, s.id) end,
        }
      end,
    },
    {
      "profiles",
      "Profiles",
      returns = "{name, guid, default, dir}",
      ttl = 60,
      run = function() return u.jxa(PROFILES) or {} end,
      item = function(pr)
        return {
          title = pr.name,
          badge = pr.default and "default" or nil,
          icon = "symbol:person.crop.square",
          run = function() u.osa(NEW, "", pr.name, "false") end,
          actions = {
            {
              "New Tab",
              key = "cmd+enter",
              icon = "symbol:plus.square",
              run = function() u.osa(NEW, "", pr.name, "true") end,
            },
          },
        }
      end,
    },
  },
}
