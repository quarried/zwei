local N <const> = _zwei_native
local M = {}
function M.pos()
  local p = N.host("mouse.pos", {}) or {}
  return p.x, p.y
end
function M.move(x, y) return N.host("mouse.move", { x = x, y = y }) end
function M.click(x, y, button, clicks)
  if button == nil then button = 1 end
  if clicks == nil then clicks = 1 end
  if button ~= 1 and button ~= 2 and button ~= 3 then return false end
  if type(clicks) ~= "number" or not math.tointeger(clicks) or clicks < 1 or clicks > 32 then return false end
  if x ~= nil or y ~= nil then
    if type(x) ~= "number" or type(y) ~= "number" or not (math.abs(x) < math.huge and math.abs(y) < math.huge) then
      return false
    end
  end
  return N.host("mouse.click", { x = x, y = y, button = button, clicks = clicks })
end
function M.scroll(dx, dy) return N.host("mouse.scroll", { dx = dx or 0, dy = dy or 0 }) end
return M
