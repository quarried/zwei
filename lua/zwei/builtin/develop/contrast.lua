local ui <const> = zwei.ui
local M = { title = "Color Contrast Checker", icon = "symbol:circle.lefthalf.filled", size = { 520 } }

local function linear(c)
  c = c / 255
  return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

local function color(r, g, b)
  if r > 255 or g > 255 or b > 255 then return end
  return {
    r,
    g,
    b,
    hex = ("#%02X%02X%02X"):format(r, g, b),
    lum = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b),
  }
end

function M.parse(s)
  if type(s) ~= "string" or #s > 48 then return end
  local hex = s:match("^%s*#?(%x+)%s*$")
  if hex then
    if #hex == 3 then hex = hex:gsub(".", "%0%0") end
    if #hex == 6 then
      local n = tonumber(hex, 16)
      return color(n >> 16, n >> 8 & 255, n & 255)
    end
    return
  end
  local r, g, b = s:lower():match("^%s*rgb%(%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*%)%s*$")
  if r then return color(tonumber(r), tonumber(g), tonumber(b)) end
end

local function ratio(a, b) return (math.max(a.lum, b.lum) + 0.05) / (math.min(a.lum, b.lum) + 0.05) end

local function adjust(fg, bg, goal)
  local best, distance
  for _, endValue in ipairs { 0, 255 } do
    local lo, hi = 1, 255
    while lo <= hi do
      local t = (lo + hi) // 2
      local function mix(v) return (v * (255 - t) + endValue * t + 127) // 255 end
      local c = color(mix(fg[1]), mix(fg[2]), mix(fg[3]))
      if ratio(c, bg) >= goal then
        if not distance or t < distance then
          best, distance = c, t
        end
        hi = t - 1
      else
        lo = t + 1
      end
    end
  end
  return best
end

function M:load(text)
  self.fg, self.bg = (M.parse(text) or {}).hex or "#32486A", "#FFFFFF"
  self.level, self.large = zwei.opt.develop.contrast_level, false
end

local function copy(value, what)
  if not zwei.clip.copy(value, { toast = what }) then zwei.toast("Couldn’t copy " .. what, { kind = "error" }) end
end

local function input(self, key, label, value)
  local function rgb() copy(("rgb(%d, %d, %d)"):format(table.unpack(value)), label .. " RGB") end
  return ui.row {
    gap = 8,
    align = "center",
    ui.text { label, w = 88 },
    ui.color { label = label .. " color", value = value and value.hex, on = function(hex) self[key] = hex end },
    ui.field {
      bind = { self, key },
      label = label .. " hex or RGB",
      mono = true,
      placeholder = "#RRGGBB or rgb(r, g, b)",
    },
    ui.button {
      "Hex",
      tip = "Copy " .. label .. " as hex",
      enabled = value ~= nil,
      on = function() copy(value.hex, label .. " hex") end,
    },
    ui.button { "RGB", tip = "Copy " .. label .. " as RGB", enabled = value ~= nil, on = rgb },
  }
end

function M:ui()
  local fg, bg = M.parse(self.fg), M.parse(self.bg)
  local target = self.level == "AAA" and (self.large and 4.5 or 7) or (self.large and 3 or 4.5)
  local r = fg and bg and ratio(fg, bg)
  local passed = r and r >= target
  local fix = r and not passed and adjust(fg, bg, target)
  local status = r and (passed and "Pass" or "Fail") .. " · " .. target .. ":1 required"
    or "Use #RGB, #RRGGBB or rgb(r, g, b)"
  local function swap()
    self.fg, self.bg = self.bg, self.fg
  end
  local function css() copy(("color: %s;\nbackground-color: %s;"):format(fg.hex, bg.hex), "CSS") end
  return ui.col {
    pad = 18,
    gap = 12,
    align = "fill",
    ui.card {
      align = "fill",
      color = r and bg.hex or "surface",
      pad = 18,
      radius = 14,
      ui.text {
        r and "Aa  The quick brown fox" or "Check both colors",
        color = r and fg.hex or "dim",
        align = "center",
        size = self.large and 24 or 16,
        h = 36,
      },
    },
    input(self, "fg", "Text", fg),
    input(self, "bg", "Background", bg),
    ui.row {
      align = "center",
      gap = 12,
      ui.segmented { choices = { "AA", "AAA" }, label = "WCAG level", bind = { self, "level" } },
      ui.toggle { "Large text", bind = { self, "large" }, tip = "18 pt or larger, or bold at 14 pt or larger" },
      ui.spacer { grow = true },
      ui.button { "Swap", icon = "symbol:arrow.up.arrow.down", on = swap },
    },
    ui.divider(),
    ui.row {
      align = "center",
      gap = 10,
      ui.text {
        r and ("%.2f:1"):format(math.floor(r * 100) / 100) or "—",
        style = "digits",
        size = 19,
        weight = "semibold",
      },
      ui.text { status, color = passed and "text" or "warn", grow = true },
      ui.button { "Copy CSS", style = "primary", enabled = r ~= nil, on = css },
    },
    r and not passed and (fix and ui.button {
      "Use " .. fix.hex .. " for text",
      icon = "symbol:wand.and.stars",
      on = function() self.fg = fix.hex end,
    } or ui.text { "Choose another background to meet this target.", color = "dim" }),
  }
end

return M
