local game, gfx = zwei.game, zwei.gfx
local COLS <const>, ROWS <const> = 7, 6

local C = game.new {
  id = "connect4",
  module = "zwei.builtin.games.connect4",
  title = "Connect Four",
  icon = "symbol:circle.grid.3x3.fill",
  fall = true,
  board = { cols = COLS, rows = ROWS, cell = 58, gap = 6 },
  levels = {
    easy = { depth = 2, noise = 0.3 },
    medium = { depth = 6, budget = 1 },
    hard = { depth = 42, budget = 2.5 },
  },
  looks = {
    glass = { a = "accent", b = "pink", tile = "fill" },
    classic = { a = "#e5383b", b = "#ffc300", board = "#1d4ed8", tile = "#0b2a80" },
    mono = { a = "text", b = "dim", tile = "surface", board = "none" },
  },
}

local function at(cells, col, row) return cells[(row - 1) * COLS + col] end

function C.start()
  local cells = {}
  for i = 1, COLS * ROWS do
    cells[i] = 0
  end
  return { cells = cells, turn = 1 }
end
function C.side(m) return m == 1 and "First" or "Second" end
function C.pick(_, i) return (i - 1) % COLS + 1 end
function C.digit(n) return n <= COLS and n or nil end

local ORDER <const> = { 4, 3, 5, 2, 6, 1, 7 }

