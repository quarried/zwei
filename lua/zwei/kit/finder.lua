local u = require("zwei.kit").util

local ID <const> = "com.apple.finder"

local FINDER <const> = [[
ObjC.import("Foundation");
var finder = Application("com.apple.finder");
function path(item) {
  var url = $.NSURL.URLWithString(item.url());
  if (!url || !url.isFileURL) throw Error("Select files or folders in Finder");
  return ObjC.unwrap(url.path);
}
]]

local SELECTION <const> = FINDER .. "return finder.selection().map(path);"
local DIR <const> = FINDER
  .. "return finder.finderWindows.length ? path(finder.finderWindows[0].target()) : path(finder.desktop());"

local INFO <const> = [[
on run argv
  tell application id "com.apple.finder"
    activate
    open information window of (POSIX file (item 1 of argv) as alias)
  end tell
end run]]

local DISKS <const> = FINDER
  .. [[
var disks = finder.disks.whose({ejectable: true})();
if (!argv.length) return disks.map(function(d) { return {name: d.name(), path: path(d)}; });
var selected = argv.map(function(key) {
  var hit = disks.filter(function(d) { return path(d) === key; });
  if (hit.length !== 1) throw Error("Disk changed. Refresh the list.");
  return hit[0];
});
selected.forEach(function(d) { finder.eject(d); });
return selected.length;]]

local function disks()
  local rows = u.jxa(DISKS)
  for _, d in ipairs(rows) do
    for _, name in ipairs(zwei.option.get("system.eject_exclude", {})) do
      if name == d.name or name == d.path then
        d.excluded = true
        break
      end
    end
  end
  return rows
end

local function eject(rows)
  local names, paths = {}, {}
  for _, d in ipairs(rows) do
    if not d.excluded then
      names[#names + 1], paths[#paths + 1] = d.name, d.path
    end
  end
  if #names == 0 then return 0 end
  if not zwei.confirm("Eject " .. table.concat(names, ", ") .. "?", { ok = "Eject", default = "cancel" }) then
    return
  end
  return u.jxa(DISKS, table.unpack(paths))
end

return {
  name = "finder",
  title = "Finder",
  app = ID,
  summary = "Selection, file details, folders and ejectable disks",
  actions = {
    {
      "reveal",
      "Reveal in Finder",
      params = { { "path", "file" } },
      run = function(p) u.sh { "open", "-R", p.path } end,
    },
    {
      "open",
      "Open Folder",
      params = { { "path", "file", dir = true } },
      run = function(p) u.open(ID, p.path) end,
    },
    {
      "dir",
      "Front Folder",
      returns = "POSIX path of the front Finder window (desktop when none)",
      run = function() return u.jxa(DIR) end,
    },
    { "info", "Get Info", params = { { "path", "file" } }, run = function(p) u.osa(INFO, p.path) end },
    {
      "hidden",
      "Show Hidden Files",
      params = { { "on", "bool", "Show" } },
      run = function(p)
        u.sh { "defaults", "write", "com.apple.finder", "AppleShowAllFiles", "-bool", tostring(p.on) }
        if u.running(ID) then u.sh { "/usr/bin/killall", "Finder" } end
      end,
    },
    {
      "eject",
      "Eject All Disks",
      returns = "number of disks ejected",
      summary = "Review the disks to eject. Skips disks excluded in System.",
      run = function() return eject(disks()) end,
    },
  },
  sources = {
    {
      "disks",
      "Ejectable Disks",
      returns = "{name, path, excluded?}",
      run = disks,
      item = function(d)
        return {
          title = d.name,
          subtitle = d.path,
          icon = "file:" .. d.path,
          action = "Eject",
          disabled = d.excluded and "Excluded in System settings" or nil,
          run = function()
            if eject { d } then
              zwei.toast("Ejected " .. d.name)
              zwei.refresh()
            end
            return false
          end,
          actions = {
            { "Open in Finder", icon = "symbol:folder", run = function() u.open(ID, d.path) end },
            { "Copy Path", icon = "symbol:doc.on.doc", run = function() zwei.clip.copy(d.path) end },
          },
        }
      end,
    },
    {
      "selection",
      "Selection",
      returns = "selected file paths",
      row_type = "string",
      run = function()
        if not u.running(ID) then return {} end
        return u.jxa(SELECTION)
      end,
      item = function(path)
        return { title = zwei.path.base(path), subtitle = zwei.path.short(path), file = path, icon = "file:" .. path }
      end,
    },
  },
}
