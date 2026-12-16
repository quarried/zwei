local K = require "zwei.kit"
local fc = K.fantastical

local ICON <const> = "symbol:calendar"

local function add(text, now)
  fc.add { text = text, calendar = zwei.opt.fantastical.calendar, now = now }
  zwei.toast(now and ("Added “" .. text .. "”") or "Opened in Fantastical", { icon = ICON })
end

local function rows(text, fallback)
  text = zwei.str.trim(text)
  if text == "" then
    if fallback then return {} end
    return {
      {
        title = "Type an event or task",
        subtitle = "Lunch with Sam tomorrow at noon · Call mom /task",
        icon = ICON,
        disabled = "Type something first",
      },
    }
  end
  local now = zwei.opt.fantastical.immediate
  local action = now and "Add Immediately" or "Review in Fantastical"
  local other = now and "Review in Fantastical" or "Add Immediately"
  local title = fallback and ((now and "Add “" or "Review “") .. text .. "” in Fantastical") or text
  local calendar = zwei.opt.fantastical.calendar
  return {
    {
      title = title,
      subtitle = calendar ~= "" and calendar or "Default Calendar",
      icon = ICON,
      action = action,
      run = function() add(text, now) end,
      actions = {
        {
          other,
          key = "cmd+enter",
          icon = now and "symbol:square.and.pencil" or "symbol:calendar.badge.plus",
          run = function() add(text, not now) end,
        },
      },
    },
  }
end

local function agenda(days)
  return function()
    return {
      title = days == 1 and "Today" or ("Next " .. days .. " Days"),
      icon = ICON,
      placeholder = "Search events",
      items = function() return K.items("fantastical", "agenda", { days = days }) end,
      empty = {
        icon = "calendar",
        title = "No Events",
        subtitle = days == 1 and "Nothing on your calendar today." or ("Nothing in the next " .. days .. " days."),
      },
    }
  end
end

return {
  name = "fantastical",
  title = "Fantastical",
  icon = ICON,
  order = 60,
  needs = "kit:fantastical",
  options = {
    { "calendar", "", title = "Default Calendar", group = "Quick Add" },
    { "immediate", false, title = "Add Immediately on Return", group = "Quick Add" },
    { "days", 7, type = "int", min = 1, max = 31, title = "Agenda Days", group = "Agenda" },
  },
  commands = {
    {
      "Fantastical: Quick Add",
      icon = ICON,
      keywords = { "event", "calendar", "task", "schedule" },
      view = {
        title = "Quick Add",
        icon = ICON,
        placeholder = "Lunch with Sam tomorrow at noon",
        query = function(q) return rows(q) end,
      },
    },
    { "Fantastical: Today", icon = ICON, keywords = { "agenda", "calendar" }, view = agenda(1) },
    {
      "Fantastical: Agenda",
      icon = ICON,
      keywords = { "upcoming", "week" },
      view = function() return agenda(zwei.opt.fantastical.days)() end,
    },
    { "Fantastical: Show Today", icon = ICON, run = function() fc.show { date = "today" } end },
    {
      "Fantastical: Show Date…",
      icon = ICON,
      run = function()
        local d = zwei.ask("Date", { placeholder = "fri, 2026-12-24, in 3d", icon = ICON })
        if d and d ~= "" then fc.show { date = d } end
      end,
    },
    {
      "Fantastical: Search…",
      icon = ICON,
      run = function()
        local q = zwei.ask("Search Fantastical", { icon = ICON })
        if q and q ~= "" then fc.search(q) end
      end,
    },
  },
  sources = {
    {
      name = "fantastical.add",
      title = "Add to Fantastical",
      icon = ICON,
      fallback = true,
      query = function(text) return rows(text, true) end,
    },
  },
}
