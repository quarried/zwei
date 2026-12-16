local u = require("zwei.kit").util
local N <const> = _zwei_native
local task <const> = zwei._task

local ID <const> = "com.apple.iCal"
local ICON <const> = "symbol:calendar"

local EVENTS <const> = u.DATE
  .. [[
on run argv
  set d1 to my mkdate(item 1 of argv)
  set d2 to my mkdate(item 2 of argv)
  set base to my mkdate("2001 01 01 43200")
  set US to character id 31
  set RS to character id 30
  set out to ""
  tell application id "com.apple.iCal"
    repeat with c in calendars
      set cn to name of c
      repeat with e in (every event of c whose start date < d2 and end date > d1)
        set loc to location of e
        if loc is missing value then set loc to ""
        set out to out & (summary of e) & US & ((start date of e) - base) & US & ((end date of e) - base) & US & cn & US & (uid of e) & US & (allday event of e) & US & loc & RS
      end repeat
    end repeat
  end tell
  return out
end run]]

local ADD <const> = u.DATE
  .. [[
on run argv
  set d1 to my mkdate(item 2 of argv)
  set d2 to my mkdate(item 3 of argv)
  tell application id "com.apple.iCal"
    set matches to (every calendar whose name is (item 4 of argv) and writable is true)
    if (count of matches) is not 1 then error "Choose a unique writable calendar"
    set c to first item of matches
    set e to make new event at end of events of c with properties {summary:(item 1 of argv), start date:d1, end date:d2, allday event:((item 7 of argv) is "true")}
    if (item 5 of argv) is not "" then set location of e to (item 5 of argv)
    if (item 6 of argv) is not "" then set description of e to (item 6 of argv)
    return uid of e
  end tell
end run]]

local SHOW <const> = u.DATE
  .. [[
on run argv
  tell application id "com.apple.iCal"
    view calendar at my mkdate(item 1 of argv)
    switch view to day view
    activate
  end tell
end run]]

local CALENDARS <const> = [[
var app = Application("com.apple.iCal");
var names = app.calendars.name(), writable = app.calendars.writable();
return names.map(function (n, i) { return { name: n, writable: writable[i] }; });]]

local function day(offset, at)
  local t = os.date("*t", at or os.time())
  return os.time { year = t.year, month = t.month, day = t.day + offset, hour = 0 }
end

local function script_events(from, to)
  local base = os.time { year = 2001, month = 1, day = 1, hour = 12 }
  local rows = u.rows(
    u.osa(EVENTS, u.asdate(from), u.asdate(to)),
    { "title", "start", "stop", "calendar", "id", "allday", "location" }
  )
  for _, r in ipairs(rows) do
    r.start = base + math.floor(tonumber(r.start) or 0)
    r.stop = base + math.floor(tonumber(r.stop) or 0)
    r.allday = r.allday == "true"
  end
  return rows
end

local function host(op, p)
  local result = task.call(function(done) N.host_async("calendar." .. op, p, done) end)
  if not result then error("Could not reach Calendar", 0) end
  if result.error then error(result.error, 0) end
  return result
end

local function events(p)
  local days = math.min(90, math.max(1, math.floor(p.days)))
  local rows
  if zwei.headless then
    rows = script_events(day(0, p.start), day(days, p.start))
  else
    local result = host("events", { days = days, start = p.start })
    if result.status == "unknown" then error("Open Agenda to allow Calendar access", 0) end
    if result.status ~= "granted" then error("Allow full Calendar access in System Settings", 0) end
    rows = result.events or {}
  end
  local now, out = os.time(), {}
  for _, e in ipairs(rows) do
    e.start, e.stop = math.floor(e.start), math.floor(e.stop)
    if (not p.hide_finished or e.stop > now) and (not p.hide_all_day or not e.allday) then out[#out + 1] = e end
  end
  table.sort(out, function(a, b)
    if a.start ~= b.start then return a.start < b.start end
    if a.allday ~= b.allday then return a.allday end
    if a.title ~= b.title then return a.title < b.title end
    if a.calendar ~= b.calendar then return a.calendar < b.calendar end
    return a.id < b.id
  end)
  return out
end

return {
  name = "calendar",
  title = "Calendar",
  app = ID,
  summary = "Upcoming events, quick add and jump to a day",
  actions = {
    {
      "add",
      "New Event",
      returns = "event uid",
      params = {
        { "title", "string" },
        { "start", "date", hint = "tomorrow 14:00" },
        { "duration", "duration", default = "1h" },
        { "calendar", "string", opt = true },
        { "location", "string", opt = true },
        { "notes", "string", opt = true },
        { "allday", "bool", "All Day", default = false },
        { "calendar_id", "string", "Calendar ID", opt = true },
      },
      run = function(p)
        if p.duration <= 0 then error("Enter a positive event duration", 0) end
        if p.allday then
          p.start = day(0, p.start)
          p.stop = day(math.ceil(p.duration / 86400), p.start)
        else
          p.stop = p.start + p.duration
        end
        if not zwei.headless then
          if N.host("perm", { name = "calendar" }) == "unknown" then host("access", {}) end
          return host("add", p).id
        end
        if p.recurrence then error("Use the Zwei app for repeating events", 0) end
        if not p.calendar or p.calendar_id then error("Supply a unique calendar name in headless mode", 0) end
        return u.osa(
          ADD,
          p.title,
          u.asdate(p.start),
          u.asdate(p.stop),
          p.calendar,
          p.location or "",
          p.notes or "",
          tostring(p.allday)
        )
      end,
    },
    {
      "show",
      "Show Day",
      params = { { "date", "date", default = "today" } },
      run = function(p) u.osa(SHOW, u.asdate(p.date)) end,
    },
  },
  sources = {
    {
      "events",
      "Upcoming Events",
      summary = "Calendar events from a local day, including recurring instances in the Zwei app",
      params = {
        { "days", "number", default = 1 },
        { "hide_finished", "bool", default = false },
        { "hide_all_day", "bool", default = false },
        { "start", "date", opt = true },
      },
      returns = "{title, start, stop, calendar, id, allday, location, calendar_id?, occurrence?, url?, meeting_url?, free?}",
      ttl = 30,
      run = events,
      item = require("zwei.builtin.agenda.event"),
    },
    {
      "calendars",
      "Calendars",
      returns = "{name, writable, id?, source?, preferred?}",
      ttl = 300,
      run = function()
        if zwei.headless then return u.jxa(CALENDARS) or {} end
        return host("list", {}).calendars
      end,
      item = function(c)
        return { title = c.name, subtitle = not c.writable and "read only" or nil, icon = "symbol:calendar" }
      end,
    },
  },
}
