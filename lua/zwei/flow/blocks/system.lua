local expand <const> = require("zwei.flow.expression").expand
local values <const> = require "zwei.flow.values"

return function(register)
  local function toggle(mode, fn)
    local function request(on)
      local v, err = fn(on)
      if v == nil then error(err or "Could not read the system setting", 0) end
      return v
    end
    if mode == "on" or mode == "off" then return request(mode == "on") end
    if mode == "status" then return request() end
    if mode ~= "toggle" then error("Choose on, off, toggle or status", 0) end
    local current = request()
    if type(current) == "table" then current = current.on end
    if type(current) ~= "boolean" then error("Could not read the system setting", 0) end
    return request(not current)
  end

  local ONOFF <const> = { "toggle", "on", "off", "status" }

  register("shell", {
    title = "Shell",
    icon = "terminal",
    group = "System",
    keywords = "bash zsh command line terminal script",
    summary = "Runs a shell command; {input|sh} quotes safely",
    fields = { { "command", "echo {input|sh}", type = "text" }, { "each", false, key = "each" } },
    run = function(input, cfg, ctx)
      local function run1(v) return assert(zwei.sh({ "/bin/sh", "-c", expand(cfg[1], v, ctx, cfg) })) end
      if cfg.each and type(input) == "table" then
        local out = {}
        for i, v in ipairs(input) do
          out[i] = run1(v)
        end
        return out
      end
      return run1(input)
    end,
  })
  register("volume", {
    title = "Volume",
    icon = "speaker.wave.2",
    group = "System",
    keywords = "sound level loud audio output",
    summary = "Sets the output volume (0–100); outputs the level",
    fields = { { "level", 50, type = "number" } },
    presets = { { title = "Get Volume", icon = "speaker.wave.1", args = {} } },
    run = function(_, cfg, ctx)
      local v = cfg[1] ~= nil and tonumber(ctx.value(cfg[1])) or nil
      if cfg[1] ~= nil and not (v and v >= 0 and v <= 100) then error("Enter a volume from 0 to 100", 0) end
      local now, err = zwei.audio.volume(v and v / 100 or nil)
      if now == nil then error(err or "Could not read the volume", 0) end
      return math.floor(now * 100 + 0.5)
    end,
  })
  register("mute", {
    title = "Mute",
    icon = "speaker.slash",
    group = "System",
    keywords = "silence sound audio",
    summary = "Mutes, unmutes or toggles; outputs whether muted",
    fields = { { "mode", "toggle", choices = ONOFF } },
    run = function(_, cfg, ctx) return toggle(ctx.value(cfg[1] or "toggle"), zwei.audio.mute) end,
  })
  register("dark", {
    title = "Dark Mode",
    icon = "circle.lefthalf.filled",
    group = "System",
    keywords = "appearance light theme night",
    summary = "Turns Dark Mode on, off or toggles it; outputs whether it's on",
    fields = { { "mode", "toggle", choices = ONOFF } },
    run = function(_, cfg, ctx) return toggle(ctx.value(cfg[1] or "toggle"), zwei.sys.dark) end,
  })
  register("dnd", {
    title = "Focus",
    icon = "moon",
    group = "System",
    keywords = "do not disturb dnd focus mode quiet",
    summary = "Turns a Focus on or off through a Shortcut that takes on/off",
    needs = "shortcut:Set Focus",
    fields = {
      { "on", true },
      { "shortcut", "Set Focus", key = "shortcut", suggest = "shortcuts" },
      { "managed", false, key = "managed", hint = "Only turn off a Focus this workflow enabled" },
    },
    run = values.pass(function(_, cfg, ctx)
      if cfg.managed then return require("zwei.flow.focus")(ctx.flow, cfg[1] ~= false, cfg.shortcut) end
      local _, err = zwei.sys.focus(cfg[1] ~= false, cfg.shortcut)
      if err then error(err, 0) end
    end),
  })
  register("brightness", {
    title = "Brightness",
    icon = "sun.max",
    group = "System",
    keywords = "display screen dim bright",
    summary = "Steps brightness up or down, or sets 0–100",
    fields = { { "to", "up", hint = "up, down or 0–100" } },
    run = values.pass(function(_, cfg, ctx)
      local to = ctx.value(cfg[1] or "up")
      if to ~= "up" and to ~= "down" then
        local n = tonumber(to)
        if not (n and n >= 0 and n <= 100) then error("Choose up, down or a brightness from 0 to 100", 0) end
        to = n / 100
      end
      local _, err = zwei.sys.brightness(to)
      if err then error(err, 0) end
    end),
  })
  register("power", {
    title = "Sleep & Lock",
    icon = "lock.display",
    group = "System",
    keywords = "sleep lock screen saver display off",
    summary = "Locks the screen, sleeps the Mac or the display, or starts the screen saver",
    fields = { { "action", "lock", choices = { "lock", "sleep", "display", "screensaver" } } },
    run = values.pass(function(_, cfg, ctx)
      local a = ctx.value(cfg[1] or "lock")
      local fn = ({
        lock = zwei.sys.lock,
        sleep = zwei.sys.sleep,
        display = zwei.sys.displaysleep,
        screensaver = zwei.sys.screensaver,
      })[a]
      if not fn then error("Choose a power action", 0) end
      local result, err = fn()
      if type(result) == "table" and result.ok == false then err = result.stderr or "Power action failed" end
      if err then error(err, 0) end
    end),
  })
  register("awake", {
    title = "Keep Awake",
    icon = "cup.and.saucer",
    group = "System",
    keywords = "caffeine prevent sleep amphetamine",
    summary = "Keeps the Mac awake for a while",
    fields = { { "for", "1h", type = "duration" } },
    run = values.pass(function(_, cfg, ctx)
      local duration = zwei.time.parse(ctx.value(cfg[1] or "1h"))
      if not duration or duration <= 0 then error("Enter a positive duration", 0) end
      local h, err = zwei.power.hold("system", "Workflow")
      if not h then error(err or "Could not keep the system awake", 0) end
      zwei.timer.after(duration, function() h:release() end)
    end),
  })
  register("wifi", {
    title = "Wi-Fi",
    icon = "wifi",
    group = "System",
    keywords = "network wireless airport internet",
    summary = "Turns Wi-Fi on, off or toggles; outputs {on, ssid}",
    fields = { { "mode", "status", choices = ONOFF } },
    run = function(_, cfg, ctx) return toggle(ctx.value(cfg[1] or "status"), zwei.sys.wifi) end,
  })
  register("bluetooth", {
    title = "Bluetooth",
    icon = "dot.radiowaves.left.and.right",
    group = "System",
    keywords = "wireless bt",
    summary = "Turns Bluetooth on, off or toggles",
    needs = "cli:blueutil",
    fields = { { "mode", "status", choices = ONOFF } },
    run = function(_, cfg, ctx) return toggle(ctx.value(cfg[1] or "status"), zwei.sys.bluetooth) end,
  })
  register("battery", {
    title = "Battery",
    icon = "battery.75percent",
    group = "System",
    keywords = "power charge level percent",
    summary = "{percent, charging, plugged, minutes}",
    needs = "hw:battery",
    run = function() return zwei.sys.battery() end,
  })
  register("location", {
    title = "Location",
    icon = "location",
    group = "System",
    keywords = "gps where coordinates latitude",
    summary = "{lat, lon, address}",
    needs = "cli:CoreLocationCLI",
    run = function()
      local l, err = zwei.sys.location()
      if not l then error(err, 0) end
      return l
    end,
  })
  register("sysinfo", {
    title = "System Info",
    icon = "desktopcomputer",
    group = "System",
    keywords = "macos version model memory host",
    summary = "{os, build, model, chip, memory, host, user}",
    run = function() return zwei.sys.info() end,
  })
  register("media", {
    title = "Media Control",
    icon = "playpause",
    group = "System",
    keywords = "music play pause next previous spotify",
    summary = "Play, pause, toggle, next or previous in the playing app",
    fields = { { "action", "toggle", choices = { "toggle", "play", "pause", "next", "prev" } } },
    presets = { { title = "Next Track", icon = "forward", args = { "next" } } },
    run = values.pass(function(_, cfg, ctx)
      local action = ctx.value(cfg[1] or "toggle")
      if not ({ toggle = true, play = true, pause = true, next = true, prev = true })[action] then
        error("Choose play, pause, toggle, next or previous", 0)
      end
      local ok, err = zwei.media[action]()
      if not ok then error(err or "Could not control playback", 0) end
    end),
  })
  register("nowplaying", {
    title = "Now Playing",
    icon = "music.note",
    group = "System",
    keywords = "song track artist music spotify",
    summary = "{title, artist, album, playing, pos, len, app}",
    run = function()
      local track, err = zwei.media.now()
      if err then error(err, 0) end
      return track
    end,
  })
  register("screenshot", {
    title = "Screenshot",
    icon = "camera.viewfinder",
    group = "System",
    keywords = "capture screen grab region window",
    summary = "Captures the screen, a window or a region to a file or the clipboard",
    fields = {
      { "mode", "region", choices = { "region", "window", "screen" } },
      { "clip", false, key = "clip" },
      { "path", "", key = "path", type = "path", hint = "a temp file when empty" },
    },
    run = function(input, cfg, ctx)
      local r, err = zwei.screen.shot {
        mode = cfg[1],
        clip = cfg.clip,
        path = (cfg.path or "") ~= "" and ctx.text(cfg.path) or nil,
      }
      if err then error(err, 0) end
      if not r then return nil end
      if cfg.clip then return input, "out" end
      return r
    end,
  })
  register("ocr", {
    title = "Recognize Text",
    icon = "text.viewfinder",
    group = "System",
    keywords = "ocr scan read image text vision",
    summary = "Reads the text in an image with the Vision framework",
    fields = { { "fast", false, key = "fast" } },
    run = function(input, cfg)
      local out, err = zwei.screen.ocr(values.show(values.one(input)), { fast = cfg.fast })
      if not out then error(err, 0) end
      return out
    end,
  })
end
