local game, gfx = zwei.game, zwei.gfx
local core <const> = require "zwei.builtin.games.chesscore"

local P <const>, N <const>, B <const>, R <const>, Q <const>, K <const> = 1, 2, 3, 4, 5, 6

local Ch = game.new {
  id = "chess",
  module = "zwei.builtin.games.chess",
  title = "Chess",
  icon = "symbol:crown",
  flip = true,
  panel = 132,
  firsts = { "white", "black", "alternate" },
  first = "Play As",
  board = { cols = 8, rows = 8, cell = 54, gap = 0, pad = 14 },
  levels = {
    easy = { depth = 1, noise = 220 },
    medium = { depth = 4, budget = 0.8 },
    hard = { depth = 64, budget = 2.5 },
  },
  looks = {
    glass = { light = { "text", 0.05 }, dark = { "accent", 0.3 }, white = "#fbfbf8", black = "#28282c" },
    wood = { light = "#eed7b2", dark = "#b7865a", board = "#6e4b2f", white = "#fffaf0", black = "#2a1d14" },
    slate = { light = "#e2e8ec", dark = "#8ba2af", board = "none", white = "#ffffff", black = "#1f2a33" },
    night = { light = "#3b404c", dark = "#272b34", board = "#1b1e24", white = "#e9e9ee", black = "#0d0e11" },
  },
}

local function ui(m) return ((m >> 14) & 7) * 10000 + core.cell(m & 127) * 100 + core.cell((m >> 7) & 127) end

