local time <const> = zwei.time
local TIMER <const> = "symbol:timer"
local WATCH <const> = "symbol:stopwatch"
local MAX <const> = 3e9
local HINT <const> = "7m30s, 7:30 or 5m called Tea"
local INACTIVE <const> = "Timer is no longer active"

local saved = zwei.store("countdown")
local timers, watch, done, alarm = {}, nil, nil, nil
local views, tick = {}, nil

local function validate(v, max)
  local secs, err = time.parse(v, { max = max })
  if not secs then return nil, err end
  if secs <= 0 then return nil, "Enter a duration greater than zero" end
  return secs
end

local function duration(text)
  if type(text) == "string" then
    local value, name = text:match("^(.-)%s+called%s+(.+)$")
    if value then
      local secs, err = validate(value, MAX)
      return secs, err, name
    end
  end
  return validate(text, MAX)
end

local function nearest()
  local best
  for _, t in ipairs(timers) do
    if t.cd.ends and (not best or t.cd.ends < best.cd.ends) then best = t end
  end
  return best
end

local function refresh()
  for _, source in pairs(views) do
    zwei.refresh(source)
  end
end

local function ticking()
  if next(views) and (nearest() or watch and watch.running) then
    tick = tick or zwei.timer.every(1, refresh)
  elseif tick then
    tick:stop()
    tick = nil
  end
end

local function update()
  local list = {}
  for i, t in ipairs(timers) do
    list[i] = { name = t.name, state = t.cd:_state() }
  end
  saved.timers, saved.state = #list > 0 and list or nil, watch
  zwei.refresh("countdown")
  ticking()
  refresh()
end

local function elapsed() return watch.acc + (watch.running and math.max(0, zwei.timer.wall() - watch.t0) or 0) end

local function timer_label(t) return time.fmt(math.ceil(math.max(0, t.cd:left())), "clock") end
local function watch_label() return time.fmt(math.floor(elapsed()), "clock") end
local function name(t) return t.name ~= "" and t.name or time.fmt(t.cd.total, "short") .. " Timer" end
local function status(t)
  if t == watch then return watch_label() .. (watch.running and "" or " · Paused") end
  return timer_label(t) .. (t.cd:running() and " left" or " · Paused")
end

local function remove(t)
  for i, cur in ipairs(timers) do
    if t == cur then
      table.remove(timers, i)
      t.cd:stop()
      t.cd = nil
      update()
      return true
    end
  end
end

local function finish(t, total)
  if not remove(t) then return end
  done = t.name ~= "" and t.name or "Timer"
  if alarm then alarm:stop() end
  alarm = zwei.timer.after(30, function()
    done, alarm = nil, nil
    zwei.refresh("countdown")
  end)
  zwei.refresh("countdown")
  zwei.notify { title = done .. " done", body = time.fmt(total, "clock") .. " timer finished", sound = "" }
  if zwei.opt.countdown.sound ~= "" then zwei.audio.play(zwei.opt.countdown.sound) end
end

