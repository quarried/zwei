local M = {}
local names <const> = {
  reminders = "Reminders",
  calendar = "Calendar",
  things = "Things",
  todoist = "Todoist",
  fantastical = "Fantastical",
}

function M.provider(event)
  local app = zwei.nl.opt(event and "calendar" or "tasks", "auto")
  if names[app] then return app end
  return event and "calendar" or "reminders"
end

function M.name(app) return names[app] end

local function stamp(d)
  if not d then return "" end
  return os.date(d.time and "%Y-%m-%d %H:%M" or "%Y-%m-%d", d.t)
end

local function recurrence(app, r)
  if app ~= "calendar" and app ~= "reminders" or r.sun then return nil end
  if not r.interval and r.freq == "weekday" then return { freq = "week", days = { 2, 3, 4, 5, 6 } } end
  if not r.interval and r.freq == "weekend" then return { freq = "week", days = { 1, 7 } } end
  if r.freq == "day" or r.freq == "week" or r.freq == "month" or r.freq == "year" then
    return { freq = r.freq, days = r.days, interval = r.interval }
  end
end

function M.supports(app, d) return not d or not d.recur or recurrence(app, d.recur) ~= nil end

function M.plan(app, title, d, length, location)
  local p = { title = title }
  if d and d.recur then p.recurrence = assert(recurrence(app, d.recur), "Unsupported repeat schedule") end
  if app == "calendar" then
    p.start, p.allday, p.location = d.t, not d.time, location
    p.duration = length or (d.finish and d.finish - d.t) or (p.allday and 86400 or 3600)
  elseif app == "reminders" then
    p.due, p.allday = d and d.t, d and not d.time
  elseif app == "things" then
    p.when = d and stamp(d):gsub(" ", "@")
  else
    p = { text = zwei.str.trim(title .. " " .. stamp(d)) }
    if app == "fantastical" then
      p.calendar, p.now = zwei.option.get("fantastical.calendar", ""), false
      if location then p.text = title .. " at " .. location .. " " .. stamp(d) end
      if d.time then p.text = p.text .. " to " .. stamp { t = d.finish or d.t + (length or 3600), time = true } end
    end
  end
  return { kit = app, action = "add", params = p }
end

local function calendars()
  local choices, ids, default = {}, {}, nil
  for _, c in ipairs(zwei.kit.run("calendar", "calendars")) do
    if c.writable then
      local label = c.name .. (c.source and " · " .. c.source or "")
      if ids[label] then label = label .. " · " .. c.id end
      choices[#choices + 1], ids[label] = label, c.id
      if c.preferred then default = label end
    end
  end
  if #choices == 0 then zwei.fail("Add a writable calendar in Calendar first") end
  if not default then
    default = "Choose a calendar"
    table.insert(choices, 1, default)
  end
  return { "Calendar", key = "destination", choices = choices, default = default }, ids
end

local function fields(app, p, d)
  if p.text then
    local f = { { "Sentence", p.text, key = "text" } }
    if app == "fantastical" then f[2] = { "Calendar", p.calendar, key = "calendar", hint = "Default calendar" } end
    return f
  end
  local event = app == "calendar"
  local f = {
    { "Title", p.title, key = "title" },
    { event and "Starts" or "Due", stamp(d), key = "date", hint = "Tomorrow or Friday at 3pm" },
  }
  local ids
  if event then
    local duration = p.allday and "1h" or zwei.time.fmt(p.duration, "short")
    if p.duration >= 3600 and p.duration % 60 ~= 0 then duration = duration .. (p.duration % 60) .. "s" end
    f[3] = { "Duration", duration, key = "duration", hint = "For timed events" }
    f[4], ids = calendars()
    f[5] = { "Location", p.location, key = "location" }
  else
    f[3] = { app == "things" and "Project or area" or "List", key = "list", hint = "Default" }
  end
  if d and d.recur then
    f[#f + 1] = { "Repeat", zwei.nl.label { t = d.t, recur = d.recur }, key = "repeats", hint = "Every Friday" }
  end
  f[#f + 1] = { "Notes", key = "notes" }
  return f, ids
end

local function prepare(app, v, d, ids)
  if v.text then
    if not v.text:find("%S") then return nil, "Enter a sentence." end
    if app == "fantastical" then v.now = false end
    return v
  end
  if not v.title:find("%S") then return nil, "Enter a title." end
  local when = d
  if v.date ~= stamp(d) then
    when = zwei.nl.date(v.date, { native = false })
    if v.date ~= "" and not when then return nil, "Check the date and time." end
    if when and when.recur then return nil, "Use the app to set a repeat schedule." end
    if when and when.finish and not ids then return nil, "Enter a single due time." end
  end
  local length
  if ids then
    if not ids[v.destination] then return nil, "Choose a writable calendar." end
    if not when then return nil, "Enter a start date." end
    length = when.time and zwei.nl.duration(v.duration) or nil
    if when.finish and when ~= d then length = when.finish - when.t end
    if when.time and (not length or length < 1) then return nil, "Enter a positive duration." end
  end
  if v.repeats then
    if not when then return nil, "Enter the first date." end
    local repeat_date = zwei.nl.date(v.repeats, { native = false })
    local rule = repeat_date and repeat_date.recur and not repeat_date.time and recurrence(app, repeat_date.recur)
    if not rule then return nil, "Enter a repeat schedule such as “Every Friday”." end
    if rule.freq == "month" and v.repeats:match(" %d+%a*$") and repeat_date.recur.day ~= os.date("*t", when.t).day then
      return nil, "Choose a first date that matches the monthly repeat."
    end
    if rule.days and not zwei.tbl.index(rule.days, os.date("*t", when.t).wday) then
      return nil, "Choose a first date that matches the repeat schedule."
    end
    when = { t = when.t, time = when.time, recur = repeat_date.recur }
  end
  local p = M.plan(app, v.title, when, length).params
  p.calendar_id, p.location, p.list, p.notes = ids and ids[v.destination], v.location, v.list, v.notes
  return p
end

function M.edit(plan, d)
  local app, p = plan.kit, plan.params
  if not M.supports(app, d) then return zwei.fail("Set repeating dates in " .. names[app]) end
  if app == "calendar" or app == "reminders" and p.recurrence then
    if not require("zwei.builtin.agenda.day").access(d, app) then return false end
  end
  local f, ids = fields(app, p, d)
  local prompt = app == "calendar" and "A date without a time creates an all-day event." or nil
  local event = app == "calendar" or app == "fantastical"
  while true do
    local v = zwei.form(f, {
      title = names[app] .. (event and " · New Event" or " · New Reminder"),
      prompt = prompt,
      ok = app == "fantastical" and "Review" or "Add",
    })
    if not v then return false end
    local params, err = prepare(app, v, d, ids)
    if params then
      local id = zwei.kit.run(app, "add", params)
      local opened = app == "fantastical" or app == "things" or app == "todoist" and not id
      zwei.toast((opened and "Opened in " or "Added to ") .. names[app])
      zwei.refresh()
      return false
    end
    for _, field in ipairs(f) do
      field[2] = v[field.key]
    end
    prompt = err
  end
end

return M
