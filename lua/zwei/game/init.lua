local M = {}

local Game = {}
Game.__index = Game

M.levels = {
  easy = { depth = 1, noise = 0.45 },
  medium = { depth = 3, noise = 0.12 },
  hard = { depth = 9, budget = 2.5 },
}

function M.new(spec)
  spec.levels = spec.levels or M.levels
  spec.looks = spec.looks or { glass = {} }
  spec.board = spec.board or { cols = 3, rows = 3 }
  return setmetatable(spec, Game)
end

function Game.at(s, i) return s.cells[i] end
function Game.pick(_, i) return i end
function Game.same(a, b) return a == b end

function Game.legal(G, s, m)
  for _, x in ipairs(G.moves(s)) do
    if G.same(x, m) then return x end
  end
end

local Board = {}
Board.__index = Board

function M.board(o)
  return setmetatable({ cols = o.cols, rows = o.rows, cell = o.cell or 72, gap = o.gap or 8, pad = o.pad or 14 }, Board)
end

function Board:size()
  local step = self.cell + self.gap
  return self.pad * 2 + self.cols * step - self.gap, self.pad * 2 + self.rows * step - self.gap
end

function Board:pos(i) return (i - 1) % self.cols + 1, (i - 1) // self.cols + 1 end
function Board:index(col, row) return (row - 1) * self.cols + col end

function Board:rect(i)
  local col, row = self:pos(i)
  local step = self.cell + self.gap
  return self.pad + (col - 1) * step, self.pad + (row - 1) * step, self.cell, self.cell
end

function Board:center(i)
  local x, y, w, h = self:rect(i)
  return x + w / 2, y + h / 2
end

function Board:at(x, y)
  local step = self.cell + self.gap
  local cx, cy = x - self.pad, y - self.pad
  if cx < 0 or cy < 0 then return nil end
  local col, row = cx // step + 1, cy // step + 1
  if col > self.cols or row > self.rows or cx % step >= self.cell or cy % step >= self.cell then return nil end
  return self:index(col, row)
end

function M.search(o, cb)
  return zwei.worker(
    o.work and o.rules or "zwei.game.ai",
    { rules = o.rules, state = o.state, depth = o.depth, noise = o.noise, budget = o.budget },
    cb
  )
end

function M.view(G) return require("zwei.game.view")(G, M) end
function M.play(G, opts) return zwei.push(M.view(G), opts) end

return M
