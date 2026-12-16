local u = require("zwei.kit").util
local ID <const> = "com.apple.weather"
local PARAMS <const> = {
  { "place", "string", opt = true, hint = "City or blank for approximate IP location" },
  { "units", "enum", choices = { "metric", "us" }, default = "metric" },
}

local function first(list) return type(list) == "table" and type(list[1]) == "table" and list[1] or nil end

local function label(list)
  local item = first(list)
  return item and type(item.value) == "string" and item.value or nil
end

local function fetch(p)
  local data, err = zwei.store.cache("weather:" .. (p.place or ""), 600, function()
    local r, why = zwei.http.get("https://wttr.in/" .. zwei.url.encode(p.place or "") .. "?format=j1", { timeout = 10 })
    if not r or not r.ok then
      return nil, "Weather unavailable · " .. tostring(why or (r and r.status) or "No reply")
    end
    local v = r:json()
    if type(v) ~= "table" or not first(v.current_condition) then return nil, "Check the city and try again" end
    return v
  end, { mem = true })
  if not data then error(err, 0) end
  local area = first(data.nearest_area)
  return data, area and label(area.areaName) or p.place, p.units == "us"
end

return {
  name = "weather",
  title = "Weather",
  app = ID,
  summary = "Current conditions and a short forecast from wttr.in",
  actions = {
    { "open", "Open Weather", run = function() u.open(ID) end },
    {
      "now",
      "Current Weather",
      params = PARAMS,
      summary = "From wttr.in",
      returns = "{place, temp, feels, desc, humidity, wind, unit}",
      run = function(p)
        local data, area, us = fetch(p)
        local c = data.current_condition[1]
        local temp = tonumber(us and c.temp_F or c.temp_C)
        if not temp then error("Weather service returned no temperature", 0) end
        return {
          place = area,
          temp = temp,
          unit = us and "F" or "C",
          desc = label(c.weatherDesc) or "",
          humidity = tonumber(c.humidity),
          feels = tonumber(us and c.FeelsLikeF or c.FeelsLikeC),
          wind = tonumber(us and c.windspeedMiles or c.windspeedKmph),
        }
      end,
    },
  },
  sources = {
    {
      "forecast",
      "Forecast",
      params = PARAMS,
      summary = "From wttr.in",
      returns = "{date, place, high, low, desc, unit}",
      ttl = 600,
      run = function(p)
        local data, area, us = fetch(p)
        if not first(data.weather) then error("Weather service returned no forecast", 0) end
        local out = {}
        for _, d in ipairs(data.weather) do
          if type(d) == "table" and type(d.date) == "string" then
            local mid = type(d.hourly) == "table" and (d.hourly[5] or first(d.hourly))
            out[#out + 1] = {
              date = d.date,
              place = area,
              unit = us and "F" or "C",
              high = tonumber(us and d.maxtempF or d.maxtempC),
              low = tonumber(us and d.mintempF or d.mintempC),
              desc = type(mid) == "table" and label(mid.weatherDesc) or "",
            }
          end
        end
        return out
      end,
      item = function(d)
        local temp = string.format("%s° / %s°%s", d.high or "?", d.low or "?", d.unit)
        local text = zwei.str.join(" · ", d.place, d.date, temp, d.desc)
        return {
          title = d.date .. "  " .. temp,
          subtitle = zwei.str.join(" · ", d.place, d.desc),
          text = text,
          icon = "symbol:cloud.sun",
          action = "Copy Forecast",
          run = function() zwei.clip.copy(text) end,
          actions = { { "Open Weather", icon = "bundle:" .. ID, run = function() u.open(ID) end } },
        }
      end,
    },
  },
}
