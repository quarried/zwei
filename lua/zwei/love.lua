local gfx <const> = require "zwei.gfx"

local graphics = {
  setColor = gfx.color,
  setLineWidth = gfx.width,
  setFont = gfx.font,
  push = gfx.push,
  pop = gfx.pop,
  translate = gfx.move,
  rotate = gfx.rotate,
  scale = gfx.scale,
  rectangle = gfx.rect,
  circle = gfx.circle,
  ellipse = gfx.ellipse,
  arc = gfx.arc,
  polygon = gfx.poly,
  line = gfx.line,
  print = function(s, x, y) gfx.text(s, x, y) end,
  printf = function(s, x, y, w, align) gfx.text(s, x, y, { w = w, align = align }) end,
  setScissor = function(x, y, w, h)
    if x then gfx.clip(x, y, w, h) end
  end,
  getDimensions = gfx.size,
  getWidth = function() return (gfx.size()) end,
  getHeight = function() return select(2, gfx.size()) end,
}

local mouse = { getPosition = gfx.mouse }

return { graphics = graphics, mouse = mouse }