function C.moves(s)
  local m = {}
  for _, col in ipairs(ORDER) do
    if at(s.cells, col, 1) == 0 then m[#m + 1] = col end
  end
  return m
end

function C.landing(s, col)
  for row = ROWS, 1, -1 do
    if at(s.cells, col, row) == 0 then return row end
  end
end

function C.cells(col, s)
  local row = s and C.landing(s, col)
  return { row and (row - 1) * COLS + col or col }
end

function C.play(s, col)
  local cells = { table.unpack(s.cells, 1, COLS * ROWS) }
  local row = C.landing(s, col)
  if row then cells[(row - 1) * COLS + col] = s.turn end
  return { cells = cells, turn = -s.turn }
end

local DIRS <const> = { { 1, 0 }, { 0, 1 }, { 1, 1 }, { 1, -1 } }

function C.winner(s)
  local full = true
  for row = 1, ROWS do
    for col = 1, COLS do
      local mark = at(s.cells, col, row)
      if mark == 0 then
        full = false
      else
        for _, d in ipairs(DIRS) do
          local line = {}
          for k = 0, 3 do
            local c, r = col + d[1] * k, row + d[2] * k
            if c < 1 or c > COLS or r < 1 or r > ROWS or at(s.cells, c, r) ~= mark then break end
            line[#line + 1] = (r - 1) * COLS + c
          end
          if #line == 4 then return mark, line end
        end
      end
    end
  end
  if full then return 0 end
end

local H1 <const> = ROWS + 1
local BOTTOM, CENTER, NEAR, COLMASK = 0, 0, 0, {}
for c = 0, COLS - 1 do
  BOTTOM = BOTTOM | 1 << (c * H1)
  COLMASK[c] = ((1 << ROWS) - 1) << (c * H1)
end
local BOARD <const> = BOTTOM * ((1 << ROWS) - 1)
CENTER = COLMASK[3]
NEAR = COLMASK[2] | COLMASK[4]
local WIN <const> = 1000

local function wins(p, mask)
  local r = (p << 1) & (p << 2) & (p << 3)
  for _, d in ipairs { H1, ROWS, H1 + 1 } do
    local x = (p << d) & (p << 2 * d)
    r = r | (x & (p << 3 * d)) | (x & (p >> d))
    x = (p >> d) & (p >> 2 * d)
    r = r | (x & (p << d)) | (x & (p >> 3 * d))
  end
  return r & (BOARD ~ mask)
end

local function pop(x)
  local n = 0
  while x ~= 0 do
    x = x & (x - 1)
    n = n + 1
  end
  return n
end

local function think(cur, mask, moves, o)
  local deadline, nodes, stop, timed = os.clock() + (o.budget or 1), 0, false, false
  local tk, td, ts, tf, tb = {}, {}, {}, {}, {}

  local function children(cur, mask, safe, first)
    local out, score = {}, {}
    for _, c in ipairs { 3, 2, 4, 1, 5, 0, 6 } do
      local mv = safe & COLMASK[c]
      if mv ~= 0 then
        local s = pop(wins(cur | mv, mask | mv)) * 4 + (c == first and 1000 or 0) - math.abs(c - 3)
        local i = #out + 1
        while i > 1 and score[i - 1] < s do
          out[i], score[i] = out[i - 1], score[i - 1]
          i = i - 1
        end
        out[i], score[i] = c, s
      end
    end
    return out
  end

  local function search(cur, mask, moves, depth, alpha, beta)
    nodes = nodes + 1
    if timed and nodes & 1023 == 0 and os.clock() > deadline then stop = true end
    if stop then return 0 end
    if moves >= COLS * ROWS then return 0 end
    local possible = (mask + BOTTOM) & BOARD
    local mine = wins(cur, mask)
    if mine & possible ~= 0 then return WIN - moves end
    local opp = cur ~ mask
    local theirs = wins(opp, mask)
    local forced = possible & theirs
    if forced ~= 0 then
      if forced & (forced - 1) ~= 0 then return -(WIN - moves - 1) end
      possible = forced
    end
    local safe = possible & ~(theirs >> 1)
    if safe == 0 then return -(WIN - moves - 1) end
    if depth <= 0 then
      local empty = BOARD & ~mask
      return 12 * (pop(mine & empty) - pop(theirs & empty))
        + 3 * (pop(cur & CENTER) - pop(opp & CENTER))
        + pop(cur & NEAR)
        - pop(opp & NEAR)
    end
    local key = cur + mask
    local slot = key % 1048573
    local first
    if tk[slot] == key then
      first = tb[slot]
      if td[slot] >= depth then
        local s, f = ts[slot], tf[slot]
        if f == 0 or (f == 1 and s >= beta) or (f == 2 and s <= alpha) then return s end
      end
    end
    local a0, top, best = alpha, -math.huge, nil
    for i, c in ipairs(children(cur, mask, safe, first)) do
      local mv = (mask + (1 << (c * H1))) & COLMASK[c] & ~mask
      local s
      if i == 1 then
        s = -search(opp, mask | mv, moves + 1, depth - 1, -beta, -alpha)
      else
        s = -search(opp, mask | mv, moves + 1, depth - 1, -alpha - 1, -alpha)
        if s > alpha and s < beta and not stop then s = -search(opp, mask | mv, moves + 1, depth - 1, -beta, -alpha) end
      end
      if stop then return 0 end
      if s > top then
        top, best = s, c
      end
      if s > alpha then alpha = s end
      if alpha >= beta then break end
    end
    tk[slot], td[slot], ts[slot], tb[slot] = key, depth, top, best
    tf[slot] = top >= beta and 1 or top <= a0 and 2 or 0
    return top
  end

  local possible = (mask + BOTTOM) & BOARD
  local legal = {}
  for _, c in ipairs { 3, 2, 4, 1, 5, 0, 6 } do
    if possible & COLMASK[c] ~= 0 then legal[#legal + 1] = c end
  end
  if #legal == 0 then return nil end
  local win = wins(cur, mask) & possible
  for _, c in ipairs(legal) do
    if win & COLMASK[c] ~= 0 then return c, { depth = 0, score = WIN } end
  end
  if o.noise and math.random() < o.noise then return legal[math.random(#legal)], { depth = 0 } end

  local best, score, reached = legal[1], 0, 0
  local start = os.clock()
  for depth = 1, math.min(o.depth or 42, COLS * ROWS - moves) do
    timed = depth > 1
    local alpha, top, found = -math.huge, -math.huge, nil
    local order = { best }
    for _, c in ipairs(legal) do
      if c ~= best then order[#order + 1] = c end
    end
    for i, c in ipairs(order) do
      local mv = (mask + (1 << (c * H1))) & COLMASK[c] & ~mask
      local s
      if i == 1 then
        s = -search(cur ~ mask, mask | mv, moves + 1, depth - 1, -math.huge, -alpha)
      else
        s = -search(cur ~ mask, mask | mv, moves + 1, depth - 1, -alpha - 1, -alpha)
        if s > alpha and not stop then s = -search(cur ~ mask, mask | mv, moves + 1, depth - 1, -math.huge, -alpha) end
      end
      if stop then break end
      if s > top then
        top, found = s, c
      end
      if s > alpha then alpha = s end
    end
    if found then
      best, score, reached = found, top, depth
    end
    if stop or math.abs(score) >= WIN - COLS * ROWS then break end
    if os.clock() - start > (o.budget or 1) * 0.45 then break end
  end
  return best, { depth = reached, score = score, nodes = nodes, secs = os.clock() - start }
end

function C.work(a)
  local s = a.state
  local cur, mask, moves = 0, 0, 0
  for col = 1, COLS do
    for row = 1, ROWS do
      local v = at(s.cells, col, row)
      if v ~= 0 then
        local bit = 1 << ((col - 1) * H1 + ROWS - row)
        mask, moves = mask | bit, moves + 1
        if v == s.turn then cur = cur | bit end
      end
    end
  end
  local c, info = think(cur, mask, moves, a)
  if a.info then return { c and c + 1, info } end
  return c and c + 1
end

function C.tile(_, x, y, w, h)
  gfx.color("tile")
  gfx.circle("fill", x + w / 2, y + h / 2, w * 0.43)
end

function C.piece(mark, x, y, size, t, _, ghost)
  local r = size * 0.4
  gfx.push()
  if ghost then gfx.alpha(0.35) end
  gfx.color(mark == 1 and "a" or "b")
  gfx.circle("fill", x, y, r)
  gfx.color(gfx.radial({ 1, 1, 1, 0.32 }, { 0, 0, 0, 0.22 }, 0.34, 0.28))
  gfx.circle("fill", x, y, r)
  gfx.color("#000000", 0.16)
  gfx.width(1.5)
  gfx.circle("line", x, y, r)
  gfx.pop()
end

return C
