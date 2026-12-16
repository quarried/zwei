local g <const> = _zwei_gfx
local N <const> = _zwei_native

local M = setmetatable({}, { __index = g })

local default <const> = { 13 }
local font = default
local fonts = {}

function M._frame(x, y)
  font = default
  if #fonts > 0 then fonts = {} end
  g.pointer(x or -1e9, y or -1e9)
end

function M.font(size, weight, design)
  font = { size, weight, design }
  g.font(size, weight, design)
end

function M.push()
  fonts[#fonts + 1] = font
  g.push()
end

function M.pop()
  font = table.remove(fonts) or default
  g.pop()
end

function M.with(fn, ...)
  M.push()
  local ok, err = pcall(fn, ...)
  M.pop()
  if not ok then error(err, 0) end
end

function M.linear(from, to, angle) return { kind = "linear", from = from, to = to, angle = angle or 90 } end
function M.radial(from, to, x, y) return { kind = "radial", from = from, to = to, x = x or 0.5, y = y or 0.5 } end

local Path = {}
Path.__index = Path

local function put(p, ...)
  local n = #p
  for i = 1, select("#", ...) do
    p[n + i] = select(i, ...)
  end
  return p
end

function Path:move(x, y) return put(self, 0, x, y) end
function Path:line(x, y) return put(self, 1, x, y) end
function Path:curve(cx1, cy1, cx2, cy2, x, y) return put(self, 2, cx1, cy1, cx2, cy2, x, y) end
function Path:quad(cx, cy, x, y) return put(self, 3, cx, cy, x, y) end
function Path:close() return put(self, 4) end
function Path:arc(cx, cy, r, a1, a2) return put(self, 5, cx, cy, r, a1, a2) end
function Path:rect(x, y, w, h, r) return put(self, 6, x, y, w, h, r or 0) end
function Path:circle(cx, cy, r) return put(self, 7, cx, cy, r) end

function Path:poly(...)
  local p = { ... }
  self:move(p[1], p[2])
  for i = 3, #p - 1, 2 do
    self:line(p[i], p[i + 1])
  end
  return self:close()
end

function M.path() return setmetatable({}, Path) end

function M.draw(mode, p, x, y, s) g.path(mode, p, x, y, s) end

local cache, cached = {}, 0
zwei.option.watch("appearance", function()
  cache, cached = {}, 0
end)

function M.measure(text, w, f)
  text = tostring(text)
  local font = f or font
  local key = table.concat({ font[1] or 13, font[2] or "", font[3] or "", w or 0, text }, "\31")
  local hit = cache[key]
  if not hit then
    hit = N.host("text.measure", {
      text = text,
      w = w,
      size = type(font[1]) == "number" and font[1] or nil,
      style = type(font[1]) == "string" and font[1] or nil,
      weight = font[2],
      design = font[3],
    })
    if not hit then return #text * 7, 16 end
    if #text > 4096 then return hit.w, hit.h end
    if cached >= 1024 then
      cache, cached = {}, 0
    end
    cache[key], cached = hit, cached + 1
  end
  return hit.w, hit.h
end

function M.grid(x, y, w, h, cols, rows, gap)
  gap = gap or 0
  local cw, ch = (w - gap * (cols - 1)) / cols, (h - gap * (rows - 1)) / rows
  local i = 0
  return function()
    i = i + 1
    if i > cols * rows then return nil end
    local col, row = (i - 1) % cols + 1, (i - 1) // cols + 1
    return i, col, row, x + (col - 1) * (cw + gap), y + (row - 1) * (ch + gap), cw, ch
  end
end

function M.fit(w, h, bw, bh)
  local s = math.min(bw / w, bh / h)
  return s, (bw - w * s) / 2, (bh - h * s) / 2
end

function M.redraw() N.host("ui.redraw", {}) end

function M.ring(x, y, r, frac, o)
  o = o or {}
  local width = o.width or math.max(3, r * 0.14)
  M.push()
  g.width(width)
  g.cap("round")
  g.color(o.track or "fill")
  g.circle("line", x, y, r)
  if frac > 0 then
    g.color(o.color or "accent")
    local a = -math.pi / 2
    g.arc("line", x, y, r, a, a + math.pi * 2 * math.min(frac, 0.9999))
  end
  M.pop()
end

return M
