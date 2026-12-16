local Z <const> = zwei.time.zone
local ICON <const> = "symbol:globe"
local VIEW <const> = "worldclock.world_clock"

local B = {}
local countries

local function opt() return zwei.opt.worldclock end

local function offset(z)
  if z.offset == 0 then return "Same time" end
  local s = (z.offset > 0 and "+" or "−") .. Z._diff(z.offset)
  if z.day ~= 0 then s = s .. (z.day > 0 and " · Tomorrow" or " · Yesterday") end
  return s
end

local function sky(z) return (z.hour >= 7 and z.hour < 19) and "symbol:sun.max" or "symbol:moon.stars" end

local function now(ids)
  local z = zwei.bar.zones(ids)
  if #z > 0 then return z end
  local out = {}
  for _, id in ipairs(ids) do
    out[#out + 1] = Z.at(id)
  end
  return out
end

local function zones() return zwei.tbl.copy(opt().zones) end

local function save(list)
  zwei.option.set("worldclock.zones", list)
  zwei.refresh()
end

local function add(id)
  local had = zwei.tbl.index(opt().zones, id)
  if zwei.option.toggle("worldclock.zones", id, true) and not had then
    zwei.toast("Added " .. Z.city(id), { icon = ICON })
  end
  zwei.refresh()
end

local function remove(id)
  zwei.option.toggle("worldclock.zones", id, false)
  zwei.refresh()
end

local function first(id)
  local list = zones()
  for i = #list, 1, -1 do
    if list[i] == id then table.remove(list, i) end
  end
  table.insert(list, 1, id)
  save(list)
end

local function copy(z) zwei.clip.copy(z.city .. " " .. z.time, { icon = ICON }) end

local function saved(z, i)
  return {
    title = z.city,
    subtitle = z.time .. " · " .. offset(z) .. (z.abbr ~= "" and (" · " .. z.abbr) or ""),
    icon = sky(z),
    id = "worldclock:" .. z.id,
    section = "Your Clocks",
    action = "Copy Time",
    run = function() copy(z) end,
    actions = {
      {
        "Show in Menu Bar Title",
        key = "cmd+t",
        icon = "symbol:menubar.rectangle",
        disabled = i == 1 and "Already first",
        keep_open = true,
        run = function() first(z.id) end,
      },
      { "Remove", key = "cmd+backspace", icon = "symbol:trash", keep_open = true, run = function() remove(z.id) end },
    },
  }
end

local function found(z, country)
  return {
    title = z.city,
    subtitle = z.time .. " · " .. offset(z) .. " · " .. country,
    icon = sky(z),
    id = "worldclock+" .. z.id,
    section = "Add a Clock",
    action = "Add",
    keep_open = true,
    run = function()
      add(z.id)
      return false
    end,
    actions = { { "Copy Time", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() copy(z) end } },
  }
end

local function query(text)
  local ids, mine = zones(), {}
  for _, id in ipairs(ids) do
    mine[id] = true
  end
  local out, pinned = {}, {}
  for i, z in ipairs(now(ids)) do
    local it = saved(z, i)
    out[#out + 1], pinned[z.id] = it, it
  end
  if text == "" then return out end
  out = zwei.str.rank(text, out)
  if not countries then
    countries = {}
    for _, z in ipairs(Z.all()) do
      countries[z.id] = z.country
    end
  end
  local country = countries
  local hits = Z.find(text, true)
  if #hits == 0 then
    for _, it in ipairs(zwei.str.rank(text, Z.all(), "city", 12)) do
      hits[#hits + 1] = it.id
    end
  end
  for _, id in ipairs(hits) do
    local it = pinned[id]
    if it and not zwei.tbl.index(out, it) then out[#out + 1] = it end
    local z = not mine[id] and Z.at(id)
    if z then
      local label = Z._label(text, id)
      local suffix = label == z.city and "" or label .. " · "
      out[#out + 1] = found(z, suffix .. (country[id] or z.abbr))
    end
    if #out >= 20 then break end
  end
  return out
end

local function open()
  zwei.show()
  zwei.pkg.open(VIEW)
end

local function view()
  local timer, source
  local function refresh()
    timer = nil
    if source then zwei.refresh(source) end
  end
  return {
    title = "World Clock",
    icon = ICON,
    placeholder = "Search clocks or add a city",
    empty = { icon = "globe", title = "No Clocks", subtitle = "Type a city or country to add a clock." },
    query = function(text, ctx)
      source = ctx.source
      timer = timer or zwei.timer.at((os.time() // 60 + 1) * 60, refresh)
      return query(text)
    end,
    close = function()
      source = nil
      if timer then timer:stop() end
    end,
  }
end

local M = {
  name = "worldclock",
  title = "World Clock",
  icon = ICON,
  order = 63,
  summary = "Clocks for other cities in the menu bar and the launcher",
  options = {
    { "zones", { "America/New_York", "Europe/London", "Asia/Tokyo" }, type = "list", title = "Time Zones" },
    { "title", "first", choices = { "first", "all", "icon" }, title = "Menu Bar Shows" },
  },
  commands = {
    {
      "World Clock",
      icon = ICON,
      keywords = { "time zone", "timezone", "clock", "city", "time in" },
      view = view,
    },
  },
  bar = {
    id = "worldclock",
    order = 40,
    default = false,
    every = 60,
    state = function()
      B = now(opt().zones)
      local top = B[1]
      if not top then return { icon = ICON, tooltip = "World Clock" } end
      local mode, parts = opt().title, {}
      if mode == "icon" then return { icon = ICON, tooltip = top.city .. " " .. top.time } end
      for i, z in ipairs(B) do
        if mode == "all" or i == 1 then parts[#parts + 1] = z.abbr .. " " .. z.time end
      end
      return { title = table.concat(parts, "  "), icon = "", tooltip = top.city }
    end,
    menu = function()
      local out = { { header = "World Clock" } }
      for _, z in ipairs(B) do
        out[#out + 1] = {
          z.city .. "  " .. z.time,
          icon = sky(z),
          detail = offset(z) .. " · " .. z.abbr,
          run = function() copy(z) end,
        }
      end
      if #B == 0 then out[#out + 1] = { "No clocks yet", disabled = true } end
      out[#out + 1] = "-"
      out[#out + 1] = { "Edit Clocks…", icon = "symbol:gearshape", run = open }
      return out
    end,
  },
}

return M
