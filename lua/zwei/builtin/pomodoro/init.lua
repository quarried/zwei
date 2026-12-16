local time, gfx, ui = zwei.time, zwei.gfx, zwei.ui
local saved = zwei.store("pomodoro", { phase = "work", round = 0, done = 0, over = false })
local hold
local panels, repaint = {}, nil
local M = {}

local PHASES <const> = { work = "Focus", short = "Short Break", long = "Long Break" }
local ORDER <const> = { "work", "short", "long" }
local TINT <const> = { work = "accent", short = "green", long = "teal" }
local LENGTHS <const> = { work = "25m", short = "5m", long = "15m" }
local MAX_LENGTH <const> = 1e9

local function opt() return zwei.opt.pomodoro end

local S = {
  phase = PHASES[saved.phase] and saved.phase or "work",
  round = tonumber(saved.round) or 0,
  day = saved.day,
  done = tonumber(saved.done) or 0,
  over = saved.over == true,
  seconds = tonumber(saved.seconds) or 0,
  goal = saved.goal,
}

local function today() return time.stamp(nil, "date") end
local function valid_length(secs) return type(secs) == "number" and secs >= 1 and secs <= MAX_LENGTH end
local function length(phase)
  local secs = opt()[phase]
  return valid_length(secs) and secs or time.parse(LENGTHS[phase])
end
local function active() return S.cd ~= nil end
local function running() return S.cd ~= nil and S.cd:running() end
local function paused() return S.cd ~= nil and not S.cd:running() end

local function remaining() return S.cd and math.ceil(S.cd:left()) or length(S.phase) end

local function frac()
  if not active() then return 0 end
  return math.max(0, math.min(1, 1 - remaining() / S.cd.total))
end

local function persist()
  saved.phase, saved.round, saved.day, saved.done, saved.over = S.phase, S.round, S.day, S.done, S.over
  saved.seconds, saved.goal = S.seconds, S.goal
end

local function fmt(secs, seconds) return time.fmt(secs, seconds == false and "hm" or "clock", { sign = true }) end

local function round()
  local c = opt().cadence
  return S.phase == "work" and not S.over and S.round % c + 1 or math.max(0, S.round - 1) % c + 1
end

local function title()
  local o = opt().menu
  local l = remaining()
  return zwei.str.fmt(o.format, {
    time = fmt(l, o.seconds),
    min = math.max(0, math.ceil(l / 60)),
    phase = PHASES[S.phase],
    round = round(),
    rounds = opt().cadence,
    goal = S.goal or "",
  })
end

local function summary()
  if not active() then return S.goal or "Ready to focus" end
  local title = S.phase == "work" and S.goal or PHASES[S.phase]
  return title .. " · " .. fmt(remaining()) .. (running() and "" or " · Paused")
end

local function panel_clock()
  if running() and next(panels) then
    if not repaint then repaint = zwei.timer.every(1, gfx.redraw) end
  elseif repaint then
    repaint:stop()
    repaint = nil
  end
end

local function render()
  zwei.refresh("pomodoro")
  panel_clock()
  for panel in pairs(panels) do
    panel:redraw()
  end
end

local function make(secs, held)
  return time.countdown {
    secs = secs,
    paused = held,
    keep = true,
    persist = "pomodoro",
    on_done = function() M.finish() end,
  }
end

local function awake(on)
  if on and hold then return end
  if hold then hold:release() end
  hold = nil
  if on then
    local err
    hold, err = zwei.power.hold("display", "Zwei Pomodoro")
    if not hold then zwei.log.warn("pomodoro: can't keep the display awake: " .. tostring(err)) end
  end
end

local function reconcile() awake(S.live and S.phase == "work" and S.cd:left() > 0 and opt().with.caffeine) end

local function stop()
  if not S.live then return end
  S.live = false
  awake(false)
  zwei.emit("pomodoro.stop", S.phase)
end

local function drop()
  stop()
  if S.cd then S.cd:stop() end
  S.cd = nil
end

local function locked()
  if opt().strict and S.phase == "work" and S.live then
    zwei.toast("Finish this focus first", { kind = "warn" })
    return true
  end
end

local function next_phase()
  if S.phase ~= "work" then return "work" end
  return ((S.round + (S.over and 0 or 1)) % opt().cadence == 0) and "long" or "short"
end

