local N <const> = _zwei_native
local draft <const> = require "zwei.builtin.agenda.draft"
local ICON <const> = "symbol:calendar"
local M = {}

local function refresh()
  zwei.has.reset("perm:calendar")
  zwei.has.reset("perm:reminders")
  zwei.refresh()
  return false
end

local function permission(app)
  app = app or "calendar"
  local state = N.host("perm", { name = app })
  if state == "granted" then return end
  local name = draft.name(app)
  local function request()
    local r = zwei._task.call(
      function(done) N.host_async("calendar.access", { reminders = app == "reminders" }, done) end
    )
    if not r or r.error then
      zwei.toast(r and r.error or "Could not request access", { kind = "error", icon = ICON })
    end
    return refresh()
  end
  if state == "unknown" then
    return {
      title = "Allow " .. name .. " Access",
      subtitle = "Show and add items in " .. name,
      icon = ICON,
      keep_open = true,
      action = "Allow Access",
      run = request,
    }
  end
  return {
    title = "Open " .. name .. " Privacy Settings",
    subtitle = "Give Zwei full " .. name .. " access, then retry",
    icon = "symbol:gearshape",
    action = "Open Settings",
    run = function()
      N.host("perm.ask", { name = app, pane = app == "calendar" and "Privacy_Calendars" or "Privacy_Reminders" })
    end,
  }
end

local function show(d) return zwei.kit.run(draft.provider(true), "show", { date = d.t }) end

function M.access(d, app)
  local row = permission(app)
  if not row then return true end
  local rows = { row, { title = "Retry", icon = "symbol:arrow.clockwise", run = refresh } }
  if app == "calendar" then rows[3] = { title = "Show Day in Calendar", icon = ICON, run = function() show(d) end } end
  local pick = zwei.pick(rows, { title = draft.name(app) .. " Access" })
  if not pick then return false end
  pick.run()
  return pick ~= rows[3] and N.host("perm", { name = app }) == "granted"
end

