local N <const> = _zwei_native
local task <const> = zwei._task

local M = {}
local floor <const> = math.floor

local function opt(key, def) return zwei.option.get("nl." .. key, def) end
M.opt = opt

local function low(s) return (s:lower():gsub("\226\128[\152\153]", "'"):gsub("\226\128[\156\157]", '"')) end

local function stem(w)
  w = w:gsub("'s$", "")
  local n = #w
  if n <= 3 then return w end
  if w:sub(-3) == "ies" and n > 4 then return w:sub(1, -4) .. "y" end
  if w:sub(-4) == "sses" then return w:sub(1, -3) end
  if w:sub(-3) == "ing" and n > 5 then
    w = w:sub(1, -4)
    if w:sub(-1) == w:sub(-2, -2) and not w:find("[ls]$") then w = w:sub(1, -2) end
    return w
  end
  if w:sub(-2) == "ed" and n > 4 then
    w = w:sub(1, -3)
    if w:sub(-1) == w:sub(-2, -2) and not w:find("[ls]$") then w = w:sub(1, -2) end
    return w
  end
  if w:sub(-2) == "es" and w:find("[sxz]es$") or w:find("[cs]hes$") then return w:sub(1, -3) end
  if w:sub(-1) == "s" and w:sub(-2) ~= "ss" and w:sub(-2) ~= "us" then return w:sub(1, -2) end
  return w
end
M.stem = stem

local NUMS <const> = {
  zero = 0,
  one = 1,
  two = 2,
  three = 3,
  four = 4,
  five = 5,
  six = 6,
  seven = 7,
  eight = 8,
  nine = 9,
  ten = 10,
  eleven = 11,
  twelve = 12,
  thirteen = 13,
  fourteen = 14,
  fifteen = 15,
  sixteen = 16,
  seventeen = 17,
  eighteen = 18,
  nineteen = 19,
  twenty = 20,
  thirty = 30,
  forty = 40,
  fifty = 50,
  sixty = 60,
  seventy = 70,
  eighty = 80,
  ninety = 90,
  hundred = 100,
  couple = 2,
  few = 3,
  dozen = 12,
  half = 0.5,
  quarter = 0.25,
}

local function number(s)
  local n = tonumber(s)
  if n then return math.abs(n + 0.0) < math.huge and n or nil end
  local pct = s:match("^(%-?[%d.]+)%%$")
  if pct then return tonumber(pct) end
  local total, any = 0, false
  for w in s:gsub("%-", " "):gmatch("%S+") do
    local v = NUMS[w]
    if not v or v < 1 and any then return nil end
    if v == 100 then
      total = (total == 0 and 1 or total) * 100
    else
      total = total + v
    end
    if total > 1e12 then return nil end
    any = true
  end
  return any and total or nil
end
M.number = function(s) return s and number(low(tostring(s)):match("^%s*(.-)%s*$")) end