local function add(secs, label, state)
  local t = { name = label and zwei.str.oneline(label, 80) or "", id = zwei.str.uuid() }
  t.cd = time.countdown { secs = secs, _state = state, on_done = function(total) finish(t, total) end }
  if t.cd then timers[#timers + 1] = t end
end

local function restore()
  local s = saved.state
  if
    type(s) == "table"
    and s.mode == "watch"
    and type(s.acc) == "number"
    and (not s.running or type(s.t0) == "number")
  then
    watch = {
      mode = "watch",
      acc = s.acc,
      running = s.running == true,
      t0 = s.t0,
      laps = type(s.laps) == "table" and s.laps or {},
    }
  end
  if type(saved.timers) == "table" then
    for _, t in ipairs(saved.timers) do
      if type(t) == "table" and type(t.state) == "table" then add(nil, t.name, t.state) end
    end
  elseif saved.countdown then
    add(nil, nil, saved.countdown)
    saved.countdown = nil
  end
  if #timers > 0 or watch then update() end
end

local function timer(secs, label)
  add(secs, label)
  update()
end

local function stopwatch()
  if watch then
    if watch.running then return end
    watch.t0, watch.running = zwei.timer.wall(), true
  else
    watch = { mode = "watch", t0 = zwei.timer.wall(), acc = 0, running = true, laps = {} }
  end
  update()
end

local function group(title, icon, items, placeholder)
  local function open() zwei.push { title = title, icon = icon, items = items(), placeholder = placeholder, limit = 20 } end
  return { title = title, icon = icon, items = items, run = open, drill = open }
end

local function live(view)
  local query = view.query
  view.query = function(text, ctx)
    views[view] = ctx.source
    ticking()
    return query(text)
  end
  view.close = function()
    views[view] = nil
    ticking()
  end
  zwei.push(view)
  if not zwei.visible() then zwei.show() end
end

local function input(target)
  local title = target and "Add Time" or "Start Timer"
  live {
    title = title,
    icon = TIMER,
    placeholder = target and "Seconds, 7m30s or 7:30" or HINT,
    query = function(text)
      if zwei.str.trim(text) == "" then return {} end
      local secs, err, label
      if target then
        if not target.cd then return { { title = INACTIVE, disabled = INACTIVE } } end
        secs, err = validate(text, MAX - target.cd.total)
      else
        secs, err, label = duration(text)
      end
      if not secs then return { { title = err, disabled = err } } end
      local value = secs % 1 == 0 and time.fmt(secs, "clock") or string.format("%.9g sec", secs)
      return {
        {
          title = label or title,
          subtitle = value,
          icon = TIMER,
          run = function()
            if not target then return timer(secs, label) end
            if not target.cd or target.cd:left() <= 0 then zwei.fail(INACTIVE) end
            if target.cd.total + secs > MAX then zwei.fail("Duration is too long") end
            target.cd:extend(secs)
            zwei.pop()
            update()
            return false
          end,
        },
      }
    end,
  }
end

local function presets()
  local out = {}
  for _, preset in ipairs(zwei.opt.countdown.presets) do
    local secs, _, label = duration(preset)
    if secs then
      out[#out + 1] = {
        title = label or time.fmt(secs, "long"),
        detail = label and time.fmt(secs, "short"),
        icon = TIMER,
        run = function() timer(secs, label) end,
      }
    end
  end
  out[#out + 1] = { title = "Custom…", subtitle = HINT, icon = "symbol:pencil", run = function() input() end }
  return out
end

local function laps(state)
  local out = {}
  for i, lap in ipairs(state.laps) do
    out[i] = {
      title = "Lap " .. (#state.laps - i + 1),
      subtitle = lap,
      detail = lap,
      icon = "symbol:flag",
      action = "Copy Time",
      run = function()
        zwei.clip.copy(lap, { toast = "lap" })
        return false
      end,
    }
  end
  return out
end

local function controls(t)
  local out = {}
  local function control(title, icon, run, subtitle)
    out[#out + 1] = {
      title = title,
      icon = icon,
      subtitle = subtitle,
      run = function()
        if t == watch or t.cd then run() end
        return false
      end,
    }
  end
  local active = (t.cd and t.cd:running()) or t.running == true
  control(active and "Pause" or "Resume", active and "symbol:pause.fill" or "symbol:play.fill", function()
    if t.cd then
      if t.cd:left() <= 0 or t.cd:running() ~= active then return end
      if active then
        t.cd:pause()
      else
        t.cd:resume()
      end
    elseif watch.running == active then
      if active then
        watch.acc = elapsed()
      else
        watch.t0 = zwei.timer.wall()
      end
      watch.running = not active
    end
    update()
  end, status(t))
  if t.cd then
    control("Add 1 Minute", "symbol:plus", function()
      if t.cd:left() <= 0 or t.cd.total > MAX - 60 then return end
      t.cd:extend(60)
      update()
    end)
    out[#out].disabled = t.cd.total > MAX - 60 and "Duration is too long" or nil
    control("Add Time…", "symbol:plus.circle", function() input(t) end)
    control("Cancel", "symbol:xmark", function() remove(t) end)
  else
    control("Lap", "symbol:flag", function()
      table.insert(watch.laps, 1, watch_label())
      update()
    end)
    control("Reset", "symbol:arrow.counterclockwise", function()
      watch = nil
      update()
    end)
    if #watch.laps > 0 then
      local entry = group("Laps", "symbol:flag", function() return laps(t) end, "Find a lap")
      entry.badge = tostring(#watch.laps)
      out[#out + 1] = entry
    end
  end
  return out
end

local function timer_choices() return group("Start Timer", TIMER, presets, "Find a preset") end

local function watch_choice() return { title = "Start Stopwatch", icon = WATCH, run = stopwatch } end

local function timer_rows(cancel)
  local out = {}
  for _, t in ipairs(timers) do
    local c = controls(t)
    local actions = {}
    for _, item in ipairs(c) do
      actions[#actions + 1] = { item.title, icon = item.icon, disabled = item.disabled, run = item.run }
    end
    local primary = cancel and c[#c] or c[1]
    out[#out + 1] = {
      id = t.id,
      title = name(t),
      subtitle = status(t),
      icon = TIMER,
      action = primary.title,
      run = primary.run,
      actions = actions,
    }
  end
  return out
end

local function panel(mode)
  live {
    title = mode == "watch" and "Stopwatch" or mode == "cancel" and "Cancel Timer" or "Timers",
    icon = mode == "watch" and WATCH or TIMER,
    placeholder = "Find a timer or control",
    query = function(text)
      local out
      if mode == "watch" then
        out = watch and controls(watch) or { watch_choice() }
      else
        out = timer_rows(mode == "cancel")
        if mode ~= "cancel" then
          if #out == 0 then
            out = presets()
          else
            out[#out + 1] = timer_choices()
          end
        end
      end
      return text == "" and out or zwei.str.rank(text, out)
    end,
  }
end

local function menu()
  local out = {}
  local function section(title, t)
    out[#out + 1] = { header = title .. " · " .. status(t) }
    local c = controls(t)
    c[1].subtitle = nil
    for _, item in ipairs(c) do
      if t.id then item.id = t.id .. "." .. item.title end
      out[#out + 1] = item
    end
    out[#out + 1] = "-"
  end
  for _, t in ipairs(timers) do
    section(name(t), t)
  end
  if watch then section("Stopwatch", watch) end
  out[#out + 1] = timer_choices()
  if not watch then out[#out + 1] = watch_choice() end
  return out
end

local function bar_state()
  local t = nearest() or (not (watch and watch.running) and timers[1])
  if t then
    local label = timer_label(t)
    if zwei.opt.countdown.names and t.name ~= "" then label = zwei.str.oneline(t.name, 14) .. " · " .. label end
    if #timers > 1 then label = label .. " +" .. (#timers - 1) end
    return {
      active = true,
      icon = t.cd:running() and TIMER or "symbol:pause.circle",
      title = label,
      every = t.cd:running() and 1 or nil,
      tooltip = name(t) .. " · " .. status(t),
    }
  elseif watch then
    return {
      active = true,
      icon = WATCH,
      title = watch_label(),
      every = watch.running and 1 or nil,
      tooltip = "Stopwatch",
    }
  elseif done then
    return { active = true, icon = "symbol:bell.fill", title = "Done", tooltip = done .. " finished" }
  end
  return { icon = TIMER, tooltip = "Timer & Stopwatch" }
end

return {
  name = "countdown",
  title = "Timer & Stopwatch",
  icon = TIMER,
  order = 66,
  needs = { "host" },
  options = {
    { "show", "always", choices = { "always", "active" }, title = "Show in Menu Bar" },
    { "names", true, title = "Show Timer Name" },
    {
      "presets",
      { "1m", "3m", "5m", "10m", "15m", "25m", "30m", "45m", "1h" },
      type = "list",
      title = "Timer Presets",
    },
    { "sound", "Glass", type = "sound", title = "Sound" },
  },
  bar = { id = "countdown", order = 70, default = false, show = "countdown.show", menu = menu, state = bar_state },
  commands = {
    {
      "Start Timer",
      icon = TIMER,
      keywords = { "countdown", "alarm" },
      state = function()
        local t = nearest() or timers[1]
        if t then return #timers > 1 and #timers .. " timers" or status(t) end
      end,
      drill_title = "Timer Controls",
      drill = function() panel("timer") end,
      run = function(_, args)
        local value = args and (args.text or args[1])
        if value ~= nil then
          local secs, err, label = duration(value)
          if not secs then zwei.fail(err) end
          return timer(secs, args.name or args.label or label)
        end
        timer_choices().run()
        if not zwei.visible() then zwei.show() end
      end,
    },
    {
      "Timers",
      icon = TIMER,
      keywords = { "pause", "resume", "add time", "countdown" },
      run = function() panel("timer") end,
    },
    {
      "Start Stopwatch",
      icon = WATCH,
      run = function()
        if watch and watch.running then return panel("watch") end
        stopwatch()
      end,
      state = function()
        if watch then return status(watch) end
      end,
      drill_title = "Stopwatch Controls",
      drill = function() panel("watch") end,
    },
    {
      "Cancel Timer",
      icon = "symbol:xmark",
      when = function() return #timers > 0 end,
      run = function()
        if #timers == 1 then
          remove(timers[1])
        else
          panel("cancel")
        end
      end,
    },
  },
  setup = restore,
  teardown = function()
    if tick then tick:stop() end
    if alarm then alarm:stop() end
    for _, t in ipairs(timers) do
      t.cd:stop()
    end
    timers, watch, done, alarm, tick = {}, nil, nil, nil, nil
  end,
}
