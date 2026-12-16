local K = require "zwei.kit"
local u = K.util

local M = { revision = 0 }

local apps, loaded = {}, false

local function home(p) return zwei.path.expand("~/Library/Application Support/" .. p) end

function M.sql(db, sql, params)
  local rows, err = zwei.sql.read(db, sql, params)
  if not rows then error("Can't read " .. zwei.path.base(db) .. ": " .. tostring(err), 0) end
  return rows
end

function M.contains(q) return q and "%" .. q:gsub("[\\%%_]", "\\%0") .. "%" end

function M.page(row)
  local title = (row.title and row.title ~= "") and row.title or row.url
  return {
    title = title,
    subtitle = row.subtitle or row.url,
    url = row.url,
    text = row.url,
    keywords = { row.url },
    actions = { { "Copy URL", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.set(row.url) end } },
  }
end

function M.recent()
  local out, seen = {}, {}
  for _, list in ipairs { zwei.win.switcher.mru(), zwei.app.running() } do
    for _, a in ipairs(list) do
      if a.id and not seen[a.id] then
        seen[a.id], out[#out + 1] = true, a.id
      end
    end
  end
  return out
end

function M.pick(ids)
  for _, id in ipairs(M.recent()) do
    if zwei.tbl.index(ids, id) then return id end
  end
  return zwei.tbl.find(ids, function(id) return zwei.has("app:" .. id) end) or ids[1]
end

local function running(ids)
  local live = M.recent()
  return zwei.tbl.filter(ids, function(id) return zwei.tbl.index(live, id) ~= nil end)
end

local function load()
  if not loaded then
    for _, name in ipairs(K.members("Browsers")) do
      K.title(name)
    end
    loaded = true
  end
  return apps
end

function M.find(id) return load()[id] end

function M.scripting()
  local out = {}
  for id, a in pairs(load()) do
    out[id] = a.family
  end
  return out
end

local function scripts() return require "zwei.kit.browser.tabs" end

local FRONT <const> = [[
var app = Application(argv[0]), safari = argv[1] === "safari";
if (!app.running() || app.windows.length === 0) return null;
var t = safari ? app.windows[0].currentTab : app.windows[0].activeTab;
return { title: safari ? t.name() : t.title(), url: t.url() };]]

local CHROME_JS <const> =
  'tell application id "APP" to return execute active tab of front window javascript (item 1 of argv)'
local SAFARI_JS <const> =
  'tell application id "APP" to return do JavaScript (item 1 of argv) in current tab of front window'

local NEW <const> = [[
tell application id "APP"
  if (item 1 of argv) is "true" then
    set w to make new window with properties {mode:"incognito"}
  else
    set w to make new window
  end if
  if (item 2 of argv) is not "" then set URL of active tab of w to item 2 of argv
  activate
end tell]]

function M.tell(id, body, ...)
  assert(type(id) == "string" and id:match("^[%w.-]+$"), "not a bundle id: " .. tostring(id))
  return u.osa("on run argv\n" .. body:gsub("APP", function() return id end) .. "\nend run", ...)
end

local function family(id) return (M.find(id) or {}).family end

function M.front(id) return u.jxa(FRONT, id, family(id)) end

function M.tabs(id)
  local rows = u.jxa(scripts().list, id, family(id), tostring(zwei.option.get("browsers.private_tabs", false))) or {}
  if rows == "stale" then zwei.fail("Tabs changed during search. Try again.") end
  if type(rows) ~= "table" then zwei.fail("Couldn’t read browser tabs. Check Automation access and try again.") end
  for _, t in ipairs(rows) do
    t.app, t.snapshot = id, true
    if type(t.tab_id) ~= "string" then t.tab_id = nil end
  end
  return rows
end

function M.invalidate()
  M.revision = M.revision + 1
  zwei.refresh("kits.tabs")
  zwei.refresh("browsers.tabs")
end

local function select_tab(t, close)
  local body = scripts().select(family(t.app), close)
  local ok, result = pcall(
    M.tell,
    t.app,
    body,
    t.window,
    t.index,
    t.tab_id or "",
    t.url or "",
    t.title or "",
    t.snapshot and "snapshot" or "direct"
  )
  if close or not ok or result ~= "ok" then M.invalidate() end
  if not ok then error(result, 0) end
  if result ~= "ok" then zwei.fail("The tab changed. Search again.") end
end

function M.focus(t) select_tab(t, false) end
function M.close(t) select_tab(t, true) end

function M.tab(t)
  if t.incognito and not zwei.option.get("browsers.private_tabs", false) then return end
  local it = M.page(t)
  it.tab = t
  local identity = t.tab_id or (t.index .. ":" .. zwei.str.hash((t.title or "") .. "\0" .. (t.url or "")))
  it.id = "browser-tab:" .. t.app .. ":" .. t.window .. ":" .. identity
  it.badge = t.incognito and "incognito" or (t.active and "active" or nil)
  it.run = function() M.focus(t) end
  it.actions[#it.actions + 1] = {
    "Close Tab",
    key = "cmd+w",
    icon = "symbol:xmark",
    keep_open = true,
    run = function() M.close(t) end,
  }
  return it
end

local AUTOMATION <const> = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"

function M.fixable(it)
  if it.disabled and it.disabled:find("Automation", 1, true) then
    it.action, it.fix = "Open Automation Settings", function() zwei.open(AUTOMATION) end
  end
  return it
end

local function launch(app, dir, url)
  if not dir then return u.open(app, url) end
  local root = apps[app] and apps[app].root
  local path = root and dir ~= "." and dir ~= ".." and not dir:find("[/%c]") and root .. "/" .. dir
  if not path or not (zwei.fs.stat(path) or {}).dir then zwei.fail("This browser profile no longer exists") end
  if url and not url:match("^%a[%w+.-]*:") then zwei.fail("This bookmark has no URL") end
  u.sh { "/usr/bin/open", "-n", "-b", app, "--args", "--profile-directory=" .. dir, url }
end

local function visit(icon)
  return function(r)
    if type(r.url) ~= "string" or r.url == "" or zwei.url._verification(r.url) then return end
    local it = M.page(r)
    it.icon, it.time = icon, r.time
    local label = r.profile
    if label and r.dir and label ~= r.dir then label = label .. " (" .. r.dir .. ")" end
    it.id = table.concat({ r.app, r.dir or r.profile or "", r.url }, "\t")
    local folder = r.folder and r.folder ~= "" and r.folder .. " · " or ""
    it.subtitle = (label and label .. " · " or "") .. folder .. r.url
    it.run = function() launch(r.app, r.dir, r.url) end
    it.actions[#it.actions + 1] = {
      "Open with Default Browser",
      icon = "symbol:globe",
      run = function()
        if not zwei.open(r.url) then zwei.fail("Couldn’t open the URL") end
      end,
    }
    return it
  end
end

local function profiles(args)
  local module = "zwei.kit.browser.profiles"
  if not zwei._task.current() then return require(module).work(args) end
  local result, err = zwei.worker(module, args)
  if not result then error(zwei._task.plain(err), 0) end
  return result
end

local function from(rows, app, info)
  for _, row in ipairs(rows) do
    row.app, row.dir, row.profile = app, info.dir, info.name
  end
  return rows
end

local function open(ids)
  return { "open", "Open URL", params = { { "url", "url" } }, run = function(p) u.open(M.pick(ids), p.url) end }
end

local AT_TAB <const> = {
  { "window", "number" },
  { "index", "number" },
  { "app", "string", opt = true, hint = "bundle id; the running one when empty" },
  { "tab_id", "string", "Tab ID", opt = true, hint = "identify the tab if its position changes" },
}

local function scripted(o, ids, fam)
  for _, id in ipairs(ids) do
    apps[id] = { kit = o.name, family = fam }
  end
  local function front() return M.front(M.pick(ids)) or {} end
  local function at(p)
    local app = (p.app or "") ~= "" and p.app or M.pick(ids)
    assert(zwei.tbl.index(ids, app), ("%s is not a %s bundle id"):format(tostring(app), o.title))
    local w, i = math.tointeger(p.window), math.tointeger(p.index)
    if not w or not i or i < 1 then error("Enter a window ID and a positive tab index", 0) end
    return {
      window = w,
      index = i,
      app = app,
      snapshot = p.snapshot or p.tab_id ~= nil,
      tab_id = p.tab_id,
      url = p.url or "",
      title = p.title or "",
    }
  end
  local actions = {
    open(ids),
    { "front", "Current Tab", returns = "{title, url} or nil", run = function() return M.front(M.pick(ids)) end },
    { "url", "Current URL", returns = "URL of the front tab", run = function() return front().url end },
    { "title", "Current Title", returns = "title of the front tab", run = function() return front().title end },
    { "focus", "Switch to Tab", params = AT_TAB, run = function(p) M.focus(at(p)) end },
    { "close", "Close Tab", params = AT_TAB, run = function(p) M.close(at(p)) end },
  }
  if o.js ~= false then
    actions[#actions + 1] = {
      "js",
      "Run JavaScript",
      params = { { "code", "string" } },
      returns = "result of the script",
      summary = fam == "safari" and "Needs Develop › Allow JavaScript from Apple Events"
        or "Needs Allow JavaScript from Apple Events",
      run = function(p) return M.tell(M.pick(ids), fam == "safari" and SAFARI_JS or CHROME_JS, p.code) end,
    }
  end
  return {
    name = o.name,
    title = o.title,
    app = ids,
    url = o.url,
    summary = o.summary,
    actions = actions,
    sources = {
      {
        "tabs",
        "Tabs",
        returns = "{title, url, window, window_title, index, tab_id, active, incognito, app}",
        ttl = 3,
        run = function()
          local out = {}
          for _, id in ipairs(running(ids)) do
            for _, t in ipairs(M.tabs(id)) do
              out[#out + 1] = t
            end
          end
          return out
        end,
        item = M.tab,
      },
    },
  }
end

local PROFILE <const> = { "profile", "string", opt = true, hint = "folder or name; the last used when empty" }

function M.chromium(o)
  local ids, dirs = {}, {}
  for i, a in ipairs(o.apps) do
    ids[i], dirs[a[1]] = a[1], home(a[2])
  end
  o.summary = o.summary or "Tabs, history, bookmarks and profiles"
  local k = scripted(o, ids, o.arc and "arc" or "chrome")
  for id, dir in pairs(dirs) do
    apps[id].root = dir
  end

  local function list()
    local id = M.pick(ids)
    local out = profiles { root = dirs[id], list = true }
    for _, row in ipairs(out) do
      row.app = id
    end
    return out
  end

  local a = k.actions
  a[#a + 1] = {
    "profile",
    "Open Profile",
    params = { { "profile", "string", hint = "Default, Profile 1, … or its name" } },
    run = function(p)
      local id = M.pick(ids)
      launch(id, profiles({ root = dirs[id], profile = p.profile }).dir)
    end,
  }
  if not o.arc then
    a[#a + 1] = {
      "window",
      "New Window",
      params = { { "url", "url", opt = true }, { "incognito", "bool", "Private", default = false } },
      run = function(p) M.tell(M.pick(ids), NEW, tostring(p.incognito), p.url or "") end,
    }
  end

  local s = k.sources
  s[#s + 1] = {
    "history",
    "History",
    params = { { "query", "string", opt = true }, PROFILE },
    returns = "{title, url, time, app, profile}",
    ttl = 30,
    run = function(p)
      local where = p.query and [[WHERE url LIKE ?1 ESCAPE '\' OR title LIKE ?1 ESCAPE '\']] or ""
      local id = M.pick(ids)
      local info = profiles { root = dirs[id], profile = p.profile }
      local rows = M.sql(
        info.path .. "/History",
        "SELECT title, url, last_visit_time / 1000000 - 11644473600 AS time FROM urls "
          .. where
          .. " ORDER BY last_visit_time DESC LIMIT 200",
        { M.contains(p.query) }
      )
      return from(rows, id, info)
    end,
    item = visit("symbol:clock"),
  }
  s[#s + 1] = {
    "bookmarks",
    "Bookmarks",
    params = { PROFILE },
    returns = "{title, url, folder, app, profile}",
    ttl = 60,
    run = function(p)
      local id = M.pick(ids)
      local info = profiles { root = dirs[id], profile = p.profile, bookmarks = true }
      return from(info.rows, id, info)
    end,
    item = visit("symbol:bookmark"),
  }
  s[#s + 1] = {
    "profiles",
    "Profiles",
    returns = "{app, dir, name, user}",
    ttl = 60,
    run = list,
    item = function(x)
      return {
        title = x.name,
        subtitle = x.user or x.dir,
        icon = "symbol:person.crop.circle",
        run = function() launch(x.app, x.dir) end,
      }
    end,
  }
  return k
end

function M.webkit(o)
  o.summary = o.summary or "Open URLs and switch tabs"
  return scripted(o, o.apps, "safari")
end

function M.gecko(o)
  local ids, dir = o.apps, home(o.dir)
  for _, id in ipairs(ids) do
    apps[id] = { kit = o.name }
  end

  local function query(sql, params)
    local id = M.pick(ids)
    local info = profiles { root = dir, gecko = true }
    if not info.path then return {} end
    return from(M.sql(info.path .. "/places.sqlite", sql, params), id, info)
  end

  return {
    name = o.name,
    title = o.title,
    app = ids,
    url = o.url,
    summary = o.summary or "Open URLs, private windows, history and bookmarks",
    actions = {
      open(ids),
      {
        "private",
        "New Private Window",
        params = { { "url", "url", opt = true } },
        run = function(p) u.sh { "open", "-n", "-b", M.pick(ids), "--args", "--private-window", p.url } end,
      },
    },
    sources = {
      {
        "history",
        "History",
        params = { { "query", "string", opt = true } },
        returns = "{title, url, time, app, profile}",
        ttl = 30,
        run = function(p)
          local where = p.query and [[AND (url LIKE ?1 ESCAPE '\' OR title LIKE ?1 ESCAPE '\')]] or ""
          return query(
            "SELECT title, url, last_visit_date / 1000000 AS time FROM moz_places WHERE last_visit_date "
              .. "IS NOT NULL "
              .. where
              .. " ORDER BY last_visit_date DESC LIMIT 200",
            { M.contains(p.query) }
          )
        end,
        item = visit("symbol:clock"),
      },
      {
        "bookmarks",
        "Bookmarks",
        returns = "{title, url, app, profile}",
        ttl = 60,
        run = function()
          return query(
            "SELECT b.title AS title, p.url AS url FROM moz_bookmarks b JOIN moz_places p ON b.fk = p.id "
              .. "WHERE b.type = 1 AND p.url NOT LIKE 'place:%' ORDER BY b.lastModified DESC"
          )
        end,
        item = visit("symbol:bookmark"),
      },
    },
  }
end

return M
