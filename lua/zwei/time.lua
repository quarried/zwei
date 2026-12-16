local N <const> = _zwei_native

local M = {}
local UNITS <const> = {
  s = 1,
  sec = 1,
  secs = 1,
  second = 1,
  seconds = 1,
  m = 60,
  min = 60,
  mins = 60,
  minute = 60,
  minutes = 60,
  h = 3600,
  hr = 3600,
  hrs = 3600,
  hour = 3600,
  hours = 3600,
  d = 86400,
  day = 86400,
  days = 86400,
  w = 604800,
  wk = 604800,
  week = 604800,
  weeks = 604800,
}

M.now = N.now
function M.unix() return os.time() end

local function decimal(s)
  if s:match("^%d+%.?%d*$") or s:match("^%.%d+$") then return tonumber(s) + 0.0 end
end

local function seconds(v)
  if type(v) == "number" then return v end
  if type(v) ~= "string" then return nil end
  v = v:lower():match("^%s*(.-)%s*$")
  local h, m, sec = v:match("^(%d+):(%d%d):(%d%d)$")
  if h then return tonumber(m) < 60 and tonumber(sec) < 60 and h * 3600.0 + m * 60 + sec or nil end
  m, sec = v:match("^(%d+):(%d%d)$")
  if m then return tonumber(sec) < 60 and m * 60.0 + sec or nil end
  local plain = decimal(v)
  if plain then return plain end
  local total, any = 0, false
  while v ~= "" do
    local num, unit, rest = v:match("^([%d.]+)%s*(%a+)[,%s]*(.*)$")
    local n, mult = num and decimal(num), UNITS[unit or ""]
    if not n or not mult then return nil end
    total, any, v = total + n * mult, true, rest
  end
  return any and total or nil
end

function M.parse(v, o)
  local secs = seconds(v)
  if not secs or not (secs > -math.maxinteger and secs < math.maxinteger) then
    return nil, "Use a duration like 5m, 1h 30m or 1:30"
  end
  if o and o.min and secs < o.min then return nil, "Duration must be at least " .. M.fmt(o.min) end
  if o and o.max and secs > o.max then return nil, "Duration must be at most " .. M.fmt(o.max) end
  return math.tointeger(secs) or secs
end

function M.fmt(secs, style, o)
  local over = secs < 0
  secs = math.floor(math.abs(secs) + 0.5)
  local sign = over and (o and o.sign and "+" or "-") or ""
  local h, m, s = secs // 3600, secs % 3600 // 60, secs % 60
  if style == "clock" or style == nil and secs < 3600 then
    return sign .. (h > 0 and string.format("%d:%02d:%02d", h, m, s) or string.format("%d:%02d", m, s))
  end
  if style == "hm" then
    if h > 0 then return sign .. string.format("%d:%02d", h, m) end
    if secs >= 60 then return sign .. math.ceil(secs / 60) .. "m" end
    return sign .. s .. "s"
  end
  if style == "short" then
    if h > 0 then return sign .. (m > 0 and string.format("%dh%dm", h, m) or h .. "h") end
    if m > 0 then return sign .. (s > 0 and string.format("%dm%ds", m, s) or m .. "m") end
    return sign .. s .. "s"
  end
  if h > 0 then return sign .. (m > 0 and string.format("%d hr %d min", h, m) or h .. " hr") end
  if m > 0 then return sign .. m .. " min" end
  return sign .. s .. " sec"
end

local function names(words)
  local t = {}
  for i, w in ipairs(words) do
    t[w], t[w:sub(1, 3)] = i, i
  end
  return t
end
local WEEK <const> = names { "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday" }
local MONTH <const> = names {
  "january",
  "february",
  "march",
  "april",
  "may",
  "june",
  "july",
  "august",
  "september",
  "october",
  "november",
  "december",
}
WEEK.tues, WEEK.thur, WEEK.thurs, MONTH.sept = 3, 5, 5, 9

