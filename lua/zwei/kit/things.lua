local u = require("zwei.kit").util

local ID <const> = "com.culturedcode.ThingsMac"

local LISTS <const> = {
  today = "TMTodayListSource",
  inbox = "TMInboxListSource",
  upcoming = "TMCalendarListSource",
  anytime = "TMNextListSource",
  someday = "TMSomedayListSource",
  logbook = "TMLogbookListSource",
}
local VIEWS <const> = { "today", "inbox", "upcoming", "anytime", "someday", "logbook" }

local TODOS <const> = [[
var app = Application("com.culturedcode.ThingsMac");
var todos = argv[1] ? app.toDos.whose({status: "open"}) : app.lists.byId(argv[0]).toDos;
var names = todos.name(), ids = todos.id(), due = todos.dueDate(), tags = todos.tagNames();
var start = argv[1] ? todos.activationDate() : [];
function time(x) { return x && typeof x.getTime === "function" ? Math.floor(x.getTime() / 1000) : null; }
function matches(t) { return t !== null && t >= Number(argv[1]) && t < Number(argv[2]); }
var out = [];
for (var i = 0; i < names.length; i++) {
  var d = time(due[i]), s = time(start[i]);
  if (argv[1] && !matches(s) && !matches(d)) continue;
  out.push({ title: names[i], id: ids[i], tags: tags[i] || "", due: d, start: s });
}
return out;]]

local function open(url)
  if not zwei.open(url) then error("Could not open Things", 0) end
end

local COMPLETE <const> = [[
on run argv
  tell application id "com.culturedcode.ThingsMac" to set status of to do id (item 1 of argv) to completed
end run]]

local function todo(t)
  local due = type(t.due) == "number" and ("Due " .. zwei.time.stamp(t.due, "date")) or nil
  return {
    id = t.id,
    title = t.title,
    subtitle = zwei.str.join(" · ", t.tags, due),
    icon = "symbol:square",
    run = function() open("things:///show?id=" .. t.id) end,
    action = "Show",
    actions = {
      {
        "Complete",
        key = "cmd+enter",
        icon = "symbol:checkmark.square",
        run = function()
          u.osa(COMPLETE, t.id)
          zwei.refresh()
        end,
      },
    },
  }
end

return {
  name = "things",
  title = "Things",
  app = ID,
  url = "https://culturedcode.com/things/",
  summary = "Add, browse and complete to-dos",
  actions = {
    {
      "add",
      "New To-Do",
      params = {
        { "title", "string" },
        { "notes", "string", opt = true },
        { "when", "string", opt = true, hint = "today, tomorrow, evening, 2026-12-24" },
        { "deadline", "string", opt = true },
        { "tags", "string", opt = true, hint = "comma separated" },
        { "list", "string", opt = true, hint = "project or area" },
        { "reveal", "bool", default = false },
      },
      run = function(p)
        open(zwei.url.build("things:///add", {
          title = p.title,
          notes = p.notes,
          when = p.when,
          deadline = p.deadline,
          tags = p.tags,
          list = p.list,
          reveal = p.reveal and "true" or nil,
        }))
      end,
    },
    {
      "show",
      "Show List",
      params = { { "view", "enum", choices = VIEWS } },
      run = function(p) open("things:///show?id=" .. p.view) end,
    },
    {
      "search",
      "Search",
      params = { { "query", "string" } },
      run = function(p) open("things:///search?query=" .. zwei.url.encode(p.query)) end,
    },
    {
      "complete",
      "Complete To-Do",
      params = { { "id", "string", "To-Do ID" } },
      run = function(p) u.osa(COMPLETE, p.id) end,
    },
  },
  sources = {
    {
      "todos",
      "To-Dos",
      params = {
        { "list", "enum", choices = VIEWS, default = "today" },
        { "date", "date", opt = true, hint = "Scheduled or due on this day, across lists" },
      },
      returns = "{title, id, tags, due, start}",
      ttl = 30,
      run = function(p)
        if not u.running(ID) then error("Open Things and try again", 0) end
        if not p.date then return u.jxa(TODOS, LISTS[p.list]) end
        local d = os.date("*t", p.date)
        local function midnight(offset)
          return os.time { year = d.year, month = d.month, day = d.day + offset, hour = 0 }
        end
        return u.jxa(TODOS, LISTS[p.list], tostring(midnight(0)), tostring(midnight(1)))
      end,
      item = todo,
    },
  },
}
