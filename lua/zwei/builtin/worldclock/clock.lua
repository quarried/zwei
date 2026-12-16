local W <const> = zwei.time.zone
local nl <const> = zwei.nl
local ICON <const> = "symbol:globe"
local HERE <const> = { here = true, ["local"] = true, ["my time"] = true, ["local time"] = true }
local M = {}

local function ahead(off)
  if off == 0 then return "Same time as here" end
  return W._diff(off) .. (off > 0 and " ahead" or " behind")
end

local function clock(id, place, t)
  local z = id and W.at(id, t) or nil
  if id and not z then return end
  z = z or { time = nl.clock(t), abbr = os.date("%Z", t), offset = 0, t = t }
  z.city = id and W._label(place, id) or "here"
  local off = W.here(t) + z.offset
  z.date = os.date("!%Y-%m-%d", t + off)
  local prefix = z.abbr:match("^%a+$") and z.abbr ~= "UTC" and z.abbr .. " " or ""
  z.zone = prefix
    .. string.format("UTC%s%02d:%02d", off < 0 and "-" or "+", math.abs(off) // 3600, math.abs(off) // 60 % 60)
  z.full = z.date .. " " .. z.time .. " " .. z.city .. " (" .. z.zone .. ")"
  return z
end

local function label(z) return z.time .. (z.id and " in " or " ") .. z.city end

local function actions(z, from)
  local out = {
    {
      "Copy with Date and Zone",
      key = "cmd+c",
      icon = "symbol:doc.on.doc",
      run = function() zwei.clip.copy(z.full) end,
    },
    {
      "Paste with Date and Zone",
      key = "cmd+enter",
      icon = "symbol:doc.on.clipboard",
      run = function() zwei.clip.copy(z.full, { paste = true }) end,
    },
  }
  local pin = z.id and z or from
  if pin and pin.id and zwei.pkg.enabled("worldclock") and not zwei.tbl.index(zwei.opt.worldclock.zones, pin.id) then
    out[#out + 1] = {
      "Pin " .. W.city(pin.id) .. " to World Clock",
      icon = "symbol:pin",
      run = function()
        if zwei.option.toggle("worldclock.zones", pin.id, true) then
          zwei.toast("Added " .. W.city(pin.id), { icon = ICON })
        end
      end,
    }
  end
  for _, a in ipairs(require("zwei.builtin.agenda.day").actions({ t = z.t, time = true, allday = false }, true)) do
    out[#out + 1] = a
  end
  return out
end

local function result(S, at, src, dst)
  local z = clock(dst, S.place2 or S.place, at)
  if not z then return end
  local r = { z = z, title = label(z), subtitle = z.date .. " · " .. ahead(z.offset) .. " · " .. z.zone }
  if S.t then
    local from = clock(src, S.place, at)
    if not from then return end
    r.from, r.subtitle = from, from.full .. " → " .. z.zone
    if from.date ~= z.date then r.title = r.title .. (z.date > from.date and " · next day" or " · previous day") end
  elseif S.diff then
    local from = S.place2 and clock(src, S.place, at)
    local diff = ahead(z.offset - (from and from.offset or 0))
    if from then
      diff = diff == "Same time as here" and "Same time" or diff
      r.title, r.subtitle = z.city .. " · " .. diff, from.full .. " → " .. z.full
    else
      r.title, r.subtitle = diff .. " · " .. z.city, z.full
    end
    r.copy = diff
  end
  return r
end

local function row(r)
  local z = r.z
  return {
    title = r.title,
    subtitle = r.subtitle,
    icon = ICON,
    action = "Copy",
    run = function() zwei.clip.copy(r.copy or z.time) end,
    actions = actions(z, r.from),
  }
end

local function choose(title, ids, make)
  return {
    title = title,
    subtitle = "Choose a time zone",
    open = function()
      local rows = {}
      for _, id in ipairs(ids) do
        local r = make(id)
        if r then
          local item = r.open and { title = r.title, subtitle = r.subtitle, icon = ICON, run = r.open } or row(r)
          item.id, item.badge = id, W.city(id)
          rows[#rows + 1] = item
        end
      end
      zwei.push { title = title, items = rows, icon = ICON }
      return false
    end,
  }
end

local function resolve(S, src, dst, now)
  if not S.t then return result(S, now + (S.delay or 0), src, dst) end
  local offset = src and W.offset(src, now) or not src and W.here(now)
  if not offset then return end
  local here = os.date("!*t", now + offset)
  here.isdst = nil
  local d = nl.date(S.t, { now = os.time(here), native = false, civil = true })
  if not d or not d.time or not d.civil or d.finish then return end
  local times, gap = W._resolve(src, d.t)
  if #times == 1 then return result(S, times[1], src, dst) end
  if not gap and #times == 0 then return end
  local name = src and W._label(S.place, src) or "Local time"
  local title = name .. (gap and " skips this time" or " has two matching times")
  local sub = gap and ("Next valid time · " .. label(clock(src, S.place, gap))) or "Choose the UTC offset"
  return {
    title = title,
    subtitle = sub,
    open = function()
      local rows = {}
      for _, t in ipairs(gap and { gap } or times) do
        local r = result(S, t, src, dst)
        if r then
          local it = row(r)
          it.id, it.badge = tostring(t), r.from.abbr
          rows[#rows + 1] = it
        end
      end
      zwei.push { title = title, items = rows, icon = ICON }
      return false
    end,
  }
end

local function zones(place, loose)
  if not place or HERE[place:lower()] then return { false } end
  return W.find(place, loose)
end

local function check(S, m)
  local now = os.time()
  if S.t and S.place2 then
    local i, date = S.place2:lower():match("()%s+on%s+(.+)$")
    if i then
      S.place2, S.t = S.place2:sub(1, i - 1), date .. " " .. S.t
    end
  elseif not S.t then
    local i, sign, span = S.place:match("()%s+([+-])%s*(.+)$")
    if i then
      local seconds = zwei.time.parse(span, { min = 1, max = 3e9 })
      if not seconds or seconds % 1 ~= 0 then return false end
      S.place, S.delay = S.place:sub(1, i - 1), sign == "-" and -seconds or seconds
    end
    S.diff = m.text:lower():find("time diff", 1, true) ~= nil
  end
  local from = (S.t or S.place2) and zones(S.place, true) or { false }
  local to = zones(S.place2 or (S.t and "here" or S.place), m.spec.id ~= "clock_short")
  if #from == 0 or #to == 0 then return false end
  local function source(id)
    local function dest(dst) return resolve(S, id, dst, now) end
    if #to > 1 then return choose("Choose destination · " .. (S.place2 or S.place), to, dest) end
    return dest(to[1])
  end
  S.answer = #from > 1 and choose("Choose source · " .. S.place, from, source) or source(from[1])
  return S.answer ~= nil
end

nl.slot("walltime", function(l)
  if not l:find("%d") and not l:find("noon") and not l:find("midnight") then return end
  local d = nl.date(l, { native = false, civil = true })
  if d and d.time and d.civil and not d.finish then return l end
end, { max = 8 })

function M.intent(spec)
  spec.badge, spec.icon, spec.check = "World Clock", ICON, check
  spec.title = function(S) return S.answer.title end
  spec.subtitle = function(S) return S.answer.subtitle end
  spec.act = function(S)
    local r = S.answer
    if r.z then return { copy = r.copy or r.z.time, t = r.z.t, zone = r.z.id } end
    return { choose = r.title }
  end
  spec.run = function(S, m)
    if S.answer.open then return S.answer.open() end
    zwei.clip.copy(m.plan.copy)
  end
  spec.actions = function(S)
    local r = S.answer
    if r.z then return actions(r.z, r.from) end
  end
  return spec
end

return M
