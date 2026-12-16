local function interval(cfg)
  local n = zwei.time.parse(cfg.every or cfg[1] or "1h")
  assert(n and n > 0 and n < math.huge, "Use a positive interval such as 5m")
  return n
end

local DAYS <const> = { every = { 1, 2, 3, 4, 5, 6, 7 }, weekdays = { 2, 3, 4, 5, 6 }, weekends = { 1, 7 } }

local function next_at(cfg)
  local h, m = tostring(cfg[1] or "09:00"):match("^(%d%d?):(%d%d)$")
  h, m = tonumber(h), tonumber(m)
  assert(h and h < 24 and m < 60, "Use a time from 00:00 to 23:59")
  local days = assert(DAYS[cfg.days or "every"], "Choose every day, weekdays or weekends")
  local now = os.time()
  local t = os.date("*t", now)
  for add = 0, 7 do
    local at = os.time { year = t.year, month = t.month, day = t.day + add, hour = h, min = m, sec = 0 }
    if at > now and zwei.tbl.index(days, os.date("*t", at).wday) then return at end
  end
  error("No matching date", 0)
end

return {
  interval = interval,
  next_at = next_at,
}
