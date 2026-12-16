local u = require("zwei.kit").util

local ID <const> = "com.apple.reminders"

local ADD <const> = u.DATE
  .. [[
on run argv
  tell application id "com.apple.reminders"
    if (item 2 of argv) is "" then
      set l to default list
    else
      set matches to (every list whose name is (item 2 of argv))
      if (count of matches) is not 1 then error "Choose a unique reminder list"
      set l to first item of matches
    end if
    set props to {name:(item 1 of argv), priority:((item 5 of argv) as integer)}
    if (item 3 of argv) is not "" then
      if (item 6 of argv) is "true" then
        set props to props & {allday due date:my mkdate(item 3 of argv)}
      else
        set props to props & {due date:my mkdate(item 3 of argv)}
      end if
    end if
    if (item 4 of argv) is not "" then set props to props & {body:(item 4 of argv)}
    tell l to set r to make new reminder with properties props
    return id of r
  end tell
end run]]

local COMPLETE <const> = [[
on run argv
  tell application id "com.apple.reminders" to set completed of reminder id (item 1 of argv) to true
end run]]

local SHOW <const> = [[
on run argv
  tell application id "com.apple.reminders"
    show reminder id (item 1 of argv)
    activate
  end tell
end run]]

local LIST <const> = [[
var app = Application("com.apple.reminders");
var lists = argv[0] ? [app.lists.byName(argv[0])] : app.lists();
var out = [];
lists.forEach(function (l) {
  var rs = l.reminders.whose({ completed: false });
  var names = rs.name(), ids = rs.id(), due = rs.dueDate(), flagged = rs.flagged(), list = l.name();
  for (var i = 0; i < names.length; i++) {
    out.push({ title: names[i], id: ids[i], list: list, flagged: flagged[i],
               due: due[i] ? Math.floor(due[i].getTime() / 1000) : null });
  }
});
return out;]]

local LISTS <const> = [[
var app = Application("com.apple.reminders");
var names = app.lists.name(), ids = app.lists.id();
return names.map(function (n, i) { return { name: n, id: ids[i] }; });]]

local PRIORITY <const> = { none = 0, high = 1, medium = 5, low = 9 }

local function due(r)
  if not r.due then return nil end
  local today = os.date("%Y-%m-%d")
  local day = os.date("%Y-%m-%d", r.due)
  if day == today then return "Today " .. os.date("%H:%M", r.due) end
  return day
end

local function reminder(r)
  local overdue = r.due and r.due < os.time()
  return {
    id = r.id,
    title = r.title,
    subtitle = r.list .. (r.due and (" · " .. due(r)) or ""),
    badge = overdue and "Overdue" or nil,
    icon = overdue and "symbol:exclamationmark.circle" or (r.flagged and "symbol:flag" or "symbol:circle"),
    run = function() u.osa(SHOW, r.id) end,
    action = "Show",
    actions = {
      {
        "Complete",
        key = "cmd+enter",
        icon = "symbol:checkmark.circle",
        run = function()
          u.osa(COMPLETE, r.id)
          zwei.refresh()
        end,
      },
    },
  }
end

local function list(name, date)
  local rows = u.jxa(LIST, name or "") or {}
  local out = {}
  local day = date and os.date("%Y%m%d", date)
  for _, r in ipairs(rows) do
    if type(r.due) ~= "number" then r.due = nil end
    if not day or r.due and os.date("%Y%m%d", r.due) == day then out[#out + 1] = r end
  end
  if day then table.sort(out, function(a, b) return a.due < b.due end) end
  return out
end

return {
  name = "reminders",
  title = "Reminders",
  app = ID,
  summary = "Add, list and complete reminders",
  actions = {
    {
      "add",
      "New Reminder",
      returns = "reminder id",
      params = {
        { "title", "string" },
        { "list", "string", opt = true },
        { "due", "date", opt = true, hint = "tomorrow 9am" },
        { "notes", "string", opt = true },
        { "priority", "enum", choices = { "none", "low", "medium", "high" }, default = "none" },
        { "allday", "bool", "Date Only", default = false },
      },
      run = function(p)
        if p.recurrence then
          if zwei.headless then error("Use the Zwei app for repeating reminders", 0) end
          p.priority = PRIORITY[p.priority]
          local r = zwei._task.call(function(done) _zwei_native.host_async("reminders.add", p, done) end)
          if not r or r.error then error(r and r.error or "Could not reach Reminders", 0) end
          return r.id
        end
        return u.osa(
          ADD,
          p.title,
          p.list or "",
          u.asdate(p.due),
          p.notes or "",
          PRIORITY[p.priority],
          tostring(p.allday)
        )
      end,
    },
    {
      "complete",
      "Complete Reminder",
      params = { { "id", "string", "Reminder ID" } },
      run = function(p) u.osa(COMPLETE, p.id) end,
    },
    {
      "show",
      "Show Reminder",
      params = { { "id", "string", "Reminder ID" } },
      run = function(p) u.osa(SHOW, p.id) end,
    },
  },
  sources = {
    {
      "reminders",
      "Incomplete",
      params = { { "list", "string", opt = true }, { "date", "date", opt = true } },
      returns = "{title, id, list, due, flagged}",
      ttl = 20,
      run = function(p) return list(p.list, p.date) end,
      item = reminder,
    },
    {
      "today",
      "Due Today",
      returns = "{title, id, list, due, flagged}",
      ttl = 20,
      run = function() return list(nil, os.time()) end,
      item = reminder,
    },
    {
      "lists",
      "Lists",
      returns = "{name, id}",
      ttl = 120,
      run = function() return u.jxa(LISTS) or {} end,
      item = function(l) return { title = l.name, icon = "symbol:list.bullet" } end,
    },
  },
}
