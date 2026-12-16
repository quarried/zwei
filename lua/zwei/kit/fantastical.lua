local u = require("zwei.kit").util

local ID <const> = "com.flexibits.fantastical2.mac"

local function open(path) u.need(zwei.open("x-fantastical3://" .. path), "Could not open Fantastical") end

local PARSE <const> = [[
on run argv
  tell application id "com.flexibits.fantastical2.mac"
    if (item 3 of argv) is "" then
      parse sentence (item 1 of argv) notes (item 2 of argv) add immediately ((item 4 of argv) is "true")
    else
      parse sentence (item 1 of argv) notes (item 2 of argv) calendarName (item 3 of argv) add immediately ((item 4 of argv) is "true")
    end if
  end tell
end run]]

return {
  name = "fantastical",
  title = "Fantastical",
  app = ID,
  url = "https://flexibits.com/fantastical",
  summary = "Natural-language events and tasks, jump to dates",
  actions = {
    {
      "add",
      "Quick Add",
      params = {
        { "text", "string", "Sentence", hint = "Lunch with Sam tomorrow at noon" },
        { "notes", "string", opt = true },
        { "calendar", "string", opt = true },
        { "now", "bool", "Add Immediately", default = true },
      },
      run = function(p) u.osa(PARSE, p.text, p.notes or "", p.calendar or "", tostring(p.now)) end,
    },
    {
      "draft",
      "Open Quick Add",
      params = { { "text", "string", "Sentence", opt = true } },
      run = function(p) open("parse?s=" .. zwei.url.encode(p.text or "")) end,
    },
    {
      "show",
      "Show Date",
      params = { { "date", "date", default = "today" }, { "mini", "bool", "In Menu Bar", default = false } },
      run = function(p) open("show/" .. (p.mini and "mini" or "calendar") .. "/" .. os.date("%Y-%m-%d", p.date)) end,
    },
    {
      "search",
      "Search",
      params = { { "query", "string" } },
      run = function(p) open("search?query=" .. zwei.url.encode(p.query)) end,
    },
  },
  sources = {
    {
      "agenda",
      "Agenda",
      summary = "Events from Apple Calendar with links to Fantastical",
      params = { { "days", "number", default = 1 } },
      returns = "{title, start, stop, calendar, id, allday, location}",
      ttl = 120,
      run = function(p) return require("zwei.kit").get("calendar").events(p.days) end,
      item = function(e)
        local row = require("zwei.builtin.agenda.event")(e)
        row.action = "Show Day in Fantastical"
        row.run = function() zwei.kit.run("fantastical", "show", { date = e.start }) end
        return row
      end,
    },
  },
}
