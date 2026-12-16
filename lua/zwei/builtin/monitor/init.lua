local gfx, ui = zwei.gfx, zwei.ui
local battery <const> = require "zwei.builtin.monitor.battery"
local focus <const> = require "zwei.builtin.monitor.focus"
local LEN <const> = 30
local H = { cpu = {}, mem = {}, rx = {}, tx = {} }
local now, seq = {}, 0

local function opt() return zwei.opt.monitor end

local function push(list, v)
  list[#list + 1] = v or 0
  if #list > LEN then table.remove(list, 1) end
end

local last = -math.huge

local function sample()
  local t = zwei.time.now()
  if t - last < zwei.opt.monitor.interval * 0.8 then return end
  last = t
  now = zwei.bar.stats()
  seq = seq + 1
  for k, list in pairs(H) do
    push(list, now[k])
  end
end

local function rate(n) return (zwei.str.bytes(n):gsub(" ", ""):gsub("(%a)B$", "%1")) end

local function pct(v) return string.format("%d%%", math.floor((v or 0) * 100 + 0.5)) end

local function area(list, x, y, w, h, top)
  top = top or 1
  local pts, n = { x + w, y + h }, #list
  for i = 1, n do
    pts[#pts + 1] = x + w * (LEN - n + i - 1) / (LEN - 1)
    pts[#pts + 1] = y + h - math.min(1, list[i] / top) * h
  end
  pts[#pts + 1] = x + w * (LEN - n) / (LEN - 1)
  pts[#pts + 1] = y + h
  if n > 1 then gfx.poly("fill", table.unpack(pts)) end
end

local function peak(list)
  local m = 1024
  for _, v in ipairs(list) do
    m = math.max(m, v)
  end
  return m
end

local function draw(w, h, it)
  local style, cy = it.s.style, h / 2
  if style == "net" then
    gfx.color("text")
    gfx.font(9, "semibold", "mono")
    gfx.text("↑" .. rate(now.tx), 0, cy - 5, { w = w - 1, align = "right", valign = "middle" })
    gfx.text("↓" .. rate(now.rx), 0, cy + 5, { w = w - 1, align = "right", valign = "middle" })
    return
  end
  local gw = style == "cpu+mem" and w - 8 or w - 2
  gfx.color("text", 0.35)
  gfx.width(1)
  gfx.rect("line", 1.5, cy - 7.5, gw - 1, 15, 3)
  gfx.push()
  gfx.clip(2, cy - 7, gw - 2, 14, 2.5)
  gfx.color("text")
  area(H.cpu, 2, cy - 7, gw - 2, 14)
  gfx.pop()
  if style == "cpu+mem" then
    local m = now.mem or 0
    gfx.color("text", 0.3)
    gfx.rect("fill", w - 5, cy - 7.5, 4, 15, 1.5)
    gfx.color("text")
    gfx.rect("fill", w - 5, cy + 7.5 - 15 * m, 4, 15 * m, 1.5)
  end
end

local function chart(list, color, top, label)
  return ui.col {
    gap = 4,
    pad = { 2, 14 },
    ui.text { label, style = "caption", color = "dim" },
    ui.canvas {
      w = 240,
      h = 44,
      draw = function(w, h)
        gfx.color("text", 0.06)
        gfx.rect("fill", 0, 0, w, h, 6)
        gfx.clip(0, 0, w, h, 6)
        gfx.color(color, 0.85)
        area(list, 0, 2, w, h - 2, top)
      end,
    },
  }
end

local function top()
  local process = require "zwei.builtin.system.processes"
  local out = {}
  local list, err = zwei.proc.top(opt().processes)
  if err then out[1] = { "Could not read processes", disabled = err } end
  for i, p in ipairs(list) do
    out[i] = {
      p.name,
      detail = string.format("%d · %.1f%% · %s", p.pid, p.cpu, zwei.str.bytes(p.mem)),
      items = {
        { "Quit", icon = "symbol:xmark.circle", run = function() process.quit(p) end },
        { "Force Quit", icon = "symbol:bolt.circle", run = function() process.quit(p, true) end },
      },
    }
  end
  out[#out + 1] = "-"
  out[#out + 1] = {
    "Search All Processes…",
    icon = "symbol:magnifyingglass",
    run = function()
      zwei.show()
      process.open()
    end,
  }
  return out
end

return {
  name = "monitor",
  title = "Status Items",
  icon = "symbol:waveform.path.ecg",
  order = 61,
  summary = "CPU, memory, network, battery and Focus in the menu bar",
  needs = { "host" },
  options = {
    { "style", "cpu+mem", choices = { "cpu", "cpu+mem", "net", "text" }, title = "Show", group = "System Monitor" },
    { "interval", 2, min = 1, max = 10, unit = "s", title = "Update Every", group = "System Monitor" },
    { "processes", 8, min = 1, max = 20, title = "Top Processes", group = "System Monitor" },
    battery.option,
    battery.unit,
    focus.option,
    focus.name,
  },
  bar = {
    {
      id = "monitor",
      name = "System Monitor",
      order = 20,
      default = false,
      draw = draw,
      every = function() return opt().interval end,
      state = function()
        sample()
        local style = opt().style
        return {
          style = style,
          rev = seq,
          w = ({ cpu = 30, ["cpu+mem"] = 36, net = 46, text = 0 })[style],
          title = style == "text" and ("CPU " .. pct(now.cpu)) or nil,
          tooltip = "CPU " .. pct(now.cpu) .. " · Memory " .. pct(now.mem),
        }
      end,
      menu = function()
        local gb = function(b) return string.format("%.1f GB", (b or 0) / 2 ^ 30) end
        local styles = {}
        for _, s in ipairs { "cpu", "cpu+mem", "net", "text" } do
          styles[#styles + 1] = {
            (s:upper():gsub("%+", " + ")),
            checked = opt().style == s,
            run = function() zwei.option.set("monitor.style", s) end,
          }
        end
        return {
          { view = function() return chart(H.cpu, "accent", 1, "CPU · " .. pct(now.cpu)) end },
          { view = function() return chart(H.rx, "green", peak(H.rx), "Network In · " .. rate(now.rx) .. "/s") end },
          "-",
          {
            "Memory",
            icon = "symbol:memorychip",
            detail = gb(now.used) .. " of " .. gb(now.total) .. " · " .. pct(now.mem),
          },
          { "Network", icon = "symbol:network", detail = "↓ " .. rate(now.rx) .. "/s  ↑ " .. rate(now.tx) .. "/s" },
          { "Top Processes", icon = "symbol:list.number", items = top },
          "-",
          { "Show", items = styles },
          {
            "Open Activity Monitor",
            icon = "symbol:gauge.with.dots.needle.33percent",
            run = function() zwei.app.open("com.apple.ActivityMonitor") end,
          },
        }
      end,
    },
    battery.bar,
    focus.bar,
  },
}
