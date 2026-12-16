local NAME <const> = "example_estimate_panel"
local ICON <const> = "symbol:calculator"
local ui <const> = zwei.ui

local Panel = { title = "Estimate Panel", icon = ICON, size = { 400, 236 } }

function Panel:load()
  self.hours = 1
  self.rate = zwei.opt[NAME].rate
end

function Panel:ui()
  local total = string.format("%.2f", self.hours * self.rate)
  return ui.col {
    pad = 20,
    gap = 12,
    align = "fill",
    ui.stepper { "Hours", bind = { self, "hours" }, min = 0, max = 1000, step = 0.5 },
    ui.stepper { "Hourly Rate", bind = { self, "rate" }, min = 0, max = 10000, step = 5 },
    ui.text { "Total " .. total, style = "title" },
    ui.button { "Copy Total", icon = "symbol:doc.on.doc", on = function() zwei.clip.set(total) end },
  }
end

---@type zwei.Package
return {
  name = NAME,
  title = "Estimate Panel",
  icon = ICON,
  options = { { "rate", 100, type = "number", min = 0, max = 10000, title = "Default Hourly Rate" } },
  commands = { { "Open Estimate Panel", icon = ICON, view = Panel } },
}
