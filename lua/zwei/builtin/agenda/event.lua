local ICON <const> = "symbol:calendar"

return function(e)
  local when = e.allday and "All day" or (zwei.time.stamp(e.start, "time") .. "–" .. zwei.time.stamp(e.stop, "time"))
  local now = os.time()
  if not e.allday and e.stop > e.start and os.date("%Y-%m-%d", e.stop) ~= os.date("%Y-%m-%d", e.start) then
    when = zwei.time.stamp(e.start, "time") .. "–" .. os.date("%a %d %b ", e.stop) .. zwei.time.stamp(e.stop, "time")
  end
  if os.date("%Y-%m-%d", e.start) ~= os.date("%Y-%m-%d", now) then when = os.date("%a %d %b ", e.start) .. when end
  local function show() zwei.kit.run("calendar", "show", { date = e.start }) end
  local actions = {}
  local link = e.meeting_url or e.url
  if e.meeting_url and e.stop > now then
    actions[#actions + 1] = {
      "Join Meeting",
      key = "cmd+enter",
      icon = "symbol:video",
      run = function() zwei.open(e.meeting_url) end,
    }
  elseif e.url then
    actions[#actions + 1] = {
      "Open Event Link",
      key = "cmd+enter",
      icon = "symbol:link",
      run = function() zwei.open(e.url) end,
    }
  end
  if link then
    actions[#actions + 1] = {
      e.meeting_url and "Copy Meeting Link" or "Copy Event Link",
      key = "cmd+shift+c",
      icon = "symbol:doc.on.doc",
      run = function() zwei.clip.copy(link, { concealed = true, toast = "link" }) end,
    }
  end
  local subtitle = when .. " · " .. e.calendar
  if e.location ~= "" and e.location ~= link then subtitle = subtitle .. " · " .. e.location end
  return {
    id = (e.calendar_id or e.calendar) .. ":" .. e.id .. ":" .. tostring(e.occurrence or e.start),
    title = e.title ~= "" and e.title or "Untitled Event",
    subtitle = subtitle,
    keywords = { e.calendar, e.location ~= link and e.location or "", when, e.meeting_url and "meeting" or "" },
    badge = not e.allday and e.start <= now and e.stop > now and "Now" or nil,
    icon = ICON,
    action = "Show Day in Calendar",
    run = show,
    actions = actions,
  }
end
