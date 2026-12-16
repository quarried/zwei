local flow = require "zwei.flow"
local f = flow.new {
  name = "Sum a CSV Amount Column",
  icon = "tablecells",
  summary = "Reads a local CSV and totals the numeric values in its Amount column",
}

local start = f:command { "Sum a CSV Amount Column" }
local file = f:choosefile { "Choose a CSV with an Amount column", types = { "csv" } }
local read = f:read {}
local csv = f:csv {}
local numeric = f:when {
  "zwei.tbl.find(input, function(row) return tonumber(row.Amount) ~= nil end) ~= nil",
}
local total = f:sum { by = "Amount" }
local decimals = f:number { "decimal", decimals = 2 }
local done = f:largetype { "Total: {input}" }
local no_amounts = f:toast { "No numeric values in the Amount column" }
local unreadable = f:toast { "Could not read the CSV" }

f:wire(start, file, read, csv, numeric, total, decimals, done)
f:wire(numeric.no, no_amounts)
f:wire(read.err, unreadable)
f:wire(csv.err, unreadable)

return f

--[[ zwei:layout
start 80 140
file 330 140
read 580 140
csv 830 140
numeric 1080 140
total 1330 140
decimals 1580 140
done 1830 140
no_amounts 1330 280
unreadable 1080 280
]]