function M.actions(d, agenda)
  local out = {}
  local function add(title, key, icon, run) out[#out + 1] = { title, key = key, icon = "symbol:" .. icon, run = run } end
  if agenda then add("Open Agenda", "cmd+shift+a", "calendar", function() return M.open(d) end) end
  for _, event in ipairs { true, false } do
    local app = draft.provider(event)
    if draft.supports(app, d) then
      local title = (event and "New Event in " or "New Reminder in ") .. draft.name(app)
      add(
        title,
        event and "cmd+e" or "cmd+r",
        event and "calendar.badge.plus" or "checklist",
        function() return draft.edit(draft.plan(app, "", d), d) end
      )
    end
  end
  if d.rel and d.rel > 0 and not zwei.headless then
    add("Start Timer · " .. zwei.time.fmt(d.rel, "long"), "cmd+t", "timer", function()
      local ok, err = zwei.pkg.run("countdown.start_timer", { text = tostring(d.rel) })
      if not ok and err then zwei.fail(err) end
    end)
  end
  add("Show Day in " .. draft.name(draft.provider(true)), "cmd+o", "calendar", function() return show(d) end)
  local iso = os.date(d.time and "!%Y-%m-%dT%H:%M:%SZ" or "%Y-%m-%d", d.t)
  if d.finish then iso = iso .. "/" .. os.date("!%Y-%m-%dT%H:%M:%SZ", d.finish) end
  add("Copy ISO · " .. iso, "cmd+shift+c", "doc.on.doc", function() zwei.clip.copy(iso) end)
  local text = zwei.time.stamp(d.t, "long") .. (d.time and " · " .. zwei.nl.clock(d.t) or "")
  add("Copy " .. text, nil, "doc.on.doc", function() zwei.clip.copy(text) end)
  return out
end

local function fallback(d)
  return {
    title = "Show Day in " .. draft.name(draft.provider(true)),
    subtitle = zwei.time.stamp(d.t, "long"),
    icon = ICON,
    run = function() return show(d) end,
    actions = M.actions(d),
  }
end

local function blocks(rows, events, d, o)
  local x = os.date("*t", d.t)
  local function at(h) return os.time { year = x.year, month = x.month, day = x.day, hour = h } end
  local start, stop = at(o.start_hour), at(o.end_hour)
  if d.finish then
    start, stop = d.t, d.finish
  end
  start = math.max(start, math.ceil(os.time() / 300) * 300)
  local function gap(t)
    if t - start < o.minimum * 60 then return end
    local span = { t = start, finish = t, time = true }
    local app = draft.provider(true)
    rows[#rows + 1] = {
      id = "open:" .. start,
      title = zwei.nl.clock(start) .. "–" .. zwei.nl.clock(t),
      subtitle = zwei.time.fmt(t - start, "long") .. " · No timed events",
      icon = "symbol:calendar.badge.plus",
      section = "Open Time",
      action = "Block Time",
      run = function() return draft.edit(draft.plan(app, "", span), span) end,
    }
  end
  for _, e in ipairs(events) do
    if not e.allday and not e.free and e.stop > start then
      gap(math.min(stop, e.start))
      start = math.max(start, e.stop)
      if start >= stop then return end
    end
  end
  gap(stop)
end

local function period(t, days)
  local x = os.date("*t", t)
  local last = os.time { year = x.year, month = x.month, day = x.day + days - 1 }
  return { t = t, days = days, label = os.date("%b %d", t) .. " – " .. os.date("%b %d", last) }
end

function M.upcoming(days)
  if days and days % 1 == 0 and days >= 1 and days <= 90 then return period(os.time(), days) end
end

function M.period(text, d)
  local s = text:lower():gsub("’", "'"):gsub("'s$", ""):gsub("^on ", ""):gsub("^the ", "")
  if s == "weekend" or s == "this weekend" or s == "next weekend" or s == "last weekend" then return period(d.t, 2) end
  local prefix, unit = s:match("^(%a+) (%a+)$")
  if prefix ~= "next" and prefix ~= "this" and prefix ~= "last" then return d end
  if unit == "week" then return period(d.t, 7) end
  if unit ~= "month" then return d end
  local x = os.date("*t", d.t)
  return period(d.t, os.date("*t", os.time { year = x.year, month = x.month + 1, day = 0 }).day)
end

function M.parse(text)
  local s = text:lower():gsub("^for ", ""):gsub("^the ", "")
  local n = s:match("^next (%w+) days?$")
  if n then return M.upcoming(zwei.nl.number(n)) end
  local d = zwei.nl.date(s, { native = false })
  if d and not d.recur then return M.period(s, d) end
end

function M.subtitle(d) return d.days and d.days .. " days" or zwei.time.stamp(d.t, "long") end

function M.items(d, next_event)
  local row = permission()
  if row then
    local rows = { row, { title = "Retry", icon = "symbol:arrow.clockwise", keep_open = true, run = refresh } }
    rows[3] = fallback(d or { t = os.time(), allday = true })
    return rows
  end
  local o = zwei.opt.agenda
  if next_event then
    local events = zwei.kit.run("calendar", "events", { days = 30, hide_all_day = true, hide_finished = true })
    local now = os.time()
    for _, e in ipairs(events) do
      if e.start >= now then return { require("zwei.builtin.agenda.event")(e) } end
    end
    return {
      {
        title = "No Upcoming Timed Events",
        subtitle = "Next 30 days",
        icon = ICON,
        run = function() show { t = now } end,
      },
    }
  end
  if not d then
    return zwei.kit.items(
      "calendar",
      "events",
      { days = o.days, hide_finished = o.hide_finished, hide_all_day = o.hide_all_day }
    )
  end
  local overnight = d.finish and os.date("%Y%j", d.finish) ~= os.date("%Y%j", d.t)
  local ok, events = pcall(zwei.kit.run, "calendar", "events", { start = d.t, days = d.days or (overnight and 2 or 1) })
  if not ok then
    return {
      { title = "Retry Loading Events", subtitle = zwei._task.plain(events), icon = ICON, run = refresh },
      fallback(d),
    }
  end
  local rows, render = {}, require "zwei.builtin.agenda.event"
  for _, e in ipairs(events) do
    local overlaps = not d.finish or e.start < d.finish and e.stop > d.t
    if overlaps and (not e.allday or not o.hide_all_day) then rows[#rows + 1] = render(e) end
  end
  if #rows == 0 then
    rows[1] = {
      title = "No Events to Show",
      subtitle = zwei.time.stamp(d.t, "long"),
      icon = ICON,
      action = "Show Day",
      run = function() return show(d) end,
    }
  end
  if d.days then return rows end
  if o.blocks and not d.recur then blocks(rows, events, d, o) end
  local acts = M.actions(d)
  for _, a in ipairs(acts) do
    if a.key == "cmd+e" or a.key == "cmd+r" then
      rows[#rows + 1] = { title = a[1], subtitle = zwei.nl.label(d), icon = a.icon, run = a.run, section = "Plan" }
    end
  end
  rows[#rows + 1] = fallback(d)
  rows[#rows].actions = nil
  return rows
end

function M.open(d)
  local title = d.days and d.label or d.finish and zwei.nl.label(d) or zwei.time.stamp(d.t, "long")
  zwei.push {
    title = title,
    icon = ICON,
    placeholder = "Search events and calendars",
    items = function() return M.items(d) end,
    actions = not d.days and M.actions(d),
  }
  return false
end

function M.query(text)
  local d = M.parse(text)
  if not d then return {} end
  return {
    {
      id = "agenda:day",
      title = "Agenda · " .. d.label,
      subtitle = M.subtitle(d),
      score = 100,
      icon = ICON,
      action = "Open Agenda",
      run = function() return M.open(d) end,
      actions = not d.days and M.actions(d),
    },
  }
end

return M