function M.start(phase, secs, goal)
  if locked() then return end
  if S.over and not phase then phase = next_phase() end
  if phase then
    drop()
    S.phase, S.over = phase, false
  end
  if S.live then return end
  if goal then S.goal = zwei.str.oneline(goal, 80) end
  if S.cd then
    S.cd:resume()
  else
    S.cd = make(secs or length(S.phase))
  end
  S.live = true
  reconcile()
  persist()
  render()
  zwei.emit("pomodoro.start", S.phase)
  if opt().with.media == "pause_breaks" and S.phase ~= "work" then zwei.media.pause() end
end

function M.pause(sleep)
  if not S.live or sleep ~= true and locked() then return end
  S.cd:pause()
  stop()
  persist()
  render()
end

function M.toggle()
  if S.live then
    M.pause()
  else
    M.start()
  end
end

local function select_phase(phase)
  if phase == S.phase then return end
  if running() then return M.start(phase) end
  drop()
  S.phase, S.over = phase, false
  persist()
  render()
end

function M.reset()
  if locked() then return end
  drop()
  S.phase, S.round, S.over, S.goal = "work", 0, false, nil
  persist()
  render()
end

function M.skip()
  if locked() then return end
  local nxt = next_phase()
  if S.phase == "work" and not S.over then S.round = S.round + 1 end
  drop()
  S.phase, S.over = nxt, false
  persist()
  render()
end

function M.extend(secs)
  if S.over then return zwei.toast("This phase is complete") end
  secs = secs or opt().extend
  if secs < 0 and locked() then return end
  local total = S.cd and S.cd.total or length(S.phase)
  if total + secs > MAX_LENGTH then return zwei.toast("Duration is too long") end
  if running() then
    S.cd:extend(math.max(secs, 1 - S.cd:left()))
  else
    local cur = S.cd and S.cd:left() or length(S.phase)
    local rest = math.max(60, cur + secs)
    if S.cd then
      S.cd:extend(rest - cur)
    else
      S.cd = make(rest, true)
    end
  end
  persist()
  render()
end

