local B = {}

local function hm(min) return zwei.time.fmt(min * 60, "hm") end

local function symbol(b)
  if b.charging or b.plugged then return "symbol:battery.100percent.bolt" end
  local step = b.percent >= 88 and 100
    or b.percent >= 63 and 75
    or b.percent >= 38 and 50
    or b.percent >= 13 and 25
    or 0
  return "symbol:battery." .. step .. "percent"
end

local function remaining(b)
  if b.charged then return "Fully charged" end
  if b.charging then return b.full and ("Full in " .. hm(b.full)) or "Charging" end
  if b.plugged then return "Not charging" end
  return b.empty and (hm(b.empty) .. " remaining") or "Calculating…"
end

return {
  option = {
    "title",
    "time",
    key = "battery.title",
    choices = { "time", "percent", "none" },
    title = "Show",
    group = "Battery",
  },
  unit = {
    "temperature",
    "°C",
    key = "battery.temperature",
    choices = { "°C", "°F" },
    title = "Temperature",
    group = "Battery",
  },
  bar = {
    id = "battery",
    order = 30,
    default = false,
    on = { "power.change" },
    every = 60,
    state = function()
      B = zwei.bar.battery()
      if not B then return { hidden = true } end
      local show = zwei.opt.battery.title
      local t = show == "percent" and (B.percent .. "%") or nil
      if show == "time" then
        t = (B.charging and B.full and hm(B.full)) or (not B.plugged and B.empty and hm(B.empty)) or (B.percent .. "%")
      end
      return { icon = symbol(B), title = t, tooltip = B.percent .. "% · " .. remaining(B) }
    end,
    menu = function()
      if not B then return { { header = "No Battery" } } end
      local out = {
        { header = "Battery · " .. B.percent .. "%" },
        { remaining(B), icon = "symbol:clock", detail = B.plugged and "Power Adapter" or "Battery" },
      }
      if B.health then
        out[#out + 1] = {
          "Health",
          icon = "symbol:heart",
          detail = math.floor(B.health * 100 + 0.5) .. "% of design capacity",
          badge = B.condition and B.condition ~= "" and B.condition or nil,
        }
      end
      if B.cycles then
        out[#out + 1] = { "Cycle Count", icon = "symbol:arrow.triangle.2.circlepath", detail = tostring(B.cycles) }
      end
      if B.temp then
        local unit = zwei.opt.battery.temperature
        local temp = unit == "°F" and B.temp * 1.8 + 32 or B.temp
        out[#out + 1] =
          { "Temperature", icon = "symbol:thermometer.medium", detail = string.format("%.1f %s", temp, unit) }
      end
      out[#out + 1] = "-"
      out[#out + 1] = {
        "Battery Settings…",
        run = function() zwei.open("x-apple.systempreferences:com.apple.Battery-Settings.extension") end,
      }
      return out
    end,
  },
}
