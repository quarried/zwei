local power, time, gfx = zwei.power, zwei.time, zwei.gfx
local saved = zwei.store("caffeine")
local S = { holds = nil, ends = nil }

local function opt() return zwei.opt.caffeine end
local function active() return S.holds ~= nil end
local function left() return S.ends and math.max(0, S.ends - os.time()) or nil end

local function label()
  if not active() and saved.lid then return "Restore lid sleep" end
  if not active() then return "Caffeine is off" end
  local l = left()
  local s = l and ("Awake · " .. time.fmt(l, "long") .. " left") or "Awake until turned off"
  return S.lid and (s .. " · lid closed OK") or s
end

local function refresh() zwei.refresh("caffeine") end

local function release()
  for _, h in ipairs(S.holds or {}) do
    h:release()
  end
  S.holds = nil
  for _, k in ipairs { "timer", "poke", "watch" } do
    if S[k] then S[k]:stop() end
    S[k] = nil
  end
end

local lid_task, lid_guard

local function cancel_enable()
  if lid_guard then zwei.fs.rm(lid_guard) end
  lid_guard = nil
end

local function lid_off()
  if saved.lid then
    local ok, err = power.nosleep(false)
    if not ok then return nil, err end
    saved.lid = nil
  end
  S.lid, S.lid_until = false, nil
  return true
end

local function lid_allowed(o, b)
  return not b
    or b.plugged
    or (o.lid.on_battery and not o.stop.on_battery and (o.stop.battery == 0 or b.percent > o.stop.battery))
end

local function set_lid(on)
  S.wants_lid = on
  if not on then cancel_enable() end
  if lid_task and not lid_task:done() then return end
  if on == (S.lid == true) and (on or not saved.lid) then return end
  lid_task = zwei.go(function()
    while true do
      if S.wants_lid then
        if S.lid then break end
        local cur, err = power.nosleep()
        if cur == false then
          local guard = zwei.fs.tmp()
          local ready
          ready, err = zwei.fs.write(guard, "caffeine")
          if ready then
            lid_guard = guard
            saved.lid = true
            zwei.store.flush()
            cur, err = power.nosleep(true, nil, guard)
            local cancelled = lid_guard ~= guard
            cancel_enable()
            if cancelled then
              cur, err = false, nil
            end
          end
        end
        if not cur then
          if err then
            S.wants_lid = false
            zwei.toast("Lid mode unavailable: " .. tostring(err))
          end
        else
          S.lid = true
          S.lid_until = os.time() + opt().lid.max
          if not lid_allowed(opt(), zwei.bar.battery()) then S.wants_lid = false end
        end
      else
        local ok, err = lid_off()
        if not ok then
          zwei.toast("Could not restore lid sleep: " .. tostring(err), { kind = "error" })
          break
        end
        if not S.wants_lid then break end
      end
    end
    refresh()
  end)
end

local function shutdown()
  S.wants_lid = false
  cancel_enable()
  if lid_task and not lid_task:done() then lid_task:cancel() end
  local ok, err = lid_off()
  if not ok then zwei.log.warn("caffeine", err) end
end

local function stop(reason)
  if not active() then return end
  release()
  set_lid(false)
  S.ends, saved.ends = nil, nil
  if reason == "done" and opt().notify.done then zwei.notify { title = "Caffeine", body = "Session finished" } end
  if reason and reason ~= "done" and reason ~= "user" then zwei.toast("Caffeine off: " .. reason) end
  zwei.emit("caffeine.stop", reason)
  refresh()
end

local function watch(holds)
  if not holds or S.holds ~= holds then return end
  if S.ends and os.time() >= S.ends then return stop("done") end
  local o = opt()
  local b = zwei.bar.battery()
  if b and not b.plugged then
    if o.stop.on_battery then return stop("unplugged") end
    if o.stop.battery > 0 and b.percent <= o.stop.battery then return stop("battery low") end
  end
  if S.wants_lid and (not lid_allowed(o, b) or S.lid_until and os.time() >= S.lid_until) then set_lid(false) end
  refresh()
end