local function state(pos, keys)
  local b = {}
  for i = 1, 64 do
    b[i] = pos.b[core.sq(i)]
  end
  local fen = pos:fen()
  keys[#keys + 1] = fen:match("^%S+ %S+ %S+ %S+")
  return { b = b, turn = pos.side, fen = fen, half = pos.half, keys = keys }
end

local cache = setmetatable({}, { __mode = "k" })

local function info(s)
  local hit = cache[s]
  if hit then return hit end
  local pos = core.load(s.fen)
  local legal = pos:legal()
  local moves, map = {}, {}
  for i, m in ipairs(legal) do
    moves[i] = ui(m)
    map[moves[i]] = m
  end
  hit = { pos = pos, legal = legal, moves = moves, map = map, check = pos:check() }
  cache[s] = hit
  return hit
end

function Ch.start() return state(core.load(core.START), {}) end
function Ch.from(fen) return state(core.load(fen), {}) end
function Ch.at(s, i) return s.b[i] end
function Ch.side(m) return m == 1 and "White" or "Black" end
function Ch.moves(s) return info(s).moves end
function Ch.cells(m) return { m % 10000 // 100, m % 100 } end

function Ch.play(s, m)
  local pos = core.load(s.fen)
  pos:make(info(s).map[m] or error("illegal move " .. tostring(m)))
  local keys = {}
  if pos.half > 0 then table.move(s.keys, 1, #s.keys, 1, keys) end
  return state(pos, keys)
end

local function repeats(s)
  local key, n = s.keys[#s.keys], 0
  for _, k in ipairs(s.keys) do
    if k == key then n = n + 1 end
  end
  return n
end

function Ch.winner(s)
  local i = info(s)
  if #i.legal == 0 then return i.check and -s.turn or 0 end
  if s.half >= 100 or repeats(s) >= 3 or i.pos:insufficient() then return 0 end
end

function Ch.reason(s)
  local i = info(s)
  if #i.legal == 0 then return i.check and "Checkmate" or "Stalemate" end
  if s.half >= 100 then return "Fifty-move rule" end
  if repeats(s) >= 3 then return "Threefold repetition" end
  if i.pos:insufficient() then return "Insufficient material" end
end

function Ch.status(s) return info(s).check and "Check" or nil end

function Ch.alert(s)
  if not info(s).check then return nil end
  for i = 1, 64 do
    if s.b[i] == K * s.turn then return i end
  end
end

function Ch.notation(s, m)
  local i = info(s)
  return i.pos:san(i.map[m], i.legal)
end

function Ch.actions(s, log)
  local moves = {}
  for i, move in ipairs(log) do
    if i % 2 == 1 then moves[#moves + 1] = (i + 1) // 2 .. "." end
    moves[#moves + 1] = move
  end
  return {
    {
      "Copy Moves",
      icon = "symbol:list.number",
      disabled = #log == 0,
      run = function() zwei.clip.copy(table.concat(moves, " "), { toast = "Chess moves" }) end,
    },
    {
      "Copy Position as FEN",
      icon = "symbol:square.grid.3x3",
      run = function() zwei.clip.copy(s.fen, { toast = "Chess position" }) end,
    },
  }
end

function Ch.pick(s, i, sel)
  if sel then
    local found = {}
    for _, m in ipairs(Ch.moves(s)) do
      if m % 10000 // 100 == sel and m % 100 == i then found[#found + 1] = m end
    end
    if #found > 1 then
      table.sort(found, function(a, b) return a > b end)
      return { choose = found }
    end
    if found[1] then return found[1] end
  end
  if s.b[i] * s.turn > 0 then return { select = i } end
end

Ch.choose_keys = { q = 1, r = 2, b = 3, n = 4 }

function Ch.choice(s, m, x, y, size, L) Ch.piece(m // 10000 * s.turn, x, y, size, 1, L) end

function Ch.targets(s, sel)
  local out = {}
  for _, m in ipairs(Ch.moves(s)) do
    if m % 10000 // 100 == sel then out[#out + 1] = m % 100 end
  end
  return out
end

function Ch.work(a)
  local s = a.state
  local pos = core.load(s.fen)
  for k = 1, #s.keys - 1 do
    pos:remember(core.load(s.keys[k]).hash)
  end
  local m, stats = pos:think { budget = a.budget, depth = a.depth, noise = a.noise }
  if a.info then return { m and ui(m), stats } end
  return m and ui(m)
end

function Ch.tile(i, x, y, w, h, _, flip)
  local r, c = (i - 1) // 8, (i - 1) % 8
  gfx.color((r + c) % 2 == 0 and "light" or "dark")
  gfx.rect("fill", x, y, w, h)
  gfx.font(9, "semibold")
  gfx.color((r + c) % 2 == 0 and "dark" or "light")
  if c == (flip and 7 or 0) then gfx.text(tostring(8 - r), x + 3, y + 2) end
  if r == (flip and 0 or 7) then gfx.text(string.char(97 + c), x, y + h - 13, { w = w - 3, align = "right" }) end
end

local SHAPES <const> = {
  [P] = function(p)
    p:poly(34, 80, 66, 80, 58, 57, 42, 57)
    p:rect(38, 51, 24, 8, 3)
    p:circle(50, 39, 13)
  end,
  [R] = function(p)
    p:poly(33, 80, 67, 80, 62, 44, 38, 44)
    p:rect(30, 34, 40, 12, 2)
    p:rect(30, 22, 10, 14, 1.5)
    p:rect(45, 22, 10, 14, 1.5)
    p:rect(60, 22, 10, 14, 1.5)
  end,
  [N] = function(p)
    p:poly(
      32,
      80,
      68,
      80,
      68,
      62,
      66,
      46,
      60,
      32,
      53,
      24,
      50,
      14,
      45,
      22,
      36,
      27,
      28,
      37,
      23,
      48,
      28,
      55,
      37,
      52,
      44,
      50,
      40,
      61,
      34,
      70
    )
  end,
  [B] = function(p)
    p:poly(36, 80, 64, 80, 57, 58, 43, 58)
    p:rect(38, 53, 24, 7, 3)
    p:circle(50, 37, 15)
    p:circle(50, 17, 5)
  end,
  [Q] = function(p)
    p:poly(34, 80, 66, 80, 59, 48, 41, 48)
    p:poly(30, 50, 70, 50, 77, 24, 65, 37, 61, 17, 55, 35, 50, 13, 45, 35, 39, 17, 35, 37, 23, 24)
    for _, t in ipairs { { 23, 22 }, { 39, 15 }, { 50, 11 }, { 61, 15 }, { 77, 22 } } do
      p:circle(t[1], t[2], 4)
    end
  end,
  [K] = function(p)
    p:poly(34, 80, 66, 80, 60, 46, 40, 46)
    p:rect(33, 38, 34, 10, 4)
    p:circle(50, 34, 12)
    p:rect(47, 8, 6, 22, 1.5)
    p:rect(40, 13, 20, 6, 1.5)
  end,
}

function Ch.piece(mark, x, y, size, t)
  if mark == 0 then return end
  local white = mark > 0
  local s = size / 100 * (0.85 + 0.15 * t)
  gfx.push()
  gfx.move(x - 50 * s, y - 52 * s)
  gfx.scale(s)
  gfx.alpha(math.min(1, t * 1.5))
  local base = gfx.path():rect(22, 80, 56, 10, 4)
  SHAPES[math.abs(mark)](base)
  gfx.shadow(3 / s, 0, 1.5 / s, 0, 0, 0, 0.28)
  gfx.color(white and "white" or "black")
  gfx.draw("fill", base)
  gfx.shadow()
  gfx.width(2.2)
  gfx.join("round")
  gfx.color(white and { 0, 0, 0, 0.55 } or { 1, 1, 1, 0.22 })
  gfx.draw("line", base)
  local kind = math.abs(mark)
  gfx.color(white and { 0, 0, 0, 0.6 } or { 1, 1, 1, 0.55 })
  if kind == N then gfx.circle("fill", 43, 34, 2.6) end
  if kind == B then
    gfx.width(2.6)
    gfx.cap("round")
    gfx.line(55, 30, 47, 40)
  end
  gfx.pop()
end

return Ch
