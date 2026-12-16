local flow = require "zwei.flow"
local f = flow.new {
  name = "Format Clipboard JSON",
  icon = "curlybraces",
  summary = "Pretty-prints clipboard JSON objects or arrays and reports invalid input",
}

local start = f:command { "Format Clipboard JSON" }
local clip = f:clipboard {}
local shape = f:when { "(input or ''):match('^%s*[%[{]') ~= nil" }
local decode = f:json {}
local encode = f:json { mode = "encode", pretty = true }
local copy = f:copy {}
local invalid = f:toast { "Copy a valid JSON object or array first" }

f:wire(start, clip, shape, decode, encode, copy)
f:wire(shape.no, invalid)
f:wire(decode.err, invalid)

return f

--[[ zwei:layout
start 80 140
clip 330 140
shape 580 140
decode 830 140
encode 1080 140
copy 1330 140
invalid 1080 280
]]
