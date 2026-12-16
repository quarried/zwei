local time <const> = zwei.time

local function duration(s) return time.fmt(s, "short") end
local function valid(S) return S.d > 0 and S.d <= 3e9 end

local function switch(name, title, icon, slot, extra)
  local function enabled(S)
    if S.mode == "light" then return S.state == "off" end
    return S.state ~= "off"
  end
  return {
    "[(turn|switch|set)] " .. slot .. " {state:on/enable|off/disable}",
    "(turn|switch|set) {state:on|off} " .. slot,
    "(turn|switch|set) " .. slot .. " to {state:on|off}",
    "{state:on/enable|off/disable} " .. slot,
    extra,
    id = name,
    package = "system",
    icon = "symbol:" .. icon,
    score = 12,
    later = true,
    title = function(S)
      if S.mode then return enabled(S) and "Switch to Dark Mode" or "Switch to Light Mode" end
      return "Turn " .. (enabled(S) and "On " or "Off ") .. title
    end,
    act = function(S) return { setting = name, on = enabled(S) } end,
    run = function(_, m)
      local value, err = zwei.sys[name](m.plan.on)
      if type(value) == "table" then value = value.on end
      if value ~= m.plan.on then zwei.fail(err or "Could not change " .. title) end
      if not m.scheduled then zwei.toast(title .. (value and " on" or " off")) end
    end,
  }
end

local function start(m, args)
  local ok, err = zwei.pkg.run(m.plan.command, args or m.plan.args)
  if not ok then zwei.fail(err or "Command unavailable") end
end

return {
  switch("dark", "Dark Mode", "moon", "{mode:dark|light} mode", "[(use|switch to|set|set to)] {mode:dark|light} mode"),
  switch("wifi", "Wi-Fi", "wifi", "(wifi|wi-fi|wireless)"),
  switch("bluetooth", "Bluetooth", "antenna.radiowaves.left.and.right", "bluetooth"),
  {
    "turn {step:up|down} [the] volume",
    "turn [the] volume {step:up|down}",
    "{step:up/raise/increase|down/lower/decrease} [the] volume",
    id = "volume_step",
    package = "media",
    icon = "symbol:speaker.wave.2",
    keep_open = true,
    title = function(S) return S.step == "up" and "Volume Up" or "Volume Down" end,
    act = function(S) return { command = "media.volume_" .. S.step } end,
    run = function(_, m) start(m) end,
  },
  {
    "[set] [my] [system] volume [to] {n:number} [percent]",
    "turn [the] volume to {n:number} [percent]",
    id = "volume",
    package = "media",
    icon = "symbol:speaker.wave.2",
    score = 10,
    later = true,
    check = function(S) return S.n >= 0 and S.n <= 100 end,
    title = function(S) return "Set Volume to " .. S.n .. "%" end,
    act = function(S) return { volume = S.n / 100 } end,
    run = function(_, m)
      local v, err = zwei.audio.volume(m.plan.volume)
      if not v then zwei.fail(err or "Volume unavailable") end
      if not m.scheduled then zwei.toast("Volume " .. math.floor(v * 100 + 0.5) .. "%") end
    end,
  },
  {
    "{mode:mute|unmute} [my] [(sound|audio|volume|speakers|mac)]",
    id = "mute",
    package = "media",
    icon = "symbol:speaker.slash",
    score = 12,
    later = true,
    title = function(S) return S.mode == "mute" and "Mute Sound" or "Unmute Sound" end,
    act = function(S) return { mute = S.mode == "mute" } end,
    run = function(_, m)
      local on, err = zwei.audio.mute(m.plan.mute)
      if on ~= m.plan.mute then zwei.fail(err or "Could not change mute") end
      if not m.scheduled then zwei.toast(on and "Sound muted" or "Sound on") end
    end,
  },
  {
    "[(set|start|create)] [a] (timer|countdown) [for] {d:duration} [(called|named|for) {name}]",
    "[(set|start)] [a] {d:duration} (timer|countdown) [(called|named|for) {name}]",
    "(timer|countdown) {name} [for] {d:duration}",
    id = "timer",
    package = "countdown",
    icon = "symbol:timer",
    action = "Start",
    score = 12,
    check = valid,
    title = function(S) return "Start " .. duration(S.d) .. " Timer" .. (S.name and " · " .. S.name or "") end,
    act = function(S) return { command = "countdown.start_timer", args = { text = tostring(S.d), name = S.name } } end,
    run = function(_, m) start(m) end,
  },
  {
    "[set] [an] alarm [for] {d:date} [(called|named) {name}]",
    "(wake me|wake me up) {d:date}",
    id = "alarm",
    package = "countdown",
    icon = "symbol:alarm",
    action = "Start Timer",
    score = 12,
    check = function(S)
      return S.d.time and not S.d.recur and not S.d.finish and S.d.t > os.time() and S.d.t - os.time() <= 3e9
    end,
    title = function(S) return "Timer until " .. S.d.label .. (S.name and " · " .. S.name or "") end,
    subtitle = "Alerts when your Mac is awake",
    act = function(S) return { command = "countdown.start_timer", at = S.d.t, name = S.name } end,
    run = function(_, m)
      local secs = m.plan.at - zwei.timer.wall()
      if secs <= 0 then zwei.fail("Choose a future time") end
      start(m, { text = secs, name = m.plan.name })
    end,
  },
  {
    "[start] (focus|pomodoro) [for] {d:duration}",
    "focus on {name} for {d:duration}",
    id = "focus_timer",
    package = "pomodoro",
    icon = "symbol:target",
    action = "Start",
    score = 12,
    check = function(S) return S.d >= 1 and S.d <= 1e9 end,
    title = function(S) return "Focus for " .. duration(S.d) .. (S.name and " · " .. S.name or "") end,
    act = function(S) return { command = "pomodoro.start_focus", args = { secs = S.d, goal = S.name } } end,
    run = function(_, m) start(m) end,
  },
  {
    "(caffeinate|caffeine|keep [my] [mac] awake|prevent sleep) [for] {d:duration}",
    id = "keep_awake",
    package = "caffeine",
    icon = "symbol:cup.and.saucer",
    action = "Start",
    score = 12,
    check = valid,
    title = function(S) return "Keep Mac Awake for " .. duration(S.d) end,
    act = function(S) return { command = "caffeine.caffeinate_for", args = { secs = S.d } } end,
    run = function(_, m) start(m) end,
  },
}
