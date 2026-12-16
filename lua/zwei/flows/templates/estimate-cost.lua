local flow = require "zwei.flow"
local f = flow.new {
  name = "Estimate Project Cost",
  icon = "function",
  summary = "Calculates a quote from hours, a rate and an optional 15 percent buffer",
}

local start = f:command { "Estimate Project Cost" }
local quote = f:form {
  "Project Cost",
  fields = { "Hours: number", "Rate: number", "Include buffer: bool" },
}
local valid = f:when { "(tonumber(input.Hours) or 0) > 0 and (tonumber(input.Rate) or -1) >= 0" }
local amount = f:math { "input.Hours * input.Rate * (input['Include buffer'] and 1.15 or 1)" }
local currency = f:number { "currency", decimals = 2 }
local show = f:largetype { "Estimated Cost: {input}" }
local invalid = f:toast { "Enter positive hours and a nonnegative rate" }

f:wire(start, quote, valid, amount, currency, show)
f:wire(valid.no, invalid)

return f

--[[ zwei:layout
start 80 140
quote 330 140
valid 580 140
amount 830 140
currency 1080 140
show 1330 140
invalid 830 280
]]
