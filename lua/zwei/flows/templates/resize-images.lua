local flow = require "zwei.flow"
local f = flow.new {
  name = "Resize Selected Images",
  icon = "photo.stack",
  summary = "Makes 1600 px copies of the images selected in Finder",
}

local trigger = f:command { "Resize Selected Images", icon = "photo.stack" }
local files = f:selection {}
local images = f:each {}
local resize = f:action { zwei.kit.preview.resize, size = 1600 }
local done = f:toast { "Created {count} resized copies" }

f:wire(trigger, files, images, resize)
f:wire(images.done, done)

return f

--[[ zwei:layout
trigger 80 140
files 360 140
images 640 140
resize 920 80
done 920 240
]]