local function clock(s)
  if s == "" then return nil end
  if s == "noon" then return 12, 0, 0 end
  if s == "midnight" then return 0, 0, 0 end
  local ap = s:match("([ap])%.?m%.?$") or s:match("([ap])$") or ""
  if ap ~= "" then s = s:gsub("%s*[ap]%.?m?%.?$", "") end
  local h, m, sec = s:match("^(%d%d?):(%d%d):(%d%d)$")
  if not h then
    h, m = s:match("^(%d%d?):(%d%d)$")
  end
  if not h then
    h, m, sec = s:match("^(%d%d)(%d%d)(%d%d)$")
  end
  if not h then
    h, m = s:match("^(%d%d?)(%d%d)$")
  end
  if not h then h = s:match("^(%d%d?)$") end
  if not h then return nil end
  h, m, sec = tonumber(h), tonumber(m) or 0, tonumber(sec) or 0
  if ap ~= "" and (h < 1 or h > 12) then return nil end
  if ap == "p" and h < 12 then h = h + 12 end
  if ap == "a" and h == 12 then h = 0 end
  if h > 23 or m > 59 or sec > 59 then return nil end
  return h, m, sec
end

local function days(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
end

local function valid(y, m, d) return m >= 1 and m <= 12 and d >= 1 and d <= days(y, m + 1, 1) - days(y, m, 1) end

function M.date(v, hour)
  if v == nil or v == "" then return nil end
  if type(v) == "number" then
    if v > 1e11 then v = v // 1000 end
    if v >= -62135596800 and v <= 253402300799 then return math.floor(v) end
    return nil
  end
  local s = tostring(v):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if tonumber(s) then return M.date(tonumber(s)) end
  local now = os.time()
  local today = os.date("*t", now)
  local function shift(n)
    return os.date("*t", os.time { year = today.year, month = today.month, day = today.day + n, hour = 12 })
  end
  local function at(d, h, m, sec)
    h, m, sec = h or hour or 0, m or 0, sec or 0
    local t = { year = d.year, month = d.month, day = d.day, hour = h, min = m, sec = sec }
    local unix = os.time(t)
    if t.hour == h and t.min == m and t.sec == sec and t.day == d.day then return unix end
  end
  if s == "now" then return now end
  if s == "today" then return at(today) end
  if s == "yesterday" then return at(shift(-1)) end
  local rel = s:match("^in%s+(.+)$") or s:match("^%+%s*(.+)$")
  local back = s:match("^(.-)%s+ago$") or s:match("^%-%s*(.+)$")
  if rel or back then
    local value, sign = rel or back, rel and 1 or -1
    local n, unit = value:match("^(%d+)%s*(%a+)$")
    local secs = M.parse(value, { max = 253402300799 - now })
    if not secs then return nil end
    if n and (UNITS[unit] == 86400 or UNITS[unit] == 604800) then
      return at(shift(sign * secs // 86400), today.hour, today.min, today.sec)
    end
    return math.floor(now + sign * secs)
  end
  local y, mo, d, rest = s:match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)(.*)$")
  if not y then
    mo, d, y, rest = s:match("^(%d%d?)/(%d%d?)/(%d%d%d?%d?)(.*)$")
    if y and #y == 3 then return nil end
    if y and #y == 2 then y = "20" .. y end
  end
  if y then
    if rest ~= "" then
      local iso = rest:sub(1, 1) == "t"
      rest = rest:match("^[t%s]%s*(.+)$")
      if not rest or (iso and not (rest:find("^%d%d:%d%d") or rest:find("^%d%d%d%d"))) then return nil end
    end
    local zone
    rest, zone = rest:match("^(.-)(z?)$")
    local off = rest:match("([+-]%d%d:?%d%d)$")
    if off then rest = rest:sub(1, -#off - 1) end
    rest = rest:gsub("(%d%d)%.%d+$", "%1")
    local h, m, sec = clock(rest)
    if (rest ~= "" or zone == "z" or off) and not h then return nil end
    y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
    if not valid(y, mo, d) then return nil end
    if zone ~= "z" and not off then return at({ year = y, month = mo, day = d }, h, m, sec) end
    local delta = 0
    if off then
      local sign, oh, om = off:match("([+-])(%d%d):?(%d%d)")
      if zone == "z" or tonumber(oh) > 23 or tonumber(om) > 59 then return nil end
      delta = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == "-" and -1 or 1)
    end
    return days(y, mo, d) * 86400 + (h or 0) * 3600 + (m or 0) * 60 + (sec or 0) - delta
  end
  local mname, day, suffix, tail = s:match("^(%a+)%.?%s+(%d%d?)(%a*),?(.*)$")
  if not mname then
    day, suffix, mname, tail = s:match("^(%d%d?)(%a*)%s+(%a+)%.?,?(.*)$")
  end
  if mname and MONTH[mname] then
    if tail ~= "" and not tail:match("^%s") then return nil end
    if suffix ~= "" and suffix ~= "st" and suffix ~= "nd" and suffix ~= "rd" and suffix ~= "th" then return nil end
    tail = tail:gsub("^%s+", "")
    local year = tail:match("^(%d%d%d%d)%f[%D]")
    if year then tail = tail:sub(5):match("^%s*(.*)$") end
    local h, m, sec = clock(tail)
    if tail ~= "" and not h then return nil end
    local y, mth, d = tonumber(year) or today.year, MONTH[mname], tonumber(day)
    if not year and mth == 2 and d == 29 then
      while not valid(y, mth, d) or (y == today.year and today.month > 2) do
        y = y + 1
      end
    end
    if not valid(y, mth, d) then return nil end
    return at({ year = y, month = mth, day = d }, h, m, sec)
  end
  local word, tail2 = s:match("^(%a+)%s*(.*)$")
  if word == "next" then
    word, tail2 = tail2:match("^(%a+)%s*(.*)$")
  end
  local h, m, sec = clock(tail2 or s)
  if word then
    local day2
    if word == "today" or word == "tonight" then
      day2 = today
    elseif word == "tomorrow" then
      day2 = shift(1)
    elseif word == "yesterday" then
      day2 = shift(-1)
    elseif WEEK[word] then
      local ahead = (WEEK[word] - today.wday) % 7
      day2 = shift(ahead == 0 and 7 or ahead)
    end
    if day2 and (tail2 == "" or h) then
      if not h then
        h, m = word == "tonight" and 20 or hour or 0, 0
      end
      return at(day2, h, m, sec)
    end
    if s == "noon" or s == "midnight" then return at(today, clock(s)) end
  elseif h then
    return at(today, h, m, sec)
  end
  return nil
end

M.zone = setmetatable({}, {
  __index = function(t, k)
    local Z = require "zwei.time.zone"
    setmetatable(t, { __index = Z })
    return Z[k]
  end,
})

local Countdown = {}
Countdown.__index = Countdown

function Countdown:_state()
  if self.total then return { total = self.total, ends = self.ends, rest = self.rest, done = self.done } end
end

local function save(c)
  if c.store then c.store.countdown = c:_state() end
end

local function alarm(c)
  if c.done then return end
  c.alarm = zwei.timer.at(c.ends, function() c:_finish() end)
end

function Countdown:left() return self.ends and self.ends - zwei.timer.wall() or self.rest or 0 end
function Countdown:running() return self.ends ~= nil end

function Countdown:pause()
  if not self.ends then return end
  self.rest, self.ends = self:left(), nil
  if self.alarm then self.alarm:stop() end
  save(self)
end

function Countdown:resume()
  if self.ends or not self.rest then return end
  self.ends, self.rest = zwei.timer.wall() + self.rest, nil
  alarm(self)
  save(self)
end

function Countdown:extend(secs)
  if not self.total or self.done then return end
  self.total = self.total + secs
  if self.ends then
    self.ends = self.ends + secs
    self.alarm:reset(self.ends)
  else
    self.rest = self.rest + secs
  end
  save(self)
end

function Countdown:stop()
  if self.alarm then self.alarm:stop() end
  self.total, self.ends, self.rest = nil, nil, nil
  save(self)
end

function Countdown:_finish()
  if self.done or not self.ends then return end
  local total = self.total
  self.done = true
  if self.keep then
    save(self)
  else
    self:stop()
  end
  if self.on_done then self.on_done(total) end
end

function M.countdown(o)
  local c = setmetatable({ on_done = o.on_done, keep = o.keep, store = o.persist and zwei.store(o.persist) }, Countdown)
  local s = o._state or c.store and c.store.countdown
  if o.secs then
    c.total = M.parse(o.secs, { min = 0, max = 3e9 })
    if not c.total then return nil end
    c.rest = c.total
  elseif type(s) == "table" and tonumber(s.total) then
    c.total = M.parse(tonumber(s.total), { min = 0, max = 3e9 })
    if not c.total then return nil end
    c.done = c.keep and s.done == true or nil
    local ends = tonumber(s.ends)
    if ends and ends > 0 and ends < 253402300799 then
      c.ends = ends
      if o.paused then
        c:pause()
      else
        alarm(c)
      end
      return c
    end
    c.rest = M.parse(tonumber(s.rest), { min = -3e9, max = 3e9 })
    if c.rest then return c end
    return nil
  else
    return nil
  end
  if o.paused then
    save(c)
    return c
  end
  c:resume()
  return c
end

local STAMPS <const> = {
  iso = "!%Y-%m-%dT%H:%M:%SZ",
  date = "%Y-%m-%d",
  datetime = "%Y-%m-%d %H:%M",
  long = "%A, %B %d, %Y",
  short = "%b %d",
  rfc = "!%a, %d %b %Y %H:%M:%S GMT",
  stamp = "%Y%m%d-%H%M%S",
}

local h12
function M.ampm()
  if h12 == nil then h12 = not zwei.headless and N.host("bar", { op = "ampm" }) == true end
  return h12
end

local function clock_of(unix)
  if not M.ampm() then return os.date("%H:%M", unix) end
  local t = os.date("*t", unix)
  return string.format("%d:%02d %s", (t.hour + 11) % 12 + 1, t.min, t.hour < 12 and "AM" or "PM")
end

function M.stamp(unix, fmt)
  unix = unix == nil and os.time() or M.date(unix)
  if not unix then return nil end
  if fmt == "ago" then return M.ago(unix) end
  if fmt == "unix" then return tostring(unix) end
  if fmt == "time" then return clock_of(unix) end
  if fmt == "applescript" then
    local t = os.date("*t", unix)
    return string.format("%d %d %d %d", t.year, t.month, t.day, t.hour * 3600 + t.min * 60 + t.sec)
  end
  local out = os.date(STAMPS[fmt or "datetime"] or fmt, unix)
  if fmt == "long" or fmt == "short" then out = out:gsub(" 0(%d)", " %1") end
  return out
end

function M.ago(unix)
  local d = os.time() - unix
  if d <= -60 then
    d = -d
    if d < 3600 then return "in " .. d // 60 .. "m" end
    if d < 86400 then return "in " .. d // 3600 .. "h" end
    if d < 604800 then return "in " .. d // 86400 .. "d" end
    return M.stamp(unix, "short")
  end
  if d < 60 then return "now" end
  if d < 3600 then return d // 60 .. "m ago" end
  if d < 86400 then return d // 3600 .. "h ago" end
  if d < 604800 then return d // 86400 .. "d ago" end
  return M.stamp(unix, "short")
end

return M
