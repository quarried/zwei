local game, gfx = zwei.game, zwei.gfx
local LINES <const> =
  { { 1, 2, 3 }, { 4, 5, 6 }, { 7, 8, 9 }, { 1, 4, 7 }, { 2, 5, 8 }, { 3, 6, 9 }, { 1, 5, 9 }, { 3, 5, 7 } }

local T = game.new {
  id = "tictactoe",
  module = "zwei.builtin.games.tictactoe",
  title = "Tic-Tac-Toe",
  icon = "symbol:number",
  board = { cols = 3, rows = 3, cell = 96, gap = 10 },
  looks = {
    glass = { x = "accent", o = "pink" },
    ink = { x = "text", o = "dim", board = "none", tile = "surface" },
    candy = { x = "#ff6b9a", o = "#3ec5c9", tile = "fill" },
  },
}

function T.start() return { cells = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }, turn = 1 } end
function T.side(m) return m == 1 and "X" or "O" end

local ORDER <const> = { 5, 1, 3, 7, 9, 2, 4, 6, 8 }

function T.moves(s)
  local m = {}
  for _, i in ipairs(ORDER) do
    if s.cells[i] == 0 then m[#m + 1] = i end
  end
  return m
end

function T.play(s, i)
  local cells = { table.unpack(s.cells) }
  cells[i] = s.turn
  return { cells = cells, turn = -s.turn }
end

function T.winner(s)
  for _, l in ipairs(LINES) do
    local a = s.cells[l[1]]
    if a ~= 0 and a == s.cells[l[2]] and a == s.cells[l[3]] then return a, l end
  end
  for _, c in ipairs(s.cells) do
    if c == 0 then return nil end
  end
  return 0
end

function T.piece(mark, x, y, size, t)
  local r = size * 0.28
  gfx.width(size * 0.085)
  gfx.cap("round")
  if mark == 1 then
    gfx.color("x")
    local a, b = math.min(1, t * 2), math.max(0, t * 2 - 1)
    gfx.line(x - r, y - r, x - r + 2 * r * a, y - r + 2 * r * a)
    if b > 0 then gfx.line(x + r, y - r, x + r - 2 * r * b, y - r + 2 * r * b) end
  else
    gfx.color("o")
    gfx.arc("line", x, y, r, -math.pi / 2, -math.pi / 2 + math.pi * 2 * math.min(t, 0.9999))
  end
end

return T
