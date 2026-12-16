local flow = require "zwei.flow"
local f = flow.new {
  name = "Copy URL Parameters as JSON",
  icon = "link.circle",
  summary = "Extracts and decodes query parameters from a clipboard URL locally",
}

local start = f:command { "Copy URL Parameters as JSON" }
local clip = f:clipboard {}
local trim = f:trim {}
local valid = f:when { "input:lower():match('^https?://[^/%s?#]') and not input:find('%s')" }
local strip_fragment = f:replace { find = "#.*$" }
local url = f:urlparse {}
local query = f:field { "query" }
local has_query = f:when { "next(input) ~= nil" }
local encode = f:json { mode = "encode" }
local copy = f:copy {}
local bad_url = f:toast { "Copy an HTTP or HTTPS URL first" }
local empty = f:toast { "This URL has no query parameters" }

f:wire(start, clip, trim, valid, strip_fragment, url, query, has_query, encode, copy)
f:wire(valid.no, bad_url)
f:wire(has_query.no, empty)

return f

--[[ zwei:layout
start 80 140
clip 330 140
trim 580 140
valid 830 140
strip_fragment 1080 140
url 1330 140
query 1580 140
has_query 1830 140
encode 2080 140
copy 2330 140
bad_url 1080 280
empty 2080 280
]]
