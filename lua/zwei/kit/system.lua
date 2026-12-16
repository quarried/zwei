local u = require("zwei.kit").util

local STATE <const> = { "toggle", "on", "off" }

local function change(fn)
  return function(p)
    local on = p.state == "on"
    if p.state == "toggle" then
      local current, err = fn()
      if current == nil then error(err, 0) end
      if type(current) == "table" then current = current.on end
      on = not current
    end
    local value, err = fn(on)
    if value == nil then error(err, 0) end
    return value
  end
end

local function bytes(n)
  local units, i = { "B", "KB", "MB", "GB", "TB" }, 1
  while n >= 1000 and i < #units do
    n, i = n / 1000, i + 1
  end
  return string.format(i > 3 and "%.1f %s" or "%.0f %s", n, units[i])
end

return {
  name = "system",
  title = "System",
  group = "Apple",
  icon = "symbol:macbook",
  summary = "Appearance, radios, Focus, Night Shift, power and machine info",
  actions = {
    {
      "dark",
      "Dark Mode",
      params = { { "state", "enum", choices = STATE, default = "toggle" } },
      returns = "true when dark mode is on",
      run = change(zwei.sys.dark),
    },
    {
      "wifi",
      "Wi-Fi",
      params = { { "state", "enum", choices = STATE, default = "toggle" } },
      returns = "{on, ssid, device}",
      run = change(zwei.sys.wifi),
    },
    {
      "bluetooth",
      "Bluetooth",
      needs = "cli:blueutil",
      params = { { "state", "enum", choices = STATE, default = "toggle" } },
      returns = "true when Bluetooth is on",
      run = change(zwei.sys.bluetooth),
    },
    {
      "nightshift",
      "Night Shift",
      needs = "cli:nightlight",
      params = { { "state", "enum", choices = STATE, default = "toggle" } },
      run = function(p) u.sh { "nightlight", p.state } end,
    },
    {
      "focus",
      "Focus",
      summary = "Runs a Shortcut that receives on, off or toggle (Set Focus action)",
      params = {
        { "state", "enum", choices = STATE, default = "toggle" },
        { "shortcut", "string", default = "Zwei Focus", hint = "name of your Focus shortcut" },
      },
      run = function(p)
        local out, err = zwei.auto.shortcut(p.shortcut, p.state)
        if not out then error("Focus needs a Shortcut named “" .. p.shortcut .. "”: " .. tostring(err), 0) end
        return out
      end,
    },
    {
      "volume",
      "Volume",
      params = { { "level", "number", hint = "0–100" } },
      returns = "output volume, 0–100",
      run = function(p)
        if p.level < 0 or p.level > 100 then error("Choose a volume from 0 to 100", 0) end
        local level, err = zwei.audio.volume(p.level / 100)
        if not level then error(err, 0) end
        return level * 100
      end,
    },
    {
      "mute",
      "Mute Sound",
      params = { { "state", "enum", choices = STATE, default = "toggle" } },
      returns = "true when output is muted",
      run = change(zwei.audio.mute),
    },
    { "displaysleep", "Sleep Displays", run = function() zwei.sys.displaysleep() end },
    { "lock", "Lock Screen", run = function() zwei.sys.lock() end },
    { "sleep", "Sleep", run = function() zwei.sys.sleep() end },
    { "screensaver", "Start Screen Saver", run = function() zwei.sys.screensaver() end },
    {
      "battery",
      "Battery",
      returns = "{percent, charging, plugged, minutes} or nil",
      run = function() return zwei.sys.battery() end,
    },
    {
      "network",
      "Network",
      returns = "{interface, ip, gateway, ssid}",
      run = function()
        local route = zwei.sh { "route", "-n", "get", "default" } or ""
        local iface = route:match("interface:%s*(%S+)")
        local out = { interface = iface, gateway = route:match("gateway:%s*(%S+)") }
        if iface then out.ip = zwei.sh { "ipconfig", "getifaddr", iface } end
        local w = zwei.sys.wifi()
        out.ssid = w and w.ssid or nil
        return out
      end,
    },
    {
      "storage",
      "Storage",
      returns = "{total, used, free, percent, text}",
      run = function()
        local line = u.lines(u.sh { "df", "-k", "/System/Volumes/Data" })[2] or ""
        local total, used, free = line:match("^%S+%s+(%d+)%s+(%d+)%s+(%d+)")
        if not total then error("can't read disk usage", 0) end
        total, used, free = tonumber(total) * 1024, tonumber(used) * 1024, tonumber(free) * 1024
        return {
          total = total,
          used = used,
          free = free,
          percent = math.floor((total - free) / total * 100 + 0.5),
          text = bytes(free) .. " free of " .. bytes(total),
        }
      end,
    },
    {
      "info",
      "About This Mac",
      returns = "{os, build, model, chip, memory, host, user}",
      run = function() return zwei.sys.info() end,
    },
  },
}