local function tokens(text)
  local orig, lw, st, at = {}, {}, {}, {}
  for a, w in text:gsub("[,;]", " "):gmatch("()(%S+)") do
    local l = low(w):gsub('^["(]+', ""):gsub('["%)?!]+$', "")
    if l ~= "" then
      orig[#orig + 1] = w:gsub('^["(]+', ""):gsub('["%)?!]+$', "")
      lw[#lw + 1] = l
      st[#st + 1] = stem(l)
      local i = a + #w:match('^["(]*')
      at[#at + 1] = { i, i + #orig[#orig] - 1, a, a + #w - 1 }
    end
  end
  local n, first = #lw, 1
  if lw[first] == "hey" then first = lw[2] == "zwei" and 3 or 2 end
  if lw[first] == "please" then first = first + 1 end
  if (lw[first] == "can" or lw[first] == "could") and lw[first + 1] == "you" then first = first + 2 end
  if lw[first] == "please" then first = first + 1 end
  if first > 1 and first <= n then
    for _, words in ipairs { orig, lw, st, at } do
      table.move(words, first, n, 1)
      for k = n - first + 2, n do
        words[k] = nil
      end
    end
    n = n - first + 1
  end
  if n > 0 and lw[n]:find("%.$") and not lw[n]:find("%d%.$") and not lw[n]:find("^%a%.%a") then
    lw[n] = lw[n]:sub(1, -2)
    orig[n] = orig[n]:sub(1, -2)
    st[n] = stem(lw[n])
    at[n][2] = at[n][2] - 1
  end
  return orig, lw, st, at
end
M.tokens = function(text) return select(2, tokens(text)) end

local UNIT <const> = {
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
  mn = 60,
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
  wks = 604800,
  week = 604800,
  weeks = 604800,
}

local function duration(s, bare)
  if #s > 192 then return nil end
  s = " " .. s .. " "
  s = s:gsub(" (%a+)%-(%a+) ", " %1 %2 "):gsub(" (%d+)%-(%a+) ", " %1 %2 ")
  s = s:gsub("^ a half ", " half "):gsub("^ a quarter of ", " quarter of ")
  s = s:gsub(" an? (few) ", " %1 "):gsub(" an? (couple) ", " %1 "):gsub(" couple of ", " couple ")
  s = s:gsub("%f[%a](%a+)%f[%A]", function(w)
    local v = NUMS[w]
    if v and v >= 1 then return tostring(v) end
  end)
  s = s:gsub("(%d+) (%d) ", function(a, b)
    if #a < 3 then return tostring(tonumber(a) + tonumber(b)) .. " " end
  end)
  s = s:gsub(" and an? half", " and_half")
  s = s:gsub(" half an? (%a+)", " 0.5 %1")
    :gsub("^ half (%a+)", " 0.5 %1")
    :gsub(" quarter of an? (%a+)", " 0.25 %1")
    :gsub(" an? quarter (%a+)", " 0.25 %1")
  s = s:gsub(" an? (%a+)", " 1 %1"):gsub("^ (%a+) and_half", " 1 %1 and_half")
  s = s:gsub("([%d.]+) ?(%a+) and_half", function(n, u)
    if tonumber(n) then return tostring(tonumber(n) + 0.5) .. " " .. u end
  end)
  s = s:gsub("([%d.]+) and_half (%a+)", function(n, u)
    if tonumber(n) then return tostring(tonumber(n) + 0.5) .. " " .. u end
  end)
  local total, pos, any, last = 0, 1, false, nil
  while true do
    local a, b, n, u = s:find("^%s*(%d*%.?%d+)%s*(%a+)%.?", pos)
    if not a then break end
    local mult = UNIT[u]
    if not mult or not tonumber(n) or tonumber(n) > 3.2e9 then return nil end
    total, any, last, pos = total + tonumber(n) * mult, true, mult, b + 1
    local _, e = s:find("^%s*and%f[%A]", pos)
    if not e then
      _, e = s:find("^%s*,", pos)
    end
    if e then
      if s:find("^%s*$", e + 1) then return nil end
      pos = e + 1
    end
  end
  if any then
    local tail = s:match("^%s*(%d+)%s*$", pos)
    if tail and last == 3600 and tonumber(tail) < 60 then
      total = total + tonumber(tail) * last / 60
    elseif not s:find("^%s*$", pos) then
      return nil
    end
    if total > 3.2e9 then return nil end
    return math.tointeger(total) or total
  end
  if bare then
    local n = tonumber(s:match("^%s*([%d.]+)%s*$"))
    if n and n > 0 and n <= 3.2e9 / 60 then return math.tointeger(n * 60) or n * 60 end
    local mm, ss = s:match("^%s*(%d+):(%d%d)%s*$")
    if mm and tonumber(mm) < 3.2e9 / 60 and tonumber(ss) < 60 then return mm * 60 + ss end
  end
end

function M.duration(text)
  if type(text) == "number" then return text >= 0 and text <= 3.2e9 and text or nil end
  return text and duration(low(tostring(text)), true)
end

local WEEK <const> = {
  sun = 1,
  sunday = 1,
  mon = 2,
  monday = 2,
  tue = 3,
  tues = 3,
  tuesday = 3,
  wed = 4,
  weds = 4,
  wednesday = 4,
  thu = 5,
  thur = 5,
  thurs = 5,
  thursday = 5,
  fri = 6,
  friday = 6,
  sat = 7,
  saturday = 7,
}
local MONTH <const> = {
  jan = 1,
  january = 1,
  feb = 2,
  february = 2,
  mar = 3,
  march = 3,
  apr = 4,
  april = 4,
  may = 5,
  jun = 6,
  june = 6,
  jul = 7,
  july = 7,
  aug = 8,
  august = 8,
  sep = 9,
  sept = 9,
  september = 9,
  oct = 10,
  october = 10,
  nov = 11,
  november = 11,
  dec = 12,
  december = 12,
}
local PART <const> = {
  morning = 9,
  afternoon = 14,
  evening = 18,
  night = 21,
  tonight = 20,
  noon = 12,
  midday = 12,
  midnight = 0,
  eod = 17,
  lunch = 12,
  lunchtime = 12,
  breakfast = 8,
  dinner = 19,
}
local EXACT <const> = { noon = true, midday = true, midnight = true }
local FILL <const> = {
  on = true,
  at = true,
  by = true,
  the = true,
  due = true,
  ["@"] = true,
  of = true,
  around = true,
  before = true,
  starting = true,
}
local HOLIDAY <const> = {
  christmas = { 12, 25 },
  xmas = { 12, 25 },
  halloween = { 10, 31 },
  valentines = { 2, 14 },
  ["valentine's"] = { 2, 14 },
  ["new year's"] = { 1, 1 },
  newyear = { 1, 1 },
  ["christmas eve"] = { 12, 24 },
  ["new year's eve"] = { 12, 31 },
  ["new years eve"] = { 12, 31 },
  ["new years"] = { 1, 1 },
  ["new year"] = { 1, 1 },
  ["nye"] = { 12, 31 },
  ["independence day"] = { 7, 4 },
}
local TOMORROW <const> = { tomorrow = true, tmrw = true, tmr = true, tomorow = true, tommorow = true, tommorrow = true }
local RECUR <const> = {
  daily = "day",
  weekly = "week",
  monthly = "month",
  yearly = "year",
  annually = "year",
  nightly = "day",
  weekdays = "weekday",
  weekends = "weekend",
  hourly = "hour",
}

local function mk(y, m, d, h, mi) return os.time { year = y, month = m, day = d, hour = h or 0, min = mi or 0, sec = 0 } end

local function clock(t, nx)
  local h, sep, m, ap = t:match("^(%d%d?)([:.])(%d%d)([ap]?)%.?m?%.?$")
  if sep == "." and ap == "" then h = nil end
  local used = 1
  if not h then
    h, ap = t:match("^(%d%d?)([ap])%.?m?%.?$")
    m = 0
  end
  if not h then
    h = t:match("^(%d%d?)$")
    m = 0
    if h and nx then
      local a = nx:match("^([ap])%.?m%.?$")
      if a then
        ap, used = a, 2
      elseif nx == "o'clock" or nx == "oclock" then
        used = 2
      end
    end
    if h and used == 1 then
      h = tonumber(h)
      if h <= 23 then return h, 0, 1, h >= 13 and "24" or nil, true end
      return nil
    end
  end
  if not h then return nil end
  if ap == "" and nx then
    local a = nx:match("^([ap])%.?m%.?$")
    if a then
      ap, used = a, 2
    end
  end
  h, m = tonumber(h), tonumber(m)
  if h > 23 or m > 59 or (ap ~= "" and ap and (h == 0 or h > 12)) then return nil end
  if ap == "p" and h < 12 then h = h + 12 end
  if ap == "a" and h == 12 then h = 0 end
  return h, m, used, (ap ~= "" and ap) or (h > 12 or (t:find("^0") ~= nil)) and "24" or nil
end

local loc
local function location()
  if loc then return loc end
  local o = opt("location", "")
  local la, lo = tostring(o):match("^%s*(%-?[%d.]+)%s*,%s*(%-?[%d.]+)")
  la, lo = tonumber(la), tonumber(lo)
  if la and lo and math.abs(la) <= 90 and math.abs(lo) <= 180 then return { la, lo, true } end
  local off = zwei.time.zone.here() / 3600
  return { 40, off * 15, false }
end
function M.locate(lat, lon) loc = lat and { lat, lon, true } or nil end

local rad <const>, deg <const> = math.pi / 180, 180 / math.pi
local function sun(y, mo, d, rise)
  local lat, lon = table.unpack(location())
  local n = os.date("*t", mk(y, mo, d, 12)).yday
  local lh = lon / 15
  local t = n + ((rise and 6 or 18) - lh) / 24
  local ma = 0.9856 * t - 3.289
  local l = (ma + 1.916 * math.sin(ma * rad) + 0.020 * math.sin(2 * ma * rad) + 282.634) % 360
  local ra = (math.atan(0.91764 * math.tan(l * rad)) * deg) % 360
  ra = (ra + floor(l / 90) * 90 - floor(ra / 90) * 90) / 15
  local sd = 0.39782 * math.sin(l * rad)
  local cd = math.cos(math.asin(sd))
  local ch = (math.cos(90.833 * rad) - sd * math.sin(lat * rad)) / (cd * math.cos(lat * rad))
  if ch > 1 or ch < -1 then return nil end
  local hh = (rise and 360 - math.acos(ch) * deg or math.acos(ch) * deg) / 15
  local ut = (hh + ra - 0.06571 * t - 6.622 - lh) % 24
  local mid = mk(y, mo, d, 0)
  local base = mid + zwei.time.zone.here(mid)
  local r = base + floor(ut * 3600)
  if r < mid then
    r = r + 86400
  elseif r >= mid + 86400 then
    r = r - 86400
  end
  return r
end

local function civil(t)
  local at = mk(t.year, t.month, t.day, 12)
  return math.floor((at + zwei.time.zone.here(at)) / 86400)
end

local function instant(y, mo, d, h, m, sec, offset)
  local wall = civil { year = y, month = mo, day = d } * 86400 + h * 3600 + m * 60 + (sec or 0)
  if offset then return wall - offset end
  local here = zwei.time.zone.here
  local t
  for _, delta in ipairs { -86400, 0, 86400 } do
    local candidate = wall - here(wall + delta)
    if candidate + here(candidate) == wall then
      if t and t ~= candidate then return nil end
      t = candidate
    end
  end
  return t
end

local function next_occurrence(r, after, anchor)
  local freq, stride = r.freq, r.interval or 1
  if type(stride) ~= "number" or stride % 1 ~= 0 or stride < 1 or stride > 366 then return nil end
  if freq == "interval" then
    if type(r.every) ~= "number" or r.every % 1 ~= 0 or r.every < 1 or r.every > 3.2e9 then return nil end
    return anchor + math.max(1, math.floor((after - anchor) / r.every) + 1) * r.every
  end
  local start, base = os.date("*t", math.max(after, anchor)), os.date("*t", anchor)
  local function when(y, mo, d)
    if r.sun then return sun(y, mo, d, r.sun == "rise") end
    return instant(y, mo, d, r.hour, r.minute)
  end
  if freq == "month" or freq == "year" then
    local months = freq == "month" and stride or stride * 12
    local m = base.year * 12 + (freq == "month" and base.month or r.month) - 1
    local skip = math.max(0, (start.year * 12 + start.month - 1 - m) // months)
    for step = skip, skip + 24 do
      local ym = m + step * months
      local y, mo = ym // 12, ym % 12 + 1
      local date = os.date("*t", mk(y, mo, r.day, 12))
      if date.month == mo then
        local at = when(y, mo, r.day)
        if at and at > after and at >= anchor then return at end
      end
    end
    return nil
  end
  local base_day = civil(base)
  local base_weekday = (base.wday + 5) % 7
  local days = {}
  for _, w in ipairs(r.days or {}) do
    days[w] = true
  end
  for offset = 0, math.max(370, 7 * stride) do
    local t = os.date("*t", mk(start.year, start.month, start.day + offset, 12))
    local diff = civil(t) - base_day
    local wd = (t.wday + 5) % 7
    local week = (diff + base_weekday) // 7
    local match
    if freq == "week" then
      match = (days[t.wday] or not r.days and t.wday == base.wday) and week % stride == 0
    elseif freq == "weekday" then
      match = wd < 5 and (week * 5 + wd - base_weekday) % stride == 0
    elseif freq == "weekend" then
      match = wd >= 5 and (week * 2 + wd - base_weekday) % stride == 0
    else
      match = diff % stride == 0
    end
    if match then
      local at = when(t.year, t.month, t.day)
      if at and at > after and at >= anchor then return at end
    end
  end
end

local function dur_at(w, i, n)
  for k = math.min(n, i + 5), i, -1 do
    local secs = duration(table.concat(w, " ", i, k), false)
    if secs then return secs, k end
  end
end

local function date_offset(w, i, last)
  local n = number(w[i] or "")
  if w[i] == "a" or w[i] == "an" then n = 1 end
  if not n or n < 0 or n > 36500 or n % 1 ~= 0 or i >= last then return end
  local u = w[i + 1]:gsub("s$", "")
  if w[i + 1] == "business" or u == "working" then
    if i + 2 > last or not w[i + 2]:match("^days?$") then return end
    i, u = i + 1, "workday"
  end
  if u == "month" and n <= 1200 then return n, u, i + 1 end
  if u == "year" and n <= 100 then return n * 12, "month", i + 1 end
  if u == "week" and n <= 5200 then return n * 7, "day", i + 1 end
  if u == "day" or u == "workday" or u == "weekday" then return n, u, i + 1 end
end

local function move(y, mo, d, n, u)
  if u == "month" then
    mo = mo + n
    d = math.min(d, os.date("*t", mk(y, mo + 1, 0, 12)).day)
  elseif u == "day" then
    d = d + n
  else
    local dir = n < 0 and -1 or 1
    n = math.abs(n)
    while n > 0 do
      d = d + dir
      local wd = os.date("*t", mk(y, mo, d, 12)).wday
      if wd > 1 and wd < 7 then
        n = n - 1
        d, n = d + dir * (n // 5) * 7, n % 5
      end
    end
  end
  local x = os.date("*t", mk(y, mo, d, 12))
  return x.year, x.month, x.day
end

local function suffix(n)
  local digit = n >= 11 and n <= 13 and 0 or n % 10
  return digit == 1 and "st" or digit == 2 and "nd" or digit == 3 and "rd" or "th"
end

local function ordinal(t)
  local n, ending = t:match("^(%d%d?)(%a*)$")
  if not n then return end
  n = tonumber(n)
  if ending == "" or ending == suffix(n) then return n end
end

local function parse_date(w, i0, i1, now, past, wall)
  local S = {}
  local i = i0
  local any = false
  while i <= i1 do
    local t, nx, n2 = w[i], i < i1 and w[i + 1] or nil, i + 1 < i1 and w[i + 2] or nil
    local step = 1
    local h, m, used, ap, bare = clock(t, nx)
    local old = S.day or S.md or S.ymd or S.week or S.mon or S.year1 or S.eom
    if S.wday and (WEEK[t] or nx and WEEK[nx] and (t == "last" or t == "next" or t == "this")) then return nil end
    if
      old
      and (
        TOMORROW[t]
        or t == "today"
        or t == "tod"
        or t == "yesterday"
        or t == "tonight"
        or t == "day"
        or t == "this"
        or t == "last"
        or t == "next"
        or t == "end"
        or t == "coming"
        or MONTH[t]
        or HOLIDAY[t]
        or t:find("^%d+[/%-]")
        or nx and MONTH[nx] and t:find("^%d")
      )
    then
      return nil
    end
    if
      h and (not bare or (i > i0 and (w[i - 1] == "at" or w[i - 1] == "@" or w[i - 1] == "around" or w[i - 1] == "by")))
    then
      if S.h then return nil end
      S.h, S.m, S.ap, step = h, m, ap, used
      if bare and nx and PART[nx] and not EXACT[nx] then
        if nx == "tonight" then S.day = 0 end
        S.part, step = PART[nx], 2
      end
    elseif t == "now" or (t == "right" and nx == "now") then
      if S.rel then return nil end
      S.rel, step = 0, t == "right" and 2 or 1
    elseif t == "all-day" or t == "allday" or t == "all" and nx == "day" then
      if S.all then return nil end
      S.all, step = true, t == "all" and 2 or 1
    elseif t == "today" or t == "tod" then
      S.day = 0
    elseif t == "tonight" then
      S.day, S.part = 0, 20
    elseif TOMORROW[t] then
      S.day = 1
      if nx and (PART[nx] and not EXACT[nx]) then
        S.part, step = PART[nx], 2
      end
    elseif t == "yesterday" then
      S.day = -1
    elseif t == "day" and nx == "after" and (n2 and TOMORROW[n2]) then
      S.day, step = 2, 3
    elseif t == "day" and nx == "before" and n2 == "yesterday" then
      S.day, step = -2, 3
    elseif (t == "next" or t == "this" or t == "coming" or t == "last") and nx then
      step = 2
      if WEEK[nx] then
        S.wday, S.next, S.back = WEEK[nx], t == "next", t == "last"
        S.this = t == "this"
      elseif nx == "week" then
        S.week = t == "last" and -1 or t == "this" and 0 or 1
      elseif nx == "month" then
        S.mon = t == "last" and -1 or t == "this" and 0 or 1
      elseif nx == "year" then
        S.year1 = t == "last" and -1 or t == "this" and 0 or 1
      elseif nx == "weekend" then
        S.wday, S.next, S.back, S.this = 7, t == "next", t == "last", t == "this"
      elseif (nx == "business" or nx == "working") and n2 == "day" and (t == "next" or t == "last") then
        step = 3
        if
          t == "last"
          and i + 5 <= i1
          and w[i + 3] == "of"
          and (w[i + 4] == "this" or w[i + 4] == "the")
          and w[i + 5] == "month"
        then
          S.eom, S.business, step = true, true, 6
        else
          S.delta, S.unit = t == "next" and 1 or -1, "workday"
        end
      elseif PART[nx] and t == "this" then
        S.day, S.part = 0, PART[nx]
      else
        return nil
      end
    elseif #t > 4 and t:sub(-1) == "s" and WEEK[t:sub(1, -2)] and not S.recur then
      S.recur, S.days = "week", { WEEK[t:sub(1, -2)] }
    elseif WEEK[t] and (#t > 3 or i > i0 or i1 > i0 or t == "fri" or t == "mon" or t == "tue" or t == "thu") then
      S.wday = WEEK[t]
      if nx and PART[nx] and not EXACT[nx] then
        S.part, step = PART[nx], 2
      end
    elseif t == "weekend" then
      S.wday = 7
    elseif (t == "in" or t == "after" or t == "within" or t == "+" or t == "-") and nx then
      if S.delta or S.rel then return nil end
      if nx == "the" and n2 and PART[n2] then
        S.part, step = PART[n2], 3
      else
        local n, unit, k = date_offset(w, i + 1, i1)
        local secs, last = dur_at(w, i + 1, i1)
        local sign = t == "-" and -1 or 1
        if n and (not last or k >= last) then
          S.delta, S.unit, step = sign * n, unit, k - i + 1
          S.week_offset = t == "in" and w[k]:match("^weeks?$")
        elseif secs and t ~= "+" and t ~= "-" then
          S.rel, step = secs * sign, last - i + 1
        else
          return nil
        end
      end
    elseif t == "every" or t == "each" then
      if not nx or S.recur then return nil end
      step = 2
      if nx == "other" then
        S.interval, nx, step = 2, n2, 3
      elseif (nx == "two" or nx == "2") and (n2 == "days" or n2 == "weeks" or n2 == "months" or n2 == "years") then
        S.interval, nx, step = 2, n2:sub(1, -2), 3
      end
      if nx == "day" or nx == "night" or nx == "morning" or nx == "evening" then
        S.recur = "day"
        if PART[nx] and nx ~= "day" then S.part = PART[nx] end
      elseif nx == "weekday" or nx == "weekdays" or nx == "workday" then
        S.recur = "weekday"
      elseif nx == "weekend" then
        S.recur = "weekend"
      elseif nx == "week" or nx == "month" or nx == "year" or nx == "hour" then
        S.recur = nx
      elseif nx and WEEK[nx] then
        S.recur, S.days = "week", { WEEK[nx] }
        local k = i + step
        while k + 1 <= i1 and (w[k] == "and" or w[k] == "&") and WEEK[w[k + 1]] do
          S.days[#S.days + 1] = WEEK[w[k + 1]]
          k = k + 2
        end
        step = k - i
      else
        local secs, k = dur_at(w, i + 1, i1)
        if not secs then return nil end
        S.recur, S.every, step = "interval", secs, k - i + 1
      end
    elseif RECUR[t] and not S.recur then
      S.recur = RECUR[t]
    elseif MONTH[t] or MONTH[(t:gsub("%.$", ""))] then
      local mo = MONTH[t] or MONTH[(t:gsub("%.$", ""))]
      local dd = nx and ordinal(nx)
      if dd then
        S.md, step = { mo, tonumber(dd) }, 2
        local yy = n2 and n2:match("^(%d%d%d%d)$")
        if yy then
          S.md[3], step = tonumber(yy), 3
        end
      elseif (i == i0 and i0 == 1 and i == i1 or nx and nx:match("^%d%d%d%d$")) and t ~= "may" and t ~= "mar" then
        S.md = { mo, 1 }
        local yy = nx and nx:match("^(%d%d%d%d)$")
        if yy then
          S.md[3], step = tonumber(yy), 2
        end
      else
        return nil
      end
    elseif S.recur == "month" and ordinal(t) and not S.repeat_day then
      S.repeat_day = ordinal(t)
      if S.repeat_day < 1 or S.repeat_day > 31 then return nil end
    elseif nx and (MONTH[nx] or nx == "of") and ordinal(t) then
      local dd = ordinal(t)
      local k = i + 1
      if w[k] == "of" then k = k + 1 end
      local mo = k <= i1 and MONTH[w[k]]
      if not mo then return nil end
      S.md, step = { mo, dd }, k - i + 1
      local yy = k + 1 <= i1 and w[k + 1]:match("^(%d%d%d%d)$")
      if yy then
        S.md[3], step = tonumber(yy), step + 1
      end
    elseif t:match("^%d%d%d%d%-%d%d?%-%d%d?") then
      local y, mo, d, rest = t:match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)(.*)$")
      S.ymd = { tonumber(y), tonumber(mo), tonumber(d) }
      if rest and rest ~= "" then
        local hh, mm, tail = rest:match("^t(%d%d?):(%d%d)(.*)$")
        if not hh or S.h then return nil end
        local sec, zone = tail:match("^:(%d%d)(.*)$")
        S.h, S.m, S.sec, S.ap = tonumber(hh), tonumber(mm), tonumber(sec) or 0, "24"
        if S.h > 23 or S.m > 59 or S.sec > 59 then return nil end
        zone = zone or tail
        if zone == "z" then
          S.offset = 0
        elseif zone ~= "" then
          local sign, zh, zm = zone:match("^([+-])(%d%d):?(%d%d)$")
          zh, zm = tonumber(zh), tonumber(zm)
          if not zh or zh > 23 or zm > 59 then return nil end
          S.offset = (zh * 3600 + zm * 60) * (sign == "-" and -1 or 1)
        end
      end
    elseif t:match("^%d%d?/%d%d?") then
      local mo, d, y = t:match("^(%d%d?)/(%d%d?)(.*)$")
      if not mo or y ~= "" and not y:match("^/%d%d$") and not y:match("^/%d%d%d%d$") then return nil end
      y = y:sub(2)
      if #y == 2 then y = "20" .. y end
      S.md = { tonumber(mo), tonumber(d), tonumber(y) }
    elseif HOLIDAY[t .. " " .. (nx or "") .. " " .. (n2 or "")] then
      S.md, step = { table.unpack(HOLIDAY[t .. " " .. nx .. " " .. n2]) }, 3
    elseif nx and HOLIDAY[t .. " " .. nx] then
      S.md, step = { table.unpack(HOLIDAY[t .. " " .. nx]) }, 2
    elseif HOLIDAY[t] then
      S.md = { table.unpack(HOLIDAY[t]) }
      if nx == "day" then step = 2 end
    elseif t == "sunset" or t == "sunrise" or t == "dusk" or t == "dawn" then
      S.sun = (t == "sunrise" or t == "dawn") and "rise" or "set"
    elseif t == "end" and nx == "of" and n2 then
      step = 3
      if w[i + 2] == "the" then
        n2, step = i + 3 <= i1 and w[i + 3], 4
      end
      if n2 == "day" then
        S.day, S.h, S.m, S.ap = 0, 17, 0, "24"
      elseif n2 == "week" then
        S.wday, S.h, S.m, S.ap = 6, 17, 0, "24"
      elseif n2 == "month" then
        S.eom = true
      else
        return nil
      end
    elseif PART[t] then
      if S.part or EXACT[t] and S.h then return nil end
      if (t == "lunch" or t == "breakfast" or t == "dinner") and i == i0 and (i > 1 or i < i1) then return nil end
      S.part = PART[t]
      if EXACT[t] then
        S.h, S.m, S.ap = PART[t], 0, "24"
      end
    elseif nx and (NUMS[t] or t == "a" or t == "an" or t:match("^%d")) and not S.rel and not S.delta then
      local n, unit, k = date_offset(w, i, i1)
      local secs, last = dur_at(w, i, i1)
      if not n or last and last > k then
        n, unit, k = secs, nil, last
      end
      if not n or k >= i1 then return nil end
      step = k - i + 2
      if w[k + 1] == "ago" then
        n = -n
      elseif w[k + 1] == "from" and k + 2 <= i1 and w[k + 2] == "now" then
        step = step + 1
      elseif unit and k + 2 <= i1 and (w[k + 1] == "from" or w[k + 1] == "after" or w[k + 1] == "before") then
        S.anchor = true
        if w[k + 1] == "before" then n = -n end
      elseif w[k + 1] ~= "later" then
        return nil
      end
      if unit then
        S.delta, S.unit = n, unit
      else
        S.rel = n
      end
    elseif FILL[t] and i < i1 then
      any = any
    else
      return nil
    end
    if not FILL[t] or step > 1 then any = true end
    i = i + step
  end
  if not any then return nil end

  now = now or os.time()
  local T = os.date("*t", now)
  local y, mo, d = T.year, T.month, T.day
  local hasday = false
  local function shift(days)
    local x = os.date("*t", mk(y, mo, d, 12) + days * 86400)
    y, mo, d = x.year, x.month, x.day
  end
  local function hour()
    local h, m = S.h, S.m or 0
    if h and not S.ap then
      if S.part and S.part >= 12 and h < 12 then
        h = h + 12
      elseif not S.part and h >= 1 and h <= 7 then
        h = h + 12
      end
    end
    if not h and S.part then
      h, m = S.part, 0
    end
    return h, m
  end
  local h, m = hour()
  if S.all and (h or S.sun or S.rel) or S.sun and h then return nil end
  if S.rel then
    if S.day or S.md or S.ymd or S.wday or S.mon or S.week or S.year1 or S.eom or S.recur or S.sun or h or S.delta then
      return nil
    end
    if math.abs(S.rel) < 1 and S.rel ~= 0 then return nil end
    return { t = floor(now + S.rel), time = true, rel = S.rel }
  end
  if S.day then
    shift(S.day)
    hasday = true
  end
  local function valid_day()
    if y < 1 or y > 9999 then return false end
    local check = os.date("*t", mk(y, mo, d, 12))
    return check.year == y and check.month == mo and check.day == d
  end
  if S.ymd then
    y, mo, d = table.unpack(S.ymd)
    if not valid_day() then return nil end
    hasday = true
  end
  if S.md then
    mo, d = S.md[1], S.md[2]
    if S.md[3] then
      y = S.md[3]
    elseif past then
      if mk(y, mo, d, h or 0, m) > now then y = y - 1 end
    elseif mk(y, mo, d, 23, 59) + 59 < now then
      y = y + 1
    end
    if not S.md[3] and mo == 2 and d == 29 then
      while y > 0 and y <= 9999 and not valid_day() do
        y = y + (past and -1 or 1)
      end
    end
    if not valid_day() then return nil end
    hasday = true
  end
  if S.eom then
    local x = os.date("*t", mk(y, mo + 1, 1, 12) - 86400)
    y, mo, d, hasday = x.year, x.month, x.day, true
    if S.business and (x.wday == 1 or x.wday == 7) then shift(x.wday == 1 and -2 or -1) end
  end
  if S.week then
    local ahead = (2 - T.wday) % 7
    if S.week == 1 then
      shift(ahead == 0 and 7 or ahead)
    elseif S.week == -1 then
      shift(ahead - 14 + (ahead == 0 and 7 or 0))
    else
      shift(ahead == 0 and 0 or ahead - 7)
    end
    hasday = true
  end
  if S.mon then
    local x = os.date("*t", mk(y, mo + S.mon, 1, 12))
    y, mo, d, hasday = x.year, x.month, 1, true
  end
  if S.year1 then
    y, mo, d, hasday = y + S.year1, 1, 1, true
  end
  if S.wday and S.recur then
    if S.recur ~= "week" or S.days then return nil end
    S.days = { S.wday }
  elseif S.wday then
    if S.week then
      shift((S.wday - 2) % 7)
    elseif hasday then
      if os.date("*t", mk(y, mo, d, 12)).wday ~= S.wday then return nil end
    elseif S.this or S.week_offset then
      shift((S.wday - 2) % 7 - (T.wday - 2) % 7)
    elseif S.back or past then
      local back = (T.wday - S.wday) % 7
      shift(-(back == 0 and (S.back or h and mk(y, mo, d, h, m) > now) and 7 or back))
    else
      local ahead = (S.wday - T.wday) % 7
      if ahead == 0 then
        local later = h and mk(y, mo, d, h, m) > now
        if S.next or not later then ahead = 7 end
      end
      shift(ahead)
    end
    hasday = true
  end
  if S.delta then
    if S.recur or S.offset or S.anchor and not hasday then return nil end
    y, mo, d = move(y, mo, d, S.delta, S.unit)
    if not valid_day() then return nil end
    hasday = true
  end
  if S.recur then
    local freq = S.recur
    if freq == "interval" or freq == "hour" then
      local every = S.every or 3600 * (S.interval or 1)
      if every < 1 or every > 3.2e9 or every % 1 ~= 0 or hasday or S.sun or h then return nil end
      return { t = now + every, time = true, recur = { freq = "interval", every = every } }
    end
    if S.repeat_day and hasday then return nil end
    local recur = {
      freq = freq,
      days = S.days,
      interval = S.interval,
      hour = h or 9,
      minute = m or 0,
      sun = S.sun,
      day = S.repeat_day or d,
      month = mo,
    }
    local anchor = mk(y, mo, d, 0)
    local interval = recur.interval
    recur.interval = nil
    local t = next_occurrence(recur, now, anchor)
    if not t then return nil end
    recur.anchor, recur.interval = t, interval
    return {
      t = t,
      time = h ~= nil or S.sun ~= nil,
      sun = S.sun,
      approx = S.sun ~= nil and not location()[3],
      recur = recur,
    }
  end
  if S.sun then
    local t = sun(y, mo, d, S.sun == "rise")
    if t and not hasday and t <= now then
      shift(1)
      t = sun(y, mo, d, S.sun == "rise")
    end
    return t and { t = t, time = true, sun = S.sun, approx = not location()[3] }
  end
  if not hasday and not h then return nil end
  if not hasday and h then
    local candidate = mk(y, mo, d, h, m)
    if past and candidate > now then
      shift(-1)
    elseif not past and candidate <= now then
      shift(1)
    end
  end
  local t = instant(y, mo, d, h or 9, m or 0, S.sec, S.offset or wall and 0)
  if not t then return nil end
  return { t = t, time = h ~= nil, allday = h == nil, civil = wall and not S.offset and os.date("!*t", t) or nil }
end

local function range(w, i, j, now, past, wall)
  local text = table.concat(w, " ", i, j)
  if #text > 192 then return end
  text = text
    :gsub("–", "-")
    :gsub("—", "-")
    :gsub(" until ", " to ")
    :gsub("%f[%a]noon%f[%A]", "12pm")
    :gsub("%f[%a]midnight%f[%A]", "12am")
    :gsub("between (%d[%d:]*%s*[ap]?m?) and ", "from %1 to ")
  text = text:gsub("(%d) ([ap]m)%f[%A]", "%1%2")
  local _, date_end = text:find("^%d%d%d%d%-%d%d?%-%d%d? ")
  local pos, a, b, nextpos = text:match("()(%d%d?:?%d?%d?[ap]?m?)%s*%-%s*(%d%d?:?%d?%d?[ap]?m?)()", date_end or 1)
  if not a or pos > 1 and text:sub(pos - 1, pos - 1) ~= " " or #a > 2 and tonumber(a) then
    pos, a, b, nextpos = text:match("()(%d%d?:?%d?%d?[ap]?m?) to (%d%d?:?%d?%d?[ap]?m?)()")
  end
  if not a then return end
  local left, right = text:sub(1, pos - 1), text:sub(nextpos)
  if left ~= "" and left:sub(-1) ~= " " or right ~= "" and right:sub(1, 1) ~= " " then return end
  local h, m, _, ap = clock(a)
  local eh, em, _, ep = clock(b)
  if not h or not eh then return end
  if not ap and h > 0 and h < 12 and (ep == "p" and h + 12 < eh or h < 8 and not ep) then h = h + 12 end
  if not ep and eh > 0 and eh < 12 and eh <= h and eh + 12 >= h then eh = eh + 12 end
  local words = {}
  for word in left:gmatch("%S+") do
    words[#words + 1] = word
  end
  if words[#words] == "from" or words[#words] == "at" then words[#words] = nil end
  words[#words + 1] = string.format("%02d:%02d", h, m)
  for word in right:gmatch("%S+") do
    words[#words + 1] = word
  end
  local d = parse_date(words, 1, #words, now, past, wall)
  if not d or d.recur then return end
  local x = os.date(wall and "!*t" or "*t", d.t)
  if eh < h and h >= 18 and eh < 12 then x.day = x.day + 1 end
  d.finish = instant(x.year, x.month, x.day, eh, em, 0, wall and 0)
  if d.finish and d.finish > d.t then return d end
end

local function pdate(w, i, j, now, past, wall)
  if i > j or #w[i] > 64 or #w[j] > 64 then return nil end
  for k = i, j do
    local t = w[k]
    if
      t == "to"
      or t == "until"
      or t == "between"
      or t:find("–", 1, true)
      or t:find("—", 1, true)
      or (t:find("-", 1, true) and (i ~= j or t:find("[ap:]")) and not t:find("^%d%d%d%d%-"))
    then
      local d = range(w, i, j, now, past, wall)
      if d then return d end
      break
    end
  end
  return parse_date(w, i, j, now, past, wall)
end

local ORD <const> = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
local FREQ <const> = {
  day = "Every day",
  weekday = "Every weekday",
  weekend = "Every weekend",
  week = "Every week",
  month = "Every month",
  year = "Every year",
}

local function clock12(t) return zwei.time.stamp(t, "time") end
M.clock = clock12

local function dayname(t, now)
  now = now or os.time()
  local a, b = os.date("*t", t), os.date("*t", now)
  local diff = floor((mk(a.year, a.month, a.day, 12) - mk(b.year, b.month, b.day, 12)) / 86400 + 0.5)
  if diff == 0 then return "Today" end
  if diff == 1 then return "Tomorrow" end
  if diff == -1 then return "Yesterday" end
  if diff > 1 and diff < 7 then return ORD[a.wday] end
  local s = os.date("%a, %b ", t) .. a.day
  if a.year ~= b.year then s = s .. ", " .. a.year end
  return s
end

function M.label(d)
  if type(d) == "number" then d = { t = d, time = true } end
  if not d then return "" end
  local r = d.recur
  if r then
    local head
    if r.freq == "interval" then return "Every " .. zwei.time.fmt(r.every, "long") end
    if r.days then
      local names = {}
      for i, x in ipairs(r.days) do
        names[i] = ORD[x]
      end
      head = "Every " .. table.concat(names, " and ")
    else
      head = FREQ[r.freq] or "Repeating"
    end
    if r.interval == 2 then head = head:gsub("^Every ", "Every other ") end
    if r.freq == "month" and r.day then head = head .. " on the " .. r.day .. suffix(r.day) end
    if d.sun then return head .. " at " .. (d.sun == "rise" and "sunrise" or "sunset") end
    return d.time and (head .. " at " .. clock12(d.t)) or head
  end
  local day = dayname(d.t)
  if d.sun then
    return day
      .. " at "
      .. (d.sun == "rise" and "sunrise" or "sunset")
      .. " ("
      .. (d.approx and "≈" or "")
      .. clock12(d.t)
      .. ")"
  end
  if not d.time then return day end
  local finish = d.finish
    and (
      (os.date("%Y%j", d.finish) ~= os.date("%Y%j", d.t) and " – " .. dayname(d.finish) .. " " or "–")
      .. clock12(d.finish)
    )
  return day .. " at " .. clock12(d.t) .. (finish or "")
end

local function native_date(text)
  if zwei.headless or not opt("native", true) then return nil end
  local r = N.host("nl.date", { text = text })
  if type(r) == "table" and r[1] then return r end
end

function M.date(text, o)
  if text == nil then return nil end
  if type(text) == "number" then
    if text >= -62135596800 and text <= 253402300799 then return { t = floor(text), time = true } end
    return nil
  end
  if #tostring(text) > 1024 then return nil end
  local _, w = tokens(tostring(text))
  if #w == 0 or #w > 32 then return nil end
  local d = pdate(w, 1, #w, o and o.now, o and o.past, o and o.civil)
  if d then
    if not d.civil then d.label = M.label(d) end
    return d
  end
  if
    o and (o.native == false or o.civil or o.past or o.now)
    or tostring(text):find("%d%d%d%d%-")
    or tostring(text):find("%d:%d")
  then
    return nil
  end
  local hits = native_date(tostring(text))
  local h = hits and hits[1]
  if h and h.text and #hits == 1 and h.text == zwei.str.trim(tostring(text)) then
    return {
      t = floor(h.t),
      time = not h.allday,
      allday = h.allday,
      native = true,
      label = M.label { t = h.t, time = not h.allday },
    }
  end
end

function M.extract(text, o)
  if #text > 16384 then return nil, text end
  local _, w, _, at = tokens(text)
  local n = #w
  if n > 256 then return nil, text end
  local best
  for i = 1, n do
    for j = math.min(n, i + 11), i, -1 do
      if not best or j - i > best[2] - best[1] then
        local single = i == j and (WEEK[w[i]] and #w[i] <= 3 or w[i]:match("^%d+$"))
        if not single and not FILL[w[i]] then
          local d = pdate(w, i, j, o and o.now, o and o.past)
          if d then
            local a = i
            while a > 1 and FILL[w[a - 1]] and w[a - 1] ~= "the" do
              a = a - 1
            end
            best = { a, j, d }
          end
        end
      end
    end
  end
  if not best then
    local hits = not (o and o.native == false) and native_date(text)
    if hits and hits[1] then
      local h = hits[1]
      local rest = text:gsub(h.text:gsub("%p", "%%%0"), "", 1):gsub("%s+", " ")
      return { t = floor(h.t), time = not h.allday, native = true, label = M.label { t = h.t, time = not h.allday } },
        zwei.str.trim(rest),
        h.text
    end
    return nil, text
  end
  local a, b = at[best[1]][3], at[best[2]][4]
  local rest = zwei.str.trim(text:sub(1, a - 1)) .. " " .. zwei.str.trim(text:sub(b + 1))
  local d = best[3]
  d.label = M.label(d)
  return d, zwei.str.trim(rest), text:sub(a, b)
end

function M.period(text)
  local _, w = tokens(type(text) == "string" and text or "")
  return M._period(w, 1, #w)
end

function M._period(w, i, j)
  local s = table.concat(w, " ", i, j):gsub("^from ", ""):gsub("^in ", ""):gsub("^during ", "")
  local now = os.time()
  local T = os.date("*t", now)
  local today = mk(T.year, T.month, T.day)
  local function days(n) return mk(T.year, T.month, T.day - n) end
  local monday = days((T.wday - 2) % 7)
  if s == "today" then return { from = today, to = now, label = "Today" } end
  if s == "yesterday" then return { from = days(1), to = today, label = "Yesterday" } end
  if s == "this week" then return { from = monday, to = now, label = "This Week" } end
  if s == "last week" or s == "past week" then
    return { from = days((T.wday - 2) % 7 + 7), to = monday, label = "Last Week" }
  end
  if s == "this month" then return { from = mk(T.year, T.month, 1), to = now, label = "This Month" } end
  if s == "last month" or s == "past month" then
    return { from = mk(T.year, T.month - 1, 1), to = mk(T.year, T.month, 1), label = "Last Month" }
  end
  if s == "this year" then return { from = mk(T.year, 1, 1), to = now, label = "This Year" } end
  if s == "last year" then return { from = mk(T.year - 1, 1, 1), to = mk(T.year, 1, 1), label = "Last Year" } end
  if s == "recently" or s == "recent" then return { from = days(7), to = now, label = "Recently" } end
  local n, u = s:match("^[lp]a?st (%w+) (%a+)$")
  if not n then
    u = s:match("^[lp]a?st (%a+)$")
    n = "1"
  end
  if n and u then
    local k, mult = number(n), UNIT[u]
    if k and k > 0 and k % 1 == 0 and k <= 36500 and mult and mult >= 3600 then
      local word = ({ [3600] = "hour", [86400] = "day", [604800] = "week" })[mult] or u
      local from = mult == 3600 and now - k * mult
        or mk(T.year, T.month, T.day - k * mult // 86400, T.hour, T.min) + T.sec
      return { from = from, to = now, label = "Past " .. (k == 1 and word or zwei.str.plural(k, word)) }
    end
  end
  local since = s:match("^since (.+)$")
  if since then
    local _, sw = tokens(since)
    local d = pdate(sw, 1, #sw, now, true)
    if d and not d.recur then
      local x = os.date("*t", d.t)
      local from = d.time and d.t or mk(x.year, x.month, x.day)
      if from > now then return nil end
      return { from = from, to = now, label = "Since " .. dayname(d.t) }
    end
  end
  local _, sw = tokens(s)
  local d = #sw > 0 and pdate(sw, 1, #sw, now, true)
  if d and not d.time and not d.recur then
    local x = os.date("*t", d.t)
    local a = mk(x.year, x.month, x.day)
    return { from = a, to = mk(x.year, x.month, x.day + 1), label = dayname(a) }
  end
end

local apps, appgen
local ALIAS <const> = {
  vscode = "Visual Studio Code",
  code = "Visual Studio Code",
  chrome = "Google Chrome",
  iterm = "iTerm",
  iterm2 = "iTerm",
  word = "Microsoft Word",
  excel = "Microsoft Excel",
  powerpoint = "Microsoft PowerPoint",
  outlook = "Microsoft Outlook",
  teams = "Microsoft Teams",
  settings = "System Settings",
  preferences = "System Settings",
  ["app store"] = "App Store",
  terminal = "Terminal",
  finder = "Finder",
  firefox = "Firefox",
  ["activity monitor"] = "Activity Monitor",
}

local function appindex()
  local ok, list = pcall(zwei.app.list)
  if not ok or not list then return apps or {} end
  if apps and appgen == list then return apps end
  apps, appgen = {}, list
  local by = {}
  for _, a in ipairs(list) do
    local name = a.name or ""
    local k = low(name)
    if not by[k] then by[k] = a end
    local bare = k:gsub("^microsoft ", ""):gsub("^google ", ""):gsub("^adobe ", "")
    if not by[bare] then by[bare] = a end
    local tight = k:gsub("[%s%-]", "")
    if not by[tight] then by[tight] = a end
  end
  by.finder = by.finder
    or { name = "Finder", path = "/System/Library/CoreServices/Finder.app", id = "com.apple.finder" }
  for alias, name in pairs(ALIAS) do
    if not by[alias] and by[low(name)] then by[alias] = by[low(name)] end
  end
  apps = by
  return apps
end

function M.app(name)
  if not name or name == "" then return nil end
  local k = low(name):gsub("%.app$", "")
  local idx = appindex()
  return idx[k] or idx[(k:gsub("[%s%-]", ""))]
end

local HOME <const> = os.getenv("HOME") or "~"
local FOLDERS <const> = {
  downloads = "~/Downloads",
  download = "~/Downloads",
  desktop = "~/Desktop",
  documents = "~/Documents",
  docs = "~/Documents",
  home = "~",
  pictures = "~/Pictures",
  photos = "~/Pictures",
  music = "~/Music",
  movies = "~/Movies",
  videos = "~/Movies",
  applications = "/Applications",
  apps = "/Applications",
  ["icloud"] = "~/Library/Mobile Documents/com~apple~CloudDocs",
  ["icloud drive"] = "~/Library/Mobile Documents/com~apple~CloudDocs",
  trash = "~/.Trash",
  library = "~/Library",
  projects = "~/Projects",
  dev = "~/Developer",
  developer = "~/Developer",
  code = "~/Code",
  screenshots = "~/Desktop",
}

local function home_short(p) return p:sub(1, #HOME) == HOME and "~" .. p:sub(#HOME + 1) or p end
local function home_long(p) return p:sub(1, 1) == "~" and HOME .. p:sub(2) or p end

function M.folder(s)
  local trimmed = zwei.str.trim(s)
  if trimmed:find("^[~/]") then return home_long(trimmed) end
  s = low(s):gsub("^the ", ""):gsub("^my ", ""):gsub(" folder$", ""):gsub(" directory$", "")
  local f = FOLDERS[s]
  if f then return home_long(f) end
end

local KINDS <const> = {
  pdf = { "PDF", "com.adobe.pdf", "pdf" },
  image = { "Images", "public.image" },
  photo = { "Photos", "public.image" },
  picture = { "Images", "public.image" },
  screenshot = { "Screenshots", "public.image", nil, "Screenshot" },
  video = { "Videos", "public.movie" },
  movie = { "Videos", "public.movie" },
  song = { "Audio", "public.audio" },
  music = { "Audio", "public.audio" },
  audio = { "Audio", "public.audio" },
  doc = { "Documents", "public.content" },
  document = { "Documents", "public.content" },
  spreadsheet = { "Spreadsheets", "public.spreadsheet" },
  presentation = { "Presentations", "public.presentation" },
  slide = { "Presentations", "public.presentation" },
  zip = { "Archives", "public.archive" },
  archive = { "Archives", "public.archive" },
  folder = { "Folders", "public.folder" },
  app = { "Apps", "com.apple.application-bundle" },
  text = { "Text", "public.plain-text" },
  code = { "Source Code", "public.source-code" },
  markdown = { "Markdown", "net.daringfireball.markdown", "md" },
  dmg = { "Disk Images", "com.apple.disk-image", "dmg" },
  file = { "Files" },
  word = { "Word Documents", "org.openxmlformats.wordprocessingml.document", "docx" },
  keynote = { "Keynote", "com.apple.keynote.key", "key" },
  csv = { "CSV", "public.comma-separated-values-text", "csv" },
  link = { "Links", "public.url" },
  url = { "Links", "public.url" },
  gif = { "GIFs", "com.compuserve.gif", "gif" },
  png = { "PNG", "public.png", "png" },
  jpg = { "JPEG", "public.jpeg", "jpg" },
  jpeg = { "JPEG", "public.jpeg", "jpg" },
  mp3 = { "MP3", "public.mp3", "mp3" },
  mp4 = { "MP4", "public.mpeg-4", "mp4" },
  json = { "JSON", "public.json", "json" },
}

function M.kind(s)
  local k = KINDS[stem(low(s))] or KINDS[low(s)]
  if k then return { name = stem(low(s)), title = k[1], uti = k[2], ext = k[3], prefix = k[4] } end
end

local LANGS <const> = {
  english = "en",
  spanish = "es",
  french = "fr",
  german = "de",
  italian = "it",
  portuguese = "pt",
  japanese = "ja",
  chinese = "zh",
  korean = "ko",
  russian = "ru",
  arabic = "ar",
  dutch = "nl",
  swedish = "sv",
  polish = "pl",
  turkish = "tr",
  hindi = "hi",
  ukrainian = "uk",
  greek = "el",
  danish = "da",
  norwegian = "no",
  finnish = "fi",
  czech = "cs",
  hebrew = "he",
  thai = "th",
  vietnamese = "vi",
  indonesian = "id",
  bengali = "bn",
  urdu = "ur",
  filipino = "tl",
  malay = "ms",
  tamil = "ta",
  telugu = "te",
  gujarati = "gu",
  punjabi = "pa",
  marathi = "mr",
  kannada = "kn",
  malayalam = "ml",
  nepali = "ne",
  persian = "fa",
  swahili = "sw",
  romanian = "ro",
  hungarian = "hu",
  bulgarian = "bg",
  croatian = "hr",
  serbian = "sr",
  slovak = "sk",
  slovenian = "sl",
  latvian = "lv",
  lithuanian = "lt",
  estonian = "et",
  catalan = "ca",
  basque = "eu",
  irish = "ga",
  welsh = "cy",
  icelandic = "is",
  armenian = "hy",
  georgian = "ka",
  albanian = "sq",
  afrikaans = "af",
  amharic = "am",
  ["simplified chinese"] = "zh-CN",
  ["traditional chinese"] = "zh-TW",
}

local function language_name(s) return (s:gsub("%f[%a]%l", string.upper)) end

function M._languages()
  local list = {}
  for name in pairs(LANGS) do
    list[#list + 1] = language_name(name)
  end
  table.sort(list)
  return list
end

local SLOTS = {}
M.slots = SLOTS

function M.slot(name, fn, o)
  o = o or {}
  assert(type(name) == "string" and name:match("^%S+$") and type(fn) == "function", "Expected a slot name and parser")
  assert(
    not o.max or type(o.max) == "number" and math.tointeger(o.max) and o.max >= 1,
    "Expected a positive word limit"
  )
  SLOTS[name] = { parse = fn, max = o.max, free = o.free, lazy = o.lazy, fmt = o.fmt }
end

local STOP_NAME <const> = {
  about = true,
  that = true,
  saying = true,
  re = true,
  to = true,
  with = true,
  ["and"] = true,
  the = true,
  a = true,
  my = true,
  regarding = true,
  on = true,
  at = true,
  ["in"] = true,
  tomorrow = true,
  today = true,
}

local function text_slot(_, orig) return orig end
M.slot("text", text_slot, { free = true, lazy = true })
M.slot("word", function(_, orig) return orig end, { max = 1 })
M.slot("number", function(l)
  local n = number(l)
  if n then return n end
  if l:find("[%d)][%s]*[-+*/^%%]") and not l:find("[^%d%s.+%-*/^%%()]") then
    local r = zwei.calc.eval(l)
    local v = r and not r.unit and r.value
    if type(v) == "number" and v == v and math.abs(v) < math.huge then return v end
  end
end, { max = 4 })
M.slot(
  "duration",
  function(l) return duration(l, true) end,
  { max = 7, fmt = function(v) return zwei.time.fmt(v, "long") end }
)
function M._date_fragment(title, dated)
  if
    title:find("%d%d%d%d%-%d")
    or title:find("%d:%d%d")
    or title:find("%d%s*[ap]m%f[%A]")
    or title:find(" at %d")
    or title:match(" from$")
    or title:find("%d/%d+/%d")
    or title:match("%d/%d+$")
  then
    return true
  end
  local unit = title:match(" in [%d.]+ (%a+)")
  if unit and UNIT[unit] then return true end
  local previous
  for word, pos in title:gmatch("(%S+)()") do
    if word == "today" or word == "yesterday" or TOMORROW[word] or RECUR[word] and previous then return true end
    if WEEK[previous] and (word == "and" or word == "at" or word == "or") then return true end
    if previous and (MONTH[previous] and word:match("^%d") or MONTH[word] and ordinal(previous)) then
      if not dated or pos > #title or title:find("^%s+%d", pos) then return true end
    end
    previous = word
  end
  return WEEK[previous] ~= nil
end

M.slot("date", function(_, _, w, i, j)
  if j == i and (w[i]:match("^%d+$") or FILL[w[i]]) then return nil end
  local d = pdate(w, i, j)
  if d then d.label = M.label(d) end
  return d
end, { max = 12, fmt = function(d) return d.label end })
M.slot("time", function(_, _, w, i, j)
  local d = pdate(w, i, j)
  if d and d.time then
    d.label = M.label(d)
    return d
  end
end, { max = 5, fmt = function(d) return d.label end })
M.slot(
  "period",
  function(_, _, w, i, j) return M._period(w, i, j) end,
  { max = 5, fmt = function(p) return p.label end }
)
M.slot("app", function(l)
  if STOP_NAME[l] then return nil end
  return M.app(l)
end, { max = 4, fmt = function(a) return a.name end })
M.slot("apps", function(_, orig)
  local l = low(orig)
  local out = {}
  for part in (l:gsub("%s*,%s*", " and "):gsub(" & ", " and ") .. " and "):gmatch("(.-) and ") do
    if part ~= "" then
      local a = M.app(part)
      if not a then return nil end
      out[#out + 1] = a
    end
  end
  return #out > 0 and out or nil
end, {
  max = 12,
  fmt = function(list)
    local names = {}
    for i, a in ipairs(list) do
      names[i] = a.name
    end
    if #names <= 1 then return names[1] or "" end
    return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
  end,
})
M.slot("folder", function(l, orig) return M.folder(orig or l) end, { max = 4, fmt = home_short })
M.slot("file", function(l, orig)
  if l:find("^[~/]") then return home_long(orig) end
  return M.folder(l) or orig
end, { max = 8, free = true, lazy = true })
M.slot("contact", function(l, orig, w, i, j)
  for k = i, j do
    if STOP_NAME[w[k]] or w[k] == "subject" then return nil end
  end
  return orig
end, { max = 8, free = true })
M.slot("kind", function(l) return M.kind(l) end, { max = 1, fmt = function(k) return k.title end })
M.slot("lang", function(l)
  local code = LANGS[l]
  if code then return { name = language_name(l), code = code } end
end, { max = 2, fmt = function(x) return x.name end })

local function lex(p)
  local out, i = {}, 1
  while i <= #p do
    local c = p:sub(i, i)
    if c:match("%s") then
      i = i + 1
    elseif c == "{" then
      local j = assert(p:find("}", i, true), "unclosed { in " .. p)
      out[#out + 1] = { slot = p:sub(i + 1, j - 1) }
      i = j + 1
    elseif c:match("[%[%]()|]") then
      out[#out + 1] = c
      i = i + 1
    else
      local j = p:find("[%s%[%]()|{]", i) or #p + 1
      local lit = low(p:sub(i, j - 1))
      out[#out + 1] = { lit = lit, st = stem(lit) }
      i = j
    end
  end
  return out
end

local alts

local function slotnode(s)
  local name, kind = s:match("^([%w_]+):(.+)$")
  name = name or s
  if not kind then kind = SLOTS[name] and name or "text" end
  if kind:find("[|/]") or not SLOTS[kind] then
    local map, list = {}, {}
    for choice in kind:gmatch("[^|]+") do
      local canon
      for syn in choice:gmatch("[^/]+") do
        canon = canon or syn
        map[low(syn)] = canon
      end
      list[#list + 1] = canon
    end
    return { slot = name, kind = "enum", map = map, choices = list }
  end
  return { slot = name, kind = kind }
end

local function seq(L, k, depth)
  local nodes = {}
  while k <= #L do
    local t = L[k]
    if t == "|" or t == ")" or t == "]" then break end
    if t == "[" or t == "(" then
      local inner
      inner, k = alts(L, k + 1, depth + 1)
      assert(L[k] == (t == "[" and "]" or ")"), "unclosed group in intent pattern")
      nodes[#nodes + 1] = t == "[" and { opt = inner } or inner
      k = k + 1
    elseif t.lit then
      nodes[#nodes + 1] = t
      k = k + 1
    else
      nodes[#nodes + 1] = slotnode(t.slot)
      k = k + 1
    end
  end
  return nodes, k
end

alts = function(L, k, depth)
  assert(depth <= 64, "intent pattern nested too deeply")
  local branches = {}
  while true do
    local s
    s, k = seq(L, k, depth)
    branches[#branches + 1] = #s == 1 and s[1] or { seq = s }
    if L[k] == "|" then
      k = k + 1
    else
      break
    end
  end
  if #branches == 1 then return branches[1], k end
  return { alt = branches }, k
end

local function required(node, out)
  if node.lit then
    out[#out + 1] = node.st
  elseif node.seq then
    for _, n in ipairs(node.seq) do
      required(n, out)
    end
  elseif node.alt then
    local set = {}
    for _, b in ipairs(node.alt) do
      local first = b.seq and b.seq[1] or b
      if not first or not first.lit then return out end
      set[first.st], set[first.lit] = true, true
    end
    out[#out + 1] = set
  elseif node.kind == "enum" then
    local set = {}
    for k in pairs(node.map) do
      local w = k:match("^%S+")
      set[w], set[stem(w)] = true, true
    end
    out[#out + 1] = set
  end
  return out
end

local function least(node, after, last)
  if node.lit then return 1 end
  if node.kind then
    node.after, node.last = after, last
    return 1
  end
  local n = 0
  if node.seq then
    for i = #node.seq, 1, -1 do
      n = n + least(node.seq[i], after + n, last and i == #node.seq)
    end
  elseif node.alt then
    for i, b in ipairs(node.alt) do
      local m = least(b, after, last)
      n = i == 1 and m or math.min(n, m)
    end
  elseif node.opt then
    least(node.opt, after, last)
  end
  return n
end

local function compile(p)
  local words = lex(p)
  local root, k = alts(words, 1, 0)
  assert(k > #words, "unmatched group in intent pattern")
  return { root = root, req = required(root, {}), least = least(root, 0, true), src = p }
end
M.compile = compile

local function enum(node, l)
  local v = node.map[l]
  if v then return v end
  local s = {}
  for w in l:gmatch("%S+") do
    s[#s + 1] = stem(w)
  end
  return node.map[table.concat(s, " ")]
end

local function walk(node, j, C, k)
  C.steps = C.steps - 1
  if C.steps < 0 then return false end
  if node.lit then
    local t = C.w[j]
    if t and (t == node.lit or C.st[j] == node.st) then
      C.lits = C.lits + 1
      C.L[C.lits] = j
      if k(j + 1) then return true end
      C.lits = C.lits - 1
    end
    return false
  elseif node.seq then
    local s = node.seq
    local function go(i, jj)
      if i > #s then return k(jj) end
      return walk(s[i], jj, C, function(j2) return go(i + 1, j2) end)
    end
    return go(1, j)
  elseif node.alt then
    for _, b in ipairs(node.alt) do
      if walk(b, j, C, k) then return true end
    end
    return false
  elseif node.opt then
    return walk(node.opt, j, C, k) or k(j)
  end
  local n = C.n
  if j > n then return false end
  local T = node.kind == "enum" and { max = 3 } or SLOTS[node.kind]
  if not T then return false end
  local hi = math.min(n - node.after, j + (T.max or n) - 1)
  if node.last and hi < n then return false end
  local a, b, step = hi, j, -1
  if T.lazy then
    a, b, step = j, hi, 1
  end
  if node.last then
    a, b = n, n
  end
  for e = a, b, step do
    C.steps = C.steps - 1
    if C.steps < 0 then return false end
    local key = node.kind .. "\0" .. j .. "\0" .. e
    local v = C.cache[key]
    local orig
    if T.free then
      orig = C.text:sub(C.at[j][3], C.at[e][4])
      orig = orig:match('^"(.*)"$') or orig:match("^“(.*)”$") or orig
    elseif node.kind == "apps" then
      orig = C.text:sub(C.at[j][1], C.at[e][2])
    end
    if v == nil then
      if T.parse == text_slot then
        v = orig
      else
        local l = table.concat(C.w, " ", j, e)
        if node.kind == "enum" then
          v = enum(node, l)
        else
          local ok, value = pcall(T.parse, l, orig or table.concat(C.o, " ", j, e), C.w, j, e)
          if ok then
            v = value
          elseif not C.failed[node.kind] then
            C.failed[node.kind] = true
            N.report("nl slot " .. node.kind, tostring(value))
          end
        end
      end
      if v == nil then v = false end
      if node.kind ~= "enum" then C.cache[key] = v end
    end
    if v ~= false then
      local old, oldr, oldj = C.S[node.slot], C.R[node.slot], C.J[node.slot]
      C.S[node.slot], C.R[node.slot], C.J[node.slot] = v, orig or table.concat(C.o, " ", j, e), { j, e, node.kind }
      local span = e - j + 1
      if T.free then
        C.free = C.free + span
      else
        C.typed = C.typed + span
      end
      if k(e + 1) then return true end
      if T.free then
        C.free = C.free - span
      else
        C.typed = C.typed - span
      end
      C.S[node.slot], C.R[node.slot], C.J[node.slot] = old, oldr, oldj
    end
  end
  return false
end

local function context(text, polite)
  local o, w, st, at = tokens(text)
  local n = #w
  if polite and w[n] == "please" then
    o[n], w[n], st[n], at[n] = nil, nil, nil, nil
  end
  local set = {}
  for i = 1, #w do
    set[w[i]], set[st[i]] = true, true
  end
  return { text = text, o = o, w = w, st = st, at = at, n = #w, set = set, cache = {}, failed = {} }
end

local function try(pat, C)
  if C.n < pat.least then return nil end
  for _, need in ipairs(pat.req) do
    if type(need) == "string" then
      if not C.set[need] then return nil end
    else
      local hit = false
      for word in pairs(need) do
        if C.set[word] then
          hit = true
          break
        end
      end
      if not hit then return nil end
    end
  end
  C.S, C.R, C.J, C.L, C.lits, C.typed, C.free = {}, {}, {}, {}, 0, 0, 0
  C.steps = 8192
  if walk(pat.root, 1, C, function(j) return j == C.n + 1 end) then
    local cover = (C.lits + C.typed) / C.n
    local words = { slots = C.J, lits = table.move(C.L, 1, C.lits, 1, {}), at = C.at }
    for k, v in pairs(C.S) do
      if type(v) == "table" and not getmetatable(v) then C.S[k] = zwei.tbl.copy(v) end
    end
    return C.S, 60 * cover + 4 * C.lits + 2 * C.typed - C.free * 0.5, C.R, words
  end
end

function M.match(pattern, text)
  local pat = type(pattern) == "table" and pattern or compile(pattern)
  local C = context(text)
  if C.n == 0 then return nil end
  local S, _, R = try(pat, C)
  if not S and C.n > 1 and C.w[C.n] == "please" then
    S, _, R = try(pat, context(text, true))
  end
  return S, R
end

local intents, byid = {}, {}
M._intents = intents

function M.define(spec, owner)
  owner = owner or spec.owner or N.owner() or "user"
  local pats = {}
  for _, p in ipairs(spec) do
    pats[#pats + 1] = compile(p)
  end
  for _, p in ipairs(spec.patterns or {}) do
    pats[#pats + 1] = compile(p)
  end
  assert(#pats > 0, "an intent needs a pattern")
  local id = owner .. "." .. (spec.id or (spec[1] or spec.patterns[1]):gsub("[^%w]+", "_"):gsub("_+$", ""))
  local it = { spec = spec, pats = pats, owner = owner, id = id }
  if byid[id] then
    for i, x in ipairs(intents) do
      if x.id == id then intents[i] = it end
    end
  else
    intents[#intents + 1] = it
  end
  byid[id] = it
  return it
end

function M.remove(owner)
  for i = #intents, 1, -1 do
    if intents[i].owner == owner then
      byid[intents[i].id] = nil
      table.remove(intents, i)
    end
  end
end

function M.list()
  local out = {}
  for i, it in ipairs(intents) do
    local pats = {}
    for k, p in ipairs(it.pats) do
      pats[k] = p.src
    end
    out[i] = {
      id = it.id,
      owner = it.owner,
      patterns = pats,
      title = type(it.spec.title) == "string" and it.spec.title or nil,
    }
  end
  return out
end

local function fmtslot(v)
  if type(v) ~= "table" then return tostring(v) end
  if v.label then return v.label end
  if v.title then return v.title end
  if v.name then return v.name end
  if v[1] and type(v[1]) == "table" then return SLOTS.apps.fmt(v) end
  return ""
end
M.fmt = fmtslot

local function render(tpl, S, m)
  if type(tpl) == "function" then return tpl(S, m) end
  if type(tpl) ~= "string" then return nil end
  return (tpl:gsub("{([%w_]+)}", function(k) return S[k] ~= nil and fmtslot(S[k]) or "" end):gsub("%s+", " "))
end

local function enabled(it)
  local pkg = package.loaded["zwei.pkg"]
  if it.owner ~= "user" and pkg and pkg.get(it.owner) and not pkg.enabled(it.owner) then return false end
  if it.spec.package and pkg then
    local p = pkg.get(it.spec.package)
    if not p or not p.enabled then return false end
  end
  if it.spec.when then
    local ok, v = pcall(it.spec.when)
    return ok and v
  end
  return true
end

local function finish(it, S, score, text, R, W)
  local spec = it.spec
  local m = {
    id = it.id,
    owner = it.owner,
    slots = S,
    raw = R,
    score = score + (spec.score or 0),
    text = text,
    spec = spec,
    words = W,
  }
  if spec.check then
    local ok, v = pcall(spec.check, S, m)
    if not ok then
      N.report("nl check " .. it.id, tostring(v))
      return nil
    end
    if not v then return nil end
  end
  local ok, title, sub, icon = pcall(
    function()
      return render(spec.title, S, m),
        render(spec.subtitle, S, m),
        type(spec.icon) == "function" and spec.icon(S) or spec.icon
    end
  )
  if not ok then
    N.report("nl render " .. it.id, tostring(title))
    return nil
  end
  m.title, m.subtitle, m.icon = title or text, sub, icon
  if spec.act then
    local ok, plan = pcall(spec.act, S, m)
    if not ok then
      N.report("nl action " .. it.id, tostring(plan))
      return nil
    end
    m.plan = plan
  end
  return m
end

function M.parse(text, o)
  o = o or {}
  if type(text) ~= "string" or #text > 16384 then return {} end
  local C = context(text)
  if C.n == 0 or C.n > 256 then return {} end
  local out = {}
  local polite = C.w[C.n] == "please" and C.n > 1 and context(text, true) or nil
  local function best_match(it, ctx)
    local best, bs, br, bw
    for _, pat in ipairs(it.pats) do
      local S, sc, R, W = try(pat, ctx)
      if S and (not bs or sc > bs) then
        best, bs, br, bw = S, sc, R, W
      end
    end
    return best, bs, br, bw
  end
  for _, it in ipairs(o.id and { byid[o.id] } or intents) do
    if (not o.owner or o.owner == it.owner) and (not o.later or it.spec.later) then
      local best, bs, br, bw = best_match(it, C)
      if polite and (not best or not best.when) then
        local S, sc, R, W = best_match(it, polite)
        if not best or S and S.when then
          best, bs, br, bw = S, sc, R, W
        end
      end
      if best and enabled(it) then
        local m = finish(it, best, bs, text, br, bw)
        if m then out[#out + 1] = m end
      end
    end
  end
  table.sort(out, function(a, b) return a.score > b.score or a.score == b.score and a.id < b.id end)
  if o.limit then
    local n = math.min(#out, math.max(0, math.floor(tonumber(o.limit) or 0)))
    for i = #out, n + 1, -1 do
      out[i] = nil
    end
  end
  if not o.owner and not o.later and not o.id then M._last = { text = text, list = out } end
  return out
end

local DATE <const> = {
  date = true,
  time = true,
  walltime = true,
  duration = true,
  period = true,
  appointment = true,
  eventlength = true,
  possessive = true,
}
local ENTITY <const> = {
  app = true,
  apps = true,
  file = true,
  folder = true,
  contact = true,
  kind = true,
  venue = true,
  lang = true,
  recipient = true,
}
local NUMBER <const> = { number = true, pct = true }

function M.spans(text)
  local lead = #text:match("^%s*")
  local s = text:sub(lead + 1)
  local list = M._last and M._last.text == s and M._last.list or M.parse(s, { limit = 4 })
  local m
  for _, x in ipairs(list) do
    if x.spec.show ~= false then
      m = x
      break
    end
  end
  local W = m and m.words
  if not W then return nil end
  local out = {}
  local function add(a, b, kind)
    if W.at[a] and W.at[b] then out[#out + 1] = { W.at[a][1] + lead, W.at[b][2] + lead, kind } end
  end
  for _, j in ipairs(W.lits) do
    add(j, j, "keyword")
  end
  for _, r in pairs(W.slots) do
    local k = r[3]
    local kind = DATE[k] and "date" or ENTITY[k] and "entity" or NUMBER[k] and "number" or k == "enum" and "keyword"
    if kind then add(r[1], r[2], kind) end
  end
  return out
end

function M.intent(text, o)
  local list = M.parse(text, { limit = 1, owner = o and o.owner })
  return list[1]
end

local function exec(plan)
  if type(plan) ~= "table" then return end
  if plan.kit then return zwei.kit.run(plan.kit, plan.action, plan.params) end
  if plan.url then return zwei.open(plan.url) end
  if plan.open then return zwei.open(plan.open, plan.with and { with = plan.with } or nil) end
  if plan.command then return require("zwei.pkg").run(plan.command, plan.args) end
  if plan.query then return zwei.show(plan.query) end
  if plan.fn then return plan.fn(table.unpack(plan.args or {})) end
  for _, p in ipairs(plan) do
    exec(p)
  end
end
M.exec = exec

function M.run(m)
  if type(m) == "string" then m = M.intent(m) end
  if not m then return nil, "no intent" end
  if byid[m.id] and not enabled(byid[m.id]) then return nil, "This action is no longer available" end
  if m.spec.run then return m.spec.run(m.slots, m) end
  return exec(m.plan)
end

local armed = {}
local function sched() return zwei.store("nl") end

local function within(x, lo, hi) return type(x) == "number" and x >= lo and x <= hi and math.tointeger(x) ~= nil end

local function valid_recurrence(r)
  if r == nil then return true end
  if type(r) ~= "table" or not within(r.interval or 1, 1, 366) then return false end
  if r.anchor ~= nil and not within(r.anchor, 1, 253402300799) then return false end
  if r.freq == "interval" then return within(r.every, 60, 3.2e9) end
  if not FREQ[r.freq] or not within(r.hour, 0, 23) or not within(r.minute, 0, 59) then return false end
  if r.sun and r.sun ~= "rise" and r.sun ~= "set" then return false end
  if (r.freq == "month" or r.freq == "year") and not within(r.day, 1, 31) then return false end
  if r.freq == "year" and not within(r.month, 1, 12) then return false end
  if r.days then
    if type(r.days) ~= "table" or #r.days == 0 or #r.days > 7 then return false end
    for _, n in ipairs(r.days) do
      if not within(n, 1, 7) then return false end
    end
  end
  return true
end

local function entries()
  local saved = sched().later
  local out, seen = {}, {}
  if type(saved) ~= "table" then return out end
  for _, e in ipairs(saved) do
    if
      type(e) == "table"
      and type(e.id) == "string"
      and not seen[e.id]
      and type(e.intent) == "string"
      and type(e.text) == "string"
      and within(e.t, 1, 253402300799)
    then
      out[#out + 1], seen[e.id] = e, true
    end
  end
  return out, #out ~= #saved
end

function M._schedule_error(d, now)
  if type(d) ~= "table" or not within(d.t, (now or os.time()) + 60, 253402300799) then
    return "Choose a time at least one minute away"
  end
  if d.finish then return "Choose a single time" end
  if not valid_recurrence(d.recur) then return "Choose a repeat interval of at least one minute" end
end

local function next_time(e, now)
  local r = e.recur
  local ok, t = pcall(next_occurrence, r, math.max(now, e.t), r.anchor or e.t)
  if ok and t and t > now and t >= e.t + 60 and t <= 253402300799 then return t end
end

local function scheduled_match(e)
  local m = M.parse(e.text, { id = e.intent, limit = 1 })[1]
  if m and (m.owner ~= "nl" or m.spec.later) and (m.spec.run or m.plan) then return m end
end

local function targets(m)
  local apps = m.plan and m.plan.apps or (m.id == "nl.quit_all" and m.slots.keep)
  if not apps then return nil end
  local keys = {}
  for i, a in ipairs(apps) do
    keys[i] = a.path or a.id or a.name
  end
  return table.concat(keys, "\n")
end

function M._run_scheduled(e)
  local m = scheduled_match(e)
  if not m or e.targets and e.targets ~= targets(m) then error("This action is no longer available", 0) end
  m.scheduled = true
  local ok, why = M.run(m)
  if ok == false or (ok == nil and why ~= nil) then error(why or "The action could not run", 0) end
  return ok
end

local function arm(e)
  if zwei.headless or e.missed then return end
  if armed[e.id] then armed[e.id]:stop() end
  local due, timer = e.t
  timer = zwei.timer.at(due, function()
    if armed[e.id] ~= timer then return end
    armed[e.id] = nil
    local list, now = entries(), os.time()
    for i, x in ipairs(list) do
      if x.id == e.id and x.t == due then
        if now < due then return arm(x) end
        local stale = now - due >= 60
        local next_t = x.recur and valid_recurrence(x.recur) and next_time(x, now)
        local run = zwei.tbl.copy(x)
        if next_t then
          x.t = next_t
          arm(x)
        elseif stale or x.recur then
          x.missed = true
        else
          table.remove(list, i)
        end
        sched().later = list
        if stale or x.missed then
          zwei.notify { title = "Scheduled action skipped", body = run.text .. " · Review in Scheduled Actions" }
        else
          local ok, err = pcall(M._run_scheduled, run)
          if not ok then
            zwei.notify { title = "Scheduled action failed", body = run.text .. " · " .. tostring(err) }
          end
        end
        return
      end
    end
  end)
  armed[e.id] = timer
end

function M._later(text, when, intent, replace)
  if type(text) ~= "string" or not text:find("%S") then return nil, "Enter an action" end
  local d = type(when) == "table" and when or type(when) == "string" and M.date(when)
  local err = M._schedule_error(d)
  if err then return nil, err end
  local m = scheduled_match { text = text, intent = intent }
  if not m then return nil, "No matching action" end
  local list = entries()
  local r = d.recur and zwei.tbl.copy(d.recur, true)
  if r then r.anchor = r.anchor or d.t end
  local e = {
    id = zwei.str.uuid(),
    text = text,
    intent = m.id,
    t = d.t,
    when = type(when) == "string" and when or nil,
    recur = r,
    targets = targets(m),
    label = d.label or M.label(d),
  }
  if replace then
    local index
    for i, old in ipairs(list) do
      if old.id == replace and old.intent == intent and old.text == text then
        if old.targets and old.targets ~= e.targets then return nil, "The target app changed" end
        index = i
        break
      end
    end
    if not index then return nil, "This action is no longer scheduled" end
    e.id, list[index] = replace, e
  else
    list[#list + 1] = e
  end
  sched().later = list
  arm(e)
  return zwei.tbl.copy(e, true)
end

function M.later(text, when) return M._later(text, when) end

function M.scheduled()
  local out = zwei.tbl.copy(entries(), true)
  table.sort(out, function(a, b) return a.t < b.t or a.t == b.t and a.id < b.id end)
  return out
end

function M.reschedule(id, when)
  for _, e in ipairs(entries()) do
    if e.id == id then return M._later(e.text, when, e.intent, id) end
  end
  return nil, "This action is no longer scheduled"
end

function M.cancel(id)
  local list = entries()
  for i, x in ipairs(list) do
    if x.id == id then
      table.remove(list, i)
      if armed[id] then
        armed[id]:stop()
        armed[id] = nil
      end
      sched().later = list
      return true
    end
  end
  return false
end

function M.rearm()
  if zwei.headless then return end
  local list, changed = entries()
  local now, skipped = os.time(), 0
  for _, e in ipairs(list) do
    if not e.missed and (e.t <= now - 60 or not valid_recurrence(e.recur)) then
      local next_t = e.recur and valid_recurrence(e.recur) and next_time(e, now)
      if next_t then
        e.t = next_t
      else
        e.missed = true
      end
      skipped = skipped + 1
    end
    arm(e)
  end
  if changed or skipped > 0 then sched().later = list end
  if skipped > 0 then
    zwei.notify { title = "Scheduled actions skipped", body = skipped .. " missed · Review in Scheduled Actions" }
  end
end

local CONCEPTS <const> = [[
shutdown: shut down|shutdown|power off|power down|turn off computer|turn off the computer|turn off mac|switch off|turn off the mac
restart: restart|reboot|relaunch computer|reset computer
sleep: sleep|nap|suspend|hibernate|rest
lock: lock|lock screen|lock computer|lock mac
logout: log out|logout|sign out|log off
dark: dark|dark mode|night mode|dark theme|darken|black theme|darker
light: light mode|light theme|bright mode
appearance: appearance|theme
wifi: wifi|wi-fi|wireless|internet|wlan
bluetooth: bluetooth|bt
battery: battery|charge|charging|juice|power level|battery level|battery life
awake: awake|caffeinate|caffeine|stay up|no sleep|keep awake|prevent sleep|insomnia|stay on|wake
trash: trash|bin|garbage|rubbish|recycle bin|wastebasket
empty: empty|purge|clean out
volume: volume|sound|loudness|louder|quieter|softer|audio
mute: mute|silence|silent|hush|shush
next: next|skip|forward
previous: previous|prev|go back|rewind
music: music|song|track|tune|playing|now playing|spotify
clipboard: clipboard|copied|clip|pasteboard|copy history|clipboard history|paste history
password: password|passphrase|passcode
generate: generate|random|create new|make new
files: files|file|documents|docs
search: search|find|look up|lookup|locate
window: window|windows
maximize: maximize|maximise|fullscreen|full screen|bigger|enlarge|fill screen|zoom window
half: half|side|split
screenshot: screenshot|screen shot|screen capture|capture screen|snapshot
info: info|information|about|specs|specifications|system information
hidden: hidden|invisible|dotfiles|dot files
timer: timer|countdown|alarm|stopwatch
focus: focus|pomodoro|concentrate|deep work|pomo
emoji: emoji|emoticon|smiley
color: color|colour|color picker|eyedropper
calendar: calendar|event|events|agenda|meetings|schedule
task: reminder|reminders|todo|todos|to do|task|tasks
quit: quit|close app|exit|kill|terminate|force quit
settings: settings|preferences|prefs|options|config|configuration
eject: eject|unmount|disks|drives|external drive
define: define|dictionary|meaning|definition
translate: translate|translation
weather: weather|forecast
uuid: uuid|guid|unique id
display: display|monitor|screen
network: network|ip address|ip|connection
storage: storage|disk space|free space|space left
uppercase: uppercase|upper case|capitals|caps|capitalize
lowercase: lowercase|lower case
count: count|word count|how many words|character count
]]

local STOP <const> = {}
for w in
  ([[the a an my me to of is are what whats how much many make please i it its this that on off turn set can you
  want would like do does get go for with in at be some up down now just mode toggle show open start stop run use new
  let all and or our your give tell from]]):gmatch("%S+")
do
  STOP[w] = true
end

local phrases, maxlen = {}, 1
for line in CONCEPTS:gmatch("[^\n]+") do
  local id, rest = line:match("^(%w+):%s*(.+)$")
  if id then
    for p in rest:gmatch("[^|]+") do
      local ws = {}
      for w in low(p):gmatch("%S+") do
        ws[#ws + 1] = stem(w)
      end
      phrases[table.concat(ws, " ")] = id
      maxlen = math.max(maxlen, #ws)
    end
  end
end

function M.units(text)
  local _, w, st = tokens(type(text) == "table" and table.concat(text, " ") or text)
  local out, i, n = {}, 1, #w
  while i <= n do
    local hit
    for k = math.min(n, i + maxlen - 1), i, -1 do
      local c = phrases[table.concat(st, " ", i, k)]
      if c then
        hit = { c, k }
        break
      end
    end
    if hit then
      out["@" .. hit[1]] = true
      i = hit[2] + 1
    else
      if not STOP[w[i]] and #w[i] > 1 then out[st[i]] = true end
      i = i + 1
    end
  end
  return out
end

local corpora = {}

local function corpus(items)
  local list, postings, by_id = {}, {}, {}
  for i, c in ipairs(items) do
    local is_doc = type(c) == "table"
    local text = is_doc and c.text or tostring(c)
    local d = { id = is_doc and c.id or i, text = text }
    local count = 0
    for k in pairs(M.units(text)) do
      local docs = postings[k]
      if not docs then
        docs = {}
        postings[k] = docs
      end
      docs[#docs + 1] = d
      count = count + 1
    end
    d.scale = 0.9 + 0.1 / math.max(1, count - 1)
    list[i], by_id[tostring(d.id)] = d, d
  end
  return { list = list, postings = postings, n = #list, by_id = by_id }
end

local function wire(c)
  local out = {}
  for i, d in ipairs(c.list) do
    out[i] = { id = tostring(d.id), text = d.text }
  end
  return out
end

function M._embed(name)
  local c = corpora[name]
  if c and not c.deep and not zwei.headless then
    N.host_async("nl.index", { name = name, items = wire(c), cache = N.paths.data .. "/nl-embed.bin" }, function() end)
    c.deep = true
  end
end

function M._index(name, items, deep)
  local c = corpus(items)
  corpora[name] = c
  if deep then M._embed(name) end
  return c.n
end

function M.index(name, items) return M._index(name, items, true) end

local function lexical(text, corpus)
  local out, hits, total = {}, {}, 0
  for k in pairs(M.units(text)) do
    local docs = corpus.postings[k]
    local w = math.log(1 + corpus.n / (docs and #docs or 1))
    total = total + w
    if docs then
      for _, d in ipairs(docs) do
        hits[d] = (hits[d] or 0) + w
      end
    end
  end
  for d, hit in pairs(hits) do
    local score = hit / total
    out[#out + 1] = { id = d.id, score = score * d.scale, text = d.text, lex = score }
  end
  table.sort(out, function(a, b) return a.score > b.score or a.score == b.score and tostring(a.id) < tostring(b.id) end)
  return out
end

function M._lexical(text, name) return lexical(text, corpora[name]) end

function M.similar(text, candidates, o)
  o = o or {}
  local k = math.max(0, math.min(1000, math.floor(tonumber(o.k) or 8)))
  if k < 1 then return {} end
  local named = type(candidates) == "string"
  local c = named and corpora[candidates] or type(candidates) == "table" and corpus(candidates)
  if not c then return {} end
  local hits = o._lexical or lexical(text, c)
  if o.deep and not zwei.headless and task.current() then
    local deep = task.call(
      function(done)
        N.host_async("nl.similar", {
          text = text,
          name = named and c.deep and candidates or nil,
          interactive = o._lexical ~= nil,
          candidates = not (named and c.deep) and wire(c) or nil,
          k = k,
        }, done)
      end
    )
    if type(deep) == "table" then
      local by = {}
      for _, h in ipairs(hits) do
        by[tostring(h.id)] = h
      end
      for _, d in ipairs(deep) do
        local h = by[d.id]
        local emb = d.score or 0
        if h then
          h.emb = emb
          h.score = math.max(h.score, 0.6 * h.score + 0.5 * emb)
        else
          local doc = c.by_id[d.id]
          if doc then hits[#hits + 1] = { id = doc.id, score = emb * 0.85, emb = emb, text = doc.text } end
        end
      end
      table.sort(
        hits,
        function(a, b) return a.score > b.score or a.score == b.score and tostring(a.id) < tostring(b.id) end
      )
    end
  end
  for i = #hits, k + 1, -1 do
    hits[i] = nil
  end
  return hits
end

function M.lemma(text)
  if not zwei.headless then
    local r = N.host("nl.lemma", { text = text })
    if type(r) == "table" then return r end
  end
  local out = {}
  for _, w in ipairs(select(2, tokens(text))) do
    out[#out + 1] = stem(w)
  end
  return out
end

function M.lang(text)
  if zwei.headless then return nil end
  return N.host("nl.lang", { text = text })
end

function M.spell(text, cb)
  if zwei.headless then return cb and cb(nil) or nil end
  return task.call(function(done) N.host_async("nl.spell", { text = text }, done) end, cb)
end

return M
