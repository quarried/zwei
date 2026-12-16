local day <const> = require "zwei.builtin.agenda.day"
local ICON <const> = "symbol:calendar"
local SOURCE <const> = "agenda.events"

return {
  name = "agenda",
  title = "Agenda",
  icon = ICON,
  needs = { "host", "kit:calendar" },
  options = {
    { "days", 7, type = "int", min = 1, max = 90, title = "Days to Show", group = "Events" },
    { "hide_finished", true, title = "Hide Ended Events", group = "Events" },
    { "hide_all_day", false, title = "Hide All-Day Events", group = "Events" },
    { "blocks", true, title = "Show Open Time on Selected Days", group = "Availability" },
    { "start_hour", 9, type = "int", min = 0, max = 23, title = "Start Hour", group = "Availability" },
    { "end_hour", 17, type = "int", min = 1, max = 24, title = "End Hour", group = "Availability" },
    { "minimum", 30, type = "int", min = 5, max = 240, title = "Minimum Minutes", group = "Availability" },
  },
  sources = {
    {
      name = SOURCE,
      title = "Agenda",
      icon = ICON,
      prefix = not zwei.headless and "agenda" or nil,
      root = not zwei.headless,
      frecency = false,
      ttl = 15,
      items = day.items,
      query = day.query,
    },
  },
  commands = {
    {
      "New Event",
      icon = "symbol:calendar.badge.plus",
      keywords = { "calendar", "schedule meeting", "appointment" },
      keep_open = true,
      run = function()
        local draft = require "zwei.builtin.agenda.draft"
        local now = os.time()
        local d = { t = now - now % 60 + (30 - os.date("*t", now).min % 30) * 60, time = true }
        return draft.edit(draft.plan(draft.provider(true), "", d), d)
      end,
    },
    {
      "Agenda",
      icon = ICON,
      keywords = { "calendar", "schedule", "meeting", "events", "upcoming" },
      view = {
        title = "Agenda",
        icon = ICON,
        placeholder = "Search events and calendars",
        source = SOURCE,
        empty = {
          icon = ICON,
          title = "No Matching Events",
          subtitle = "Try another search or adjust the date range.",
          action = { "Agenda Settings", run = function() zwei.settings.open("agenda") end },
        },
      },
    },
  },
  setup = function()
    zwei.option.watch("agenda", function() zwei.refresh(SOURCE) end)
    zwei.on("calendar.changed", function() zwei.refresh(SOURCE) end)
    zwei.on("zwei.show", function() zwei.refresh(SOURCE) end)
  end,
}
