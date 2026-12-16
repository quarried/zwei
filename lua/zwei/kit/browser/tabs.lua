local M = {}

M.list = [[
var app = Application(argv[0]), safari = argv[1] === "safari", out = [], problem = "";
if (!app.running()) return out;
app.windows().forEach(function (w, wi) {
  var id, name = "", titles, urls, ids = [], active = -1, mode = "";
  try { mode = String(w.mode()).toLowerCase(); } catch (e) {}
  var incognito = mode === "incognito" || mode === "private";
  if (incognito && argv[2] !== "true") return;
  try {
    id = w.id();
    try { ids = w.tabs.id() || []; } catch (e) {}
    titles = safari ? w.tabs.name() : w.tabs.title();
    urls = w.tabs.url();
    if (titles.length !== urls.length || (ids.length && ids.length !== titles.length)) {
      problem = "stale"; return;
    }
    try { name = w.name(); } catch (e) {}
    try { active = safari ? w.currentTab().index() : w.activeTabIndex(); }
    catch (e) { try { active = ids.indexOf(w.activeTab.id()) + 1; } catch (ignored) {} }
    if (w.id() !== id || (ids.length ? JSON.stringify(w.tabs.id()) !== JSON.stringify(ids)
        : JSON.stringify(w.tabs.url()) !== JSON.stringify(urls) ||
          JSON.stringify(safari ? w.tabs.name() : w.tabs.title()) !== JSON.stringify(titles))) {
      problem = "stale"; return;
    }
  } catch (e) { problem = "read"; return; }
  for (var i = 0; i < urls.length; i++) {
    out.push({ title: titles[i] || "", url: urls[i] || "", tab_id: ids[i] == null ? null : String(ids[i]),
               window: id, window_index: wi + 1, window_title: name || "", index: i + 1,
               active: active === i + 1, incognito: incognito });
  }
});
return problem || out;]]

local AT <const> = "set w to (item 1 of argv) as integer\nset i to (item 2 of argv) as integer\n"
local SELECT <const> = [[
set wanted to item 3 of argv
set wantedURL to item 4 of argv
set wantedTitle to item 5 of argv
tell application id "APP"
  if not running then return "missing"
  if not (exists window id w) then return "missing"
  set browserWindow to window id w
  set hit to 0
  set pos to 0
  considering case
    if wanted is not "" then
      repeat with foundID in (id of every tab of browserWindow)
        set pos to pos + 1
        if (foundID as text) is wanted then
          set hit to pos
          set picked to tab id (contents of foundID) of browserWindow
          exit repeat
        end if
      end repeat
    else if (item 6 of argv) is "direct" then
      if i > (count of tabs of browserWindow) then return "missing"
      set hit to i
    else
      if wantedURL is "" then return "missing"
      repeat with tabRef in tabs of browserWindow
        set pos to pos + 1
        set tabURL to URL of tabRef
        set tabTitle to TAB_TITLE of tabRef
        if tabURL is missing value then set tabURL to ""
        if tabTitle is missing value then set tabTitle to ""
        if tabURL is wantedURL and tabTitle is wantedTitle then
          if hit is not 0 then return "missing"
          set hit to pos
        end if
      end repeat
    end if
    if hit is 0 then return "missing"
    set currentRef to tab hit of browserWindow
    if wanted is not "" then
      if ((id of currentRef) as text) is not wanted then return "missing"
    else
      if (item 6 of argv) is not "direct" then
        set tabURL to URL of currentRef
        set tabTitle to TAB_TITLE of currentRef
        if tabURL is missing value then set tabURL to ""
        if tabTitle is missing value then set tabTitle to ""
        if tabURL is not wantedURL or tabTitle is not wantedTitle then return "missing"
      end if
      set picked to currentRef
    end if
  end considering
  OPERATION
  return "ok"
end tell]]

local focus <const> = {
  chrome = "set active tab index of browserWindow to hit\nset index of browserWindow to 1\nactivate",
  arc = "tell picked to select\nactivate",
  safari = "set current tab of browserWindow to picked\nset index of browserWindow to 1\nactivate",
}

function M.select(family, close)
  local op = close and "close picked" or assert(focus[family], "Unsupported browser")
  return AT .. SELECT:gsub("TAB_TITLE", family == "safari" and "name" or "title"):gsub("OPERATION", op)
end

function M.scripts()
  local select = {}
  for family in pairs(focus) do
    select[family] = "on run argv\n" .. M.select(family) .. "\nend run"
  end
  local list = "function run(argv){var r=(function(){\n"
    .. M.list
    .. "\n})();return typeof r==='string'?r:JSON.stringify(r);}"
  return { list = list, select = select }
end

return M