local function start(secs, deadline)
  local o = opt()
  secs = secs or o.duration
  if deadline and deadline <= os.time() then return zwei.toast("Choose a time in the future") end
  secs = time.parse(secs, { min = 0, max = 3e9 })
  if not secs then return zwei.toast("Choose a valid duration") end
  local b = zwei.bar.battery()
  if b and not b.plugged and (o.stop.on_battery or o.stop.battery > 0 and b.percent <= o.stop.battery) then
    if active() then stop("user") end
    set_lid(false)
    S.ends, saved.ends = nil, nil
    zwei.toast(o.stop.on_battery and "Plug in to use Caffeine" or "Battery is too low for Caffeine")
    refresh()
    return
  end
  local holds = {}
  local function hold(kind)
    local h, err = power.hold(kind, "Zwei Caffeine")
    if h then
      holds[#holds + 1] = h
    else
      zwei.log.warn("caffeine", err)
    end
  end
  if o.keep.display then hold("display") end
  if o.keep.system then hold("system") end
  if o.keep.ac then hold("ac") end
  if o.keep.disk then hold("disk") end
  local poke = o.keep.active and power.poke("Zwei Caffeine")
  if #holds == 0 and not poke then
    if active() then stop("user") end
    saved.ends = nil
    return zwei.toast("Enable an available sleep protection in Caffeine settings", { kind = "warn" })
  end
  release()
  S.holds = holds
  if poke then
    S.poke = zwei.timer.every(30, function()
      if S.holds == holds and not power.poke("Zwei Caffeine") and #holds == 0 then stop("activity unavailable") end
    end)
  end
  S.ends = deadline or secs > 0 and os.time() + secs or nil
  saved.ends = S.ends or 0
  if S.ends then S.timer = zwei.timer.at(S.ends, function()
    if S.holds == holds then stop("done") end
  end) end
  S.watch = zwei.timer.every(60, function() watch(holds) end)
  if not S.power then S.power = zwei.on("power.change", function() watch(S.holds) end) end
  set_lid(o.lid.awake and lid_allowed(o, b) and zwei.has { "hw:lid" } == true)
  zwei.emit("caffeine.start", S.ends)
  refresh()
end

local function toggle()
  if active() then
    stop("user")
  else
    start()
  end
end

local function at_hour(hour, tomorrow)
  local d = os.date("*t")
  return os.time { year = d.year, month = d.month, day = d.day + (tomorrow and 1 or 0), hour = hour }
end

local function presets()
  local items = {}
  for _, p in ipairs(opt().presets) do
    local secs = p == "" and 0 or time.parse(p, { min = 0, max = 3e9 })
    if secs then
      items[#items + 1] = {
        secs > 0 and ("For " .. time.fmt(secs, "long")) or "Until Turned Off",
        run = function() start(secs) end,
      }
    end
  end
  return items
end

local function untils()
  local out, h, last = {}, tonumber(os.date("%H")), os.time()
  for i = 1, 8 do
    local at = at_hour(h + i)
    if at > last then
      out[#out + 1] = {
        "Until " .. time.stamp(at, "time"),
        detail = time.fmt(at - os.time(), "long"),
        run = function() start(0, at) end,
      }
      if #out == 6 then break end
      last = at
    end
  end
  out[#out + 1] = "-"
  local morning = at_hour(9, true)
  out[#out + 1] = {
    "Until Tomorrow Morning",
    detail = os.date("%a ", morning) .. time.stamp(morning, "time"),
    run = function() start(0, morning) end,
  }
  return out
end

local function restart()
  if active() then start(0, S.ends) end
end

local function protection(name, key) return { name, toggle = "caffeine." .. key, run = restart } end

local function menu()
  local out = { { header = label() } }
  if saved.lid and not S.wants_lid then
    out[#out + 1] = { "Restore Lid Sleep", icon = "symbol:arrow.clockwise", run = function() set_lid(false) end }
  end
  if active() then out[#out + 1] = { "Turn Off", icon = "symbol:cup.and.saucer", run = function() stop("user") end } end
  for _, p in ipairs(presets()) do
    out[#out + 1] = p
  end
  out[#out + 1] = { "Until…", items = untils }
  out[#out + 1] = "-"
  out[#out + 1] = {
    "Stay Awake With Lid Closed",
    icon = "symbol:laptopcomputer",
    toggle = "caffeine.lid.awake",
    needs = { "hw:lid" },
    detail = S.lid and "Active" or "Asks for your password",
    run = restart,
  }
  out[#out + 1] = {
    "Protection",
    icon = "symbol:shield",
    items = {
      protection("Keep Display Awake", "keep.display"),
      protection("Keep System Awake", "keep.system"),
      protection("Keep Disks Active", "keep.disk"),
      protection("Prevent Sleep on Power Adapter", "keep.ac"),
      protection("Simulate Activity", "keep.active"),
    },
  }
  out[#out + 1] = "-"
  out[#out + 1] =
    { "Caffeine Settings…", icon = "symbol:gearshape", run = function() zwei.settings.open("caffeine") end }
  return out
end

local FRAMES <const> = 24

local function cup(w, h, it)
  local s = it.s
  local cx, cy = w / 2 - 1, h / 2 + 1.5
  local x0, x1, top, bot = cx - 5.5, cx + 3.5, cy - 2, cy + 5
  gfx.color("text")
  gfx.width(1.5)
  gfx.cap("round")
  local body = gfx
    .path()
    :move(x0, top)
    :line(x1, top)
    :line(x1, bot - 3)
    :quad(x1, bot, x1 - 3, bot)
    :line(x0 + 3, bot)
    :quad(x0, bot, x0, bot - 3)
    :close()
  gfx.draw(s.on and "fill" or "line", body)
  gfx.arc("line", x1 + 0.3, top + 2.6, 2.2, -math.pi / 2, math.pi / 2)
  gfx.line(x0 - 1.5, bot + 2.2, x1 + 1.5, bot + 2.2)
  if s.lid then gfx.circle("fill", w - 2.6, 4.2, 1.9) end
  if not s.on then return end
  local t = (it.frame or 0) / FRAMES
  gfx.width(1.2)
  for i = 0, 2 do
    local x = x0 + 2 + i * 2.6
    local a = 0.35 + 0.65 * (0.5 + 0.5 * math.sin((t + i / 3) * math.pi * 2))
    local pts = {}
    for k = 0, 10 do
      local y = top - 1.6 - k * 0.62
      pts[#pts + 1] = x + 0.9 * math.sin(k * 0.75 - (t * math.pi * 2) + i * 2)
      pts[#pts + 1] = y
    end
    gfx.color("text", a)
    gfx.line(table.unpack(pts))
  end
end

return {
  name = "caffeine",
  title = "Caffeine",
  icon = "symbol:cup.and.saucer",
  order = 40,
  needs = { "host" },
  options = {
    { "duration", "1h", type = "duration", group = "Session" },
    { "presets", { "15m", "30m", "1h", "2h", "4h", "0" }, type = "list", group = "Session" },
    { "start_on_launch", false, group = "Session" },
    { "restore", true, title = "Resume After Restart", group = "Session" },
    { "keep.display", true, title = "Keep Display Awake", group = "Protection" },
    { "keep.system", true, title = "Keep System Awake", group = "Protection" },
    { "keep.disk", false, title = "Keep Disks Active", group = "Protection" },
    { "keep.ac", false, title = "Prevent Sleep on Power Adapter", group = "Protection" },
    { "keep.active", false, title = "Simulate Activity", group = "Protection" },
    { "lid.awake", false, title = "Stay Awake With Lid Closed", group = "Lid" },
    { "lid.on_battery", false, title = "Allow on Battery", group = "Lid" },
    { "lid.max", "2h", type = "duration", title = "Time Limit", group = "Lid" },
    { "stop.battery", 10, min = 0, max = 90, unit = "%", title = "Stop Below Battery", group = "Stop" },
    { "stop.on_battery", false, title = "Stop When Unplugged", group = "Stop" },
    { "notify.done", true, title = "Notify When Finished", group = "Notifications" },
    { "menu.show", "always", choices = { "always", "active", "never" }, title = "Show Icon", group = "Menu Bar" },
    { "menu.title", "remaining", choices = { "none", "remaining" }, title = "Title", group = "Menu Bar" },
    { "menu.steam", true, title = "Animate Steam", group = "Menu Bar" },
    { "menu.click", "toggle", choices = { "toggle", "menu" }, title = "Click", group = "Menu Bar" },
  },
  bar = {
    id = "caffeine",
    order = 95,
    show = "caffeine.menu.show",
    w = 20,
    draw = cup,
    menu = menu,
    fps = 10,
    frames = FRAMES,
    state = function()
      local o, l = opt().menu, left()
      return {
        on = active(),
        active = active() or saved.lid == true,
        lid = S.lid or false,
        tooltip = label(),
        title = (active() and l and o.title == "remaining") and time.fmt(l, "hm") or nil,
        animate = active() and o.steam,
        every = (active() and l) and 1 or nil,
      }
    end,
    click = function()
      if saved.lid and not S.wants_lid then return "menu" end
      if opt().menu.click == "toggle" then
        toggle()
      else
        return "menu"
      end
    end,
  },
  hotkeys = { { "toggle", "", title = "Toggle Caffeine", run = function() toggle() end } },
  commands = {
    {
      "Caffeinate",
      icon = "symbol:cup.and.saucer.fill",
      keywords = { "awake", "sleep", "caffeine" },
      state = function() return active() and label() or nil end,
      when = function() return not active() end,
      run = function() start() end,
    },
    {
      "Caffeinate for…",
      icon = "symbol:timer",
      keywords = { "awake", "caffeine" },
      run = function(_, args)
        if args and args.secs then return start(args.secs) end
        local item = zwei.pick(presets(), { title = "Caffeinate", placeholder = "Duration" })
        if item then item.run() end
      end,
    },
    {
      "Decaffeinate",
      icon = "symbol:cup.and.saucer",
      keywords = { "sleep", "caffeine", "off" },
      state = label,
      when = active,
      run = function() stop("user") end,
    },
    {
      "Restore Lid Sleep",
      icon = "symbol:laptopcomputer",
      when = function() return saved.lid and not S.wants_lid end,
      run = function() set_lid(false) end,
    },
  },
  setup = function()
    local o = opt()
    if saved.lid then shutdown() end
    if o.restore and saved.ends == 0 then
      start(0)
    elseif o.restore and type(saved.ends) == "number" and saved.ends > os.time() then
      start(0, saved.ends)
    elseif o.start_on_launch then
      start()
    end
    zwei.on("zwei.quit", shutdown)
    zwei.on("sys.wake", function() watch(S.holds) end)
  end,
  teardown = function()
    release()
    shutdown()
  end,
}
