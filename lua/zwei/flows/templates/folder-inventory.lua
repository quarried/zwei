local flow = require "zwei.flow"
local f = flow.new {
  name = "Inventory a Folder",
  icon = "folder",
  summary = "Lists the largest files in a chosen folder without changing them",
}

local start = f:command { "Inventory a Folder" }
local folder = f:choosefile { "Choose a folder", folder = true }
local files = f:ls {}
local info = f:stat {}
local files_only = f:lua {
  function(entries)
    return zwei.tbl.filter(entries, function(entry) return not entry.dir end)
  end,
}
local ranked = f:sort { by = "size", desc = true }
local found = f:when { "#input > 0" }
local largest = f:slice { 1, 10 }
local rows = f:map { "{input.name} · {input.size} bytes" }
local show = f:show { "Largest Files" }
local notice = f:toast { "No files in this folder" }

f:wire(start, folder, files, info, files_only, ranked, found, largest, rows, show)
f:wire(found.no, notice)

return f

--[[ zwei:layout
start 80 140
folder 330 140
files 580 140
info 830 140
files_only 1080 140
ranked 1330 140
found 1580 140
largest 1830 140
rows 2080 140
show 2330 140
notice 1830 280
]]