function M.finish()
  if not running() or S.over then return end
  local o = opt()
  local was, nxt = S.phase, next_phase()
  S.over = true
  stop()
  if was == "work" then
    S.round = S.round + 1
    if S.day ~= today() then
      S.day, S.done, S.seconds = today(), 0, 0
    end
    S.done = S.done + 1
    S.seconds = S.seconds + S.cd.total
    if o.log then
      local log = zwei.store("pomodoro.log." .. os.date("%Y-%m"))
      log[#log + 1] = { at = os.time(), secs = S.cd.total, goal = S.goal }
    end
  end
  persist()
  local b = zwei.bar.get("pomodoro")
  if b then b:animate(2.4) end
  zwei.emit("pomodoro.done", was)
  if o.notify then
    zwei.notify {
      title = was == "work" and "Focus complete" or "Break over",
      sound = "",
      body = "Next: " .. PHASES[nxt] .. " · " .. time.fmt(length(nxt), "long"),
    }
  end
  local snd = was == "work" and o.sound.focus_end or o.sound.break_end
  if snd ~= "" then zwei.audio.play(snd, { volume = o.sound.volume }) end
  local auto = (nxt == "work" and o.auto.focus) or (nxt ~= "work" and o.auto.breaks)
  if o.overtime == "count" and not auto then return render() end
  drop()
  S.phase, S.over = nxt, false
  if auto then
    M.start()
  else
    persist()
    render()
  end
end

local function set_goal()
  local goal =
    zwei.ask("Focus goal", { default = S.goal, placeholder = "What do you want to finish?", ok = "Set Goal" })
  if goal == nil then return end
  goal = zwei.str.oneline(goal, 80)
  S.goal = goal ~= "" and goal or nil
  persist()
  render()
end

local function toggle_title()
  if S.over then return "Start " .. PHASES[next_phase()] end
  if running() then return "Pause" end
  return paused() and "Resume" or "Start " .. PHASES[S.phase]
end

local function glyph(s, cx, cy)
  if not s.active then
    gfx.poly("fill", cx - 1.6, cy - 3, cx + 3, cy, cx - 1.6, cy + 3)
  elseif not s.running then
    gfx.rect("fill", cx - 2.4, cy - 2.6, 1.7, 5.2, 0.7)
    gfx.rect("fill", cx + 0.7, cy - 2.6, 1.7, 5.2, 0.7)
  elseif s.phase ~= "work" then
    gfx.circle("fill", cx, cy, 1.6)
  end
end

local function draw(w, h, it)
  local s = it.s
  local cx, cy, r = w / 2, h / 2, 7
  local col = s.over and "orange" or ((s.color and s.active) and TINT[s.phase] or "text")
  local p = it.pulse
  if p then
    local k = math.sin(p * math.pi * 3) ^ 2 * (1 - p)
    gfx.color(col, 0.45 * k)
    gfx.circle("fill", cx, cy, r + 1.2 * k)
  end
  if s.style == "pie" then
    gfx.width(1.4)
    gfx.color(col, s.active and 1 or 0.9)
    gfx.circle("line", cx, cy, r)
    if s.frac > 0 then
      gfx.arc("fill", cx, cy, r - 2.2, -math.pi / 2, -math.pi / 2 + math.pi * 2 * math.min(s.frac, 0.9999))
    end
    if not s.running then glyph(s, cx, cy) end
  else
    gfx.ring(
      cx,
      cy,
      r,
      s.frac,
      { width = s.active and 2.2 or 1.5, color = col, track = { "text", s.active and 0.28 or 1 } }
    )
    gfx.color(col)
    glyph(s, cx, cy)
  end
end

local function phase_items()
  local out = {}
  for _, p in ipairs(ORDER) do
    out[#out + 1] =
      { PHASES[p], checked = S.phase == p, detail = time.fmt(length(p), "long"), run = function() M.start(p) end }
  end
  return out
end

local function menu()
  local goal, done = opt().goal, S.day == today() and S.done or 0
  return {
    { header = summary() },
    { toggle_title(), icon = S.live and "symbol:pause.fill" or "symbol:play.fill", run = M.toggle },
    { "Skip to " .. PHASES[next_phase()], icon = "symbol:forward.end.fill", run = M.skip },
    {
      "Add " .. time.fmt(opt().extend, "long"),
      icon = "symbol:plus",
      disabled = S.over,
      run = function() M.extend() end,
    },
    { "Reset", icon = "symbol:arrow.counterclockwise", run = M.reset, disabled = not active() and S.round == 0 },
    "-",
    {
      "Focus Length",
      slider = function() return length("work") / 60 end,
      min = 5,
      max = 90,
      step = 5,
      icon = "symbol:timer",
      on = function(v) zwei.option.set("pomodoro.work", math.floor(v) .. "m") end,
    },
    "-",
    { "Phase", icon = "symbol:circle.dashed", items = phase_items },
    { "Set Focus Goal…", icon = "symbol:target", detail = S.goal, run = set_goal },
    { "Today", icon = "symbol:checkmark.circle", detail = done .. " of " .. goal .. " sessions" },
    { "Start Breaks Automatically", toggle = "pomodoro.auto.breaks" },
    { "Start Focus Automatically", toggle = "pomodoro.auto.focus" },
    "-",
    { "Pomodoro Settings…", icon = "symbol:gearshape", run = function() zwei.settings.open("pomodoro") end },
  }
end

local Panel = { title = "Pomodoro", icon = "symbol:timer", size = { 340, nil } }

function Panel:load()
  panels[self] = true
  panel_clock()
end
function Panel:close()
  panels[self] = nil
  panel_clock()
end
function Panel:keypressed(key, event)
  if key ~= "enter" then return false end
  if not event["repeat"] then M.toggle() end
  return true
end

local function minutes(phase)
  local key = "pomodoro." .. phase
  return ui.option(key, {
    bind = false,
    value = length(phase),
    on = function(secs)
      if not valid_length(secs) then
        local err = type(secs) == "number" and secs > MAX_LENGTH and "Duration is too long"
          or "Enter a duration of at least 1 second"
        return zwei.toast(err, { kind = "warn" })
      end
      zwei.option.set(key, math.floor(secs + 0.5))
    end,
  })
end

local function dial(w, h)
  local l = remaining()
  local tint = l < 0 and "orange" or TINT[S.phase]
  local cx, cy, r = w / 2, h / 2, math.min(w, h) / 2 - 6
  gfx.ring(cx, cy, r, frac(), { width = 8, color = tint, track = { "text", 0.08 } })
  gfx.color("text")
  gfx.font(24, "semibold", "rounded")
  gfx.text(fmt(l), 0, cy - 2, { w = w, align = "center", valign = "middle" })
  gfx.color("dim")
  gfx.font(11, "medium")
  gfx.text(
    running() and PHASES[S.phase]:upper() or (active() and "PAUSED" or "READY"),
    0,
    cy + 19,
    { w = w, align = "center", valign = "middle" }
  )
end

local function dots(w, h)
  local goal, done = opt().goal, S.day == today() and S.done or 0
  local gap = math.min(16, (w - 8) / goal)
  for i = 1, goal do
    local x = 5 + (i - 1) * gap
    if i <= done then
      gfx.color(TINT.work)
      gfx.circle("fill", x, h / 2, 4.5)
    else
      gfx.color("text", 0.14)
      gfx.circle("fill", x, h / 2, 4.5)
    end
  end
end

function Panel:ui()
  local done = S.day == today() and S.done or 0
  local ends = S.live and time.stamp(S.cd.ends, "time")
  local names = {}
  for i, p in ipairs(ORDER) do
    names[i] = PHASES[p]
  end
  return ui.col {
    pad = 18,
    gap = 14,
    align = "fill",
    ui.row {
      align = "center",
      gap = 18,
      ui.canvas { w = 116, h = 116, draw = dial },
      ui.col {
        gap = 4,
        ui.text { PHASES[S.phase], style = "title" },
        ui.text { "Round " .. round() .. " of " .. opt().cadence, color = "dim" },
        ui.text {
          S.over and "Complete"
            or ends and ("Ends at " .. ends)
            or (active() and "Paused" or time.fmt(length(S.phase), "long")),
          color = "dim",
        },
      },
    },
    ui.button { S.goal or "Set Focus Goal…", icon = "symbol:target", on = set_goal },
    ui.row {
      gap = 6,
      wrap = true,
      ui.button {
        toggle_title(),
        style = "primary",
        icon = S.live and "symbol:pause.fill" or "symbol:play.fill",
        on = M.toggle,
      },
      ui.button { "", icon = "symbol:forward.end.fill", style = "glass", tip = "Skip", on = M.skip },
      ui.button { "", icon = "symbol:plus", style = "glass", tip = "Add time", on = function() M.extend() end },
      ui.button { "", icon = "symbol:arrow.counterclockwise", style = "glass", tip = "Reset", on = M.reset },
    },
    ui.segmented {
      choices = names,
      value = PHASES[S.phase],
      on = function(v)
        for _, p in ipairs(ORDER) do
          if PHASES[p] == v then return select_phase(p) end
        end
      end,
    },
    ui.glass {
      pad = 12,
      gap = 8,
      align = "fill",
      ui.row {
        ui.text { "Today", style = "headline" },
        ui.spacer { grow = true },
        ui.text {
          done .. " of " .. opt().goal .. " · " .. time.fmt(done > 0 and S.seconds or 0, "long"),
          color = "dim",
        },
      },
      ui.canvas { h = 14, draw = dots },
    },
    minutes("work"),
    minutes(S.phase == "long" and "long" or "short"),
    ui.option("pomodoro.auto.breaks"),
  }
end

M.spec = {
  name = "pomodoro",
  title = "Pomodoro",
  icon = "symbol:timer",
  order = 41,
  needs = { "host" },
  options = {
    { "work", LENGTHS.work, type = "duration", title = "Focus", group = "Durations" },
    { "short", LENGTHS.short, type = "duration", title = "Short Break", group = "Durations" },
    { "long", LENGTHS.long, type = "duration", title = "Long Break", group = "Durations" },
    { "cadence", 4, min = 1, max = 12, title = "Long Break Every", unit = "sessions", group = "Durations" },
    { "extend", "5m", type = "duration", title = "Extend By", group = "Durations" },
    { "goal", 8, min = 1, max = 24, title = "Daily Goal", unit = "sessions", group = "Durations" },
    { "auto.breaks", true, title = "Start Breaks Automatically", group = "Flow" },
    { "auto.focus", false, title = "Start Focus Automatically", group = "Flow" },
    { "overtime", "stop", choices = { "stop", "count" }, title = "When Time Runs Out", group = "Flow" },
    { "strict", false, title = "Strict Focus", group = "Flow" },
    { "pause_on_sleep", false, title = "Pause Focus When Mac Sleeps", group = "Flow" },
    { "notify", true, title = "Notifications", group = "Alerts" },
    { "sound.focus_end", "Glass", type = "sound", title = "Focus End Sound", group = "Alerts" },
    { "sound.break_end", "Ping", type = "sound", title = "Break End Sound", group = "Alerts" },
    { "sound.volume", 0.7, type = "number", min = 0, max = 1, step = 0.05, title = "Volume", group = "Alerts" },
    { "with.caffeine", false, title = "Keep Mac Awake During Focus", group = "Integrations" },
    { "with.media", "none", choices = { "none", "pause_breaks" }, title = "Music", group = "Integrations" },
    { "log", true, title = "Keep History", group = "Integrations" },
    {
      "menu.show",
      "always",
      choices = { "always", "active", "never" },
      title = "Show in Menu Bar",
      group = "Menu Bar",
    },
    {
      "menu.style",
      "ring+time",
      choices = { "ring", "pie", "time", "ring+time", "pie+time" },
      title = "Style",
      group = "Menu Bar",
    },
    { "menu.format", "{time}", title = "Title Format", group = "Menu Bar" },
    { "menu.seconds", true, title = "Show Seconds", group = "Menu Bar" },
    { "menu.tint", true, title = "Tint by Phase", group = "Menu Bar" },
    { "menu.click", "panel", choices = { "panel", "menu", "toggle" }, title = "Click", group = "Menu Bar" },
  },
  bar = {
    id = "pomodoro",
    order = 90,
    show = "pomodoro.menu.show",
    draw = draw,
    menu = menu,
    panel = Panel,
    fps = 30,
    state = function()
      local o = opt().menu
      local style = o.style
      local shape = style:match("^(%a+)")
      return {
        active = active(),
        running = running(),
        phase = S.phase,
        over = remaining() < 0,
        color = o.tint,
        style = shape,
        w = shape ~= "time" and 20 or 0,
        frac = math.floor(frac() * 240 + 0.5) / 240,
        title = (style:find("time") and (active() or shape == "time")) and title() or nil,
        tooltip = summary(),
        every = running() and 1 or nil,
      }
    end,
    click = function()
      local c = opt().menu.click
      if c == "toggle" then
        M.toggle()
      else
        return c
      end
    end,
    scroll = function(dy) M.extend(dy > 0 and 60 or -60) end,
  },
  hotkeys = {
    { "toggle", "", title = "Start or Pause", run = function() M.toggle() end },
    { "skip", "", title = "Skip Phase", run = function() M.skip() end },
  },
  commands = {
    {
      "Pomodoro",
      icon = "symbol:timer",
      keywords = { "pomo", "focus", "timer" },
      state = summary,
      view = function() return Panel end,
    },
    {
      "Start Focus",
      icon = "symbol:play.fill",
      keywords = { "pomo", "focus" },
      when = function() return not S.live end,
      run = function(_, args)
        local secs = args and args.secs
        if secs and not valid_length(secs) then zwei.fail("Choose a focus time of at least one second") end
        if S.phase == "work" and paused() and not secs then
          M.start()
        else
          M.start("work", secs, args and args.goal)
        end
      end,
    },
    { "Set Focus Goal…", icon = "symbol:target", keywords = { "pomo", "pomodoro" }, run = set_goal },
    {
      "Pause Pomodoro",
      icon = "symbol:pause.fill",
      keywords = { "pomo" },
      when = function() return S.live end,
      run = M.pause,
    },
    {
      "Start Break",
      icon = "symbol:cup.and.saucer",
      keywords = { "pomo", "break" },
      run = function() M.start("short") end,
    },
    { "Skip Pomodoro Phase", icon = "symbol:forward.end.fill", keywords = { "pomo" }, run = M.skip },
  },
  setup = function()
    zwei.option.watch("pomodoro", function()
      reconcile()
      render()
    end)
    if S.day ~= today() then
      S.day, S.done, S.seconds = today(), 0, 0
    elseif not saved.seconds then
      S.seconds = S.done * length("work")
    end
    S.cd = make()
    S.over = S.cd and (S.over or S.cd.done == true) or false
    S.live = running() and not S.over
    reconcile()
    zwei.on("sys.sleep", function()
      if S.phase == "work" and opt().pause_on_sleep then M.pause(true) end
    end)
    zwei.on("sys.wake", render)
    zwei.on("sys.clock", render)
  end,
  teardown = function() awake(false) end,
}

return M.spec
