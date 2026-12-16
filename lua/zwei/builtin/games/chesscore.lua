local M = {}

local P <const>, N <const>, B <const>, R <const>, Q <const>, K <const> = 1, 2, 3, 4, 5, 6
local VAL <const> = { 100, 320, 330, 500, 900, 0 }
local PH <const> = { 0, 1, 1, 2, 4, 0 }
local MATE <const>, INF <const> = 100000, 1000000
local KN <const> = { -33, -31, -18, -14, 14, 18, 31, 33 }
local KG <const> = { -17, -16, -15, -1, 1, 15, 16, 17 }
local DG <const> = { -17, -15, 15, 17 }
local OR <const> = { -16, -1, 1, 16 }
local LETTER <const> = { p = -P, n = -N, b = -B, r = -R, q = -Q, k = -K, P = P, N = N, B = B, R = R, Q = Q, K = K }
local SAN <const> = { "", "N", "B", "R", "Q", "K" }
M.P, M.N, M.B, M.R, M.Q, M.K = P, N, B, R, Q, K
M.START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

local PST <const> = {
  {
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    50,
    50,
    50,
    50,
    50,
    50,
    50,
    50,
    10,
    10,
    20,
    30,
    30,
    20,
    10,
    10,
    5,
    5,
    10,
    25,
    25,
    10,
    5,
    5,
    0,
    0,
    0,
    20,
    20,
    0,
    0,
    0,
    5,
    -5,
    -10,
    0,
    0,
    -10,
    -5,
    5,
    5,
    10,
    10,
    -20,
    -20,
    10,
    10,
    5,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
  },
  {
    -50,
    -40,
    -30,
    -30,
    -30,
    -30,
    -40,
    -50,
    -40,
    -20,
    0,
    0,
    0,
    0,
    -20,
    -40,
    -30,
    0,
    10,
    15,
    15,
    10,
    0,
    -30,
    -30,
    5,
    15,
    20,
    20,
    15,
    5,
    -30,
    -30,
    0,
    15,
    20,
    20,
    15,
    0,
    -30,
    -30,
    5,
    10,
    15,
    15,
    10,
    5,
    -30,
    -40,
    -20,
    0,
    5,
    5,
    0,
    -20,
    -40,
    -50,
    -40,
    -30,
    -30,
    -30,
    -30,
    -40,
    -50,
  },
  {
    -20,
    -10,
    -10,
    -10,
    -10,
    -10,
    -10,
    -20,
    -10,
    0,
    0,
    0,
    0,
    0,
    0,
    -10,
    -10,
    0,
    5,
    10,
    10,
    5,
    0,
    -10,
    -10,
    5,
    5,
    10,
    10,
    5,
    5,
    -10,
    -10,
    0,
    10,
    10,
    10,
    10,
    0,
    -10,
    -10,
    10,
    10,
    10,
    10,
    10,
    10,
    -10,
    -10,
    5,
    0,
    0,
    0,
    0,
    5,
    -10,
    -20,
    -10,
    -10,
    -10,
    -10,
    -10,
    -10,
    -20,
  },
  {
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    5,
    10,
    10,
    10,
    10,
    10,
    10,
    5,
    -5,
    0,
    0,
    0,
    0,
    0,
    0,
    -5,
    -5,
    0,
    0,
    0,
    0,
    0,
    0,
    -5,
    -5,
    0,
    0,
    0,
    0,
    0,
    0,
    -5,
    -5,
    0,
    0,
    0,
    0,
    0,
    0,
    -5,
    -5,
    0,
    0,
    0,
    0,
    0,
    0,
    -5,
    0,
    0,
    0,
    5,
    5,
    0,
    0,
    0,
  },
  {
    -20,
    -10,
    -10,
    -5,
    -5,
    -10,
    -10,
    -20,
    -10,
    0,
    0,
    0,
    0,
    0,
    0,
    -10,
    -10,
    0,
    5,
    5,
    5,
    5,
    0,
    -10,
    -5,
    0,
    5,
    5,
    5,
    5,
    0,
    -5,
    0,
    0,
    5,
    5,
    5,
    5,
    0,
    -5,
    -10,
    5,
    5,
    5,
    5,
    5,
    0,
    -10,
    -10,
    0,
    5,
    0,
    0,
    0,
    0,
    -10,
    -20,
    -10,
    -10,
    -5,
    -5,
    -10,
    -10,
    -20,
  },
}
local KMID <const> = {
  -30,
  -40,
  -40,
  -50,
  -50,
  -40,
  -40,
  -30,
  -30,
  -40,
  -40,
  -50,
  -50,
  -40,
  -40,
  -30,
  -30,
  -40,
  -40,
  -50,
  -50,
  -40,
  -40,
  -30,
  -30,
  -40,
  -40,
  -50,
  -50,
  -40,
  -40,
  -30,
  -20,
  -30,
  -30,
  -40,
  -40,
  -30,
  -30,
  -20,
  -10,
  -20,
  -20,
  -20,
  -20,
  -20,
  -20,
  -10,
  20,
  20,
  0,
  0,
  0,
  0,
  20,
  20,
  20,
  30,
  10,
  0,
  0,
  10,
  30,
  20,
}
local KEND <const> = {
  -50,
  -40,
  -30,
  -20,
  -20,
  -30,
  -40,
  -50,
  -30,
  -20,
  -10,
  0,
  0,
  -10,
  -20,
  -30,
  -30,
  -10,
  20,
  30,
  30,
  20,
  -10,
  -30,
  -30,
  -10,
  30,
  40,
  40,
  30,
  -10,
  -30,
  -30,
  -10,
  30,
  40,
  40,
  30,
  -10,
  -30,
  -30,
  -10,
  20,
  30,
  30,
  20,
  -10,
  -30,
  -30,
  -30,
  0,
  0,
  0,
  0,
  -30,
  -30,
  -50,
  -30,
  -30,
  -30,
  -30,
  -30,
  -30,
  -50,
}

local function idx(sq, side)
  local r, c = sq >> 4, sq & 7
  return (side == 1 and r or 7 - r) * 8 + c + 1
end

local PV, Z, KM, KE = {}, {}, { [1] = {}, [-1] = {} }, { [1] = {}, [-1] = {} }
local seed = 0x2545F4914F6CDD1D
local function rnd()
  seed = seed + 0x9E3779B97F4A7C15
  local z = seed
  z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
  z = (z ~ (z >> 27)) * 0x94D049BB133111EB
  return z ~ (z >> 31)
end
for r = 0, 7 do
  for c = 0, 7 do
    local sq = r * 16 + c
    for p = -6, 6 do
      if p ~= 0 then
        local k, s = math.abs(p), p > 0 and 1 or -1
        PV[(p + 6) * 128 + sq] = k == K and 0 or s * (VAL[k] + PST[k][idx(sq, s)])
        Z[(p + 6) * 128 + sq] = rnd()
      end
    end
    for _, s in ipairs { 1, -1 } do
      KM[s][sq], KE[s][sq] = KMID[idx(sq, s)], KEND[idx(sq, s)]
    end
  end
end
local ZSIDE <const> = rnd()
local ZC, ZEP = {}, {}
for i = 0, 15 do
  ZC[i] = i == 0 and 0 or rnd()
end
for i = 0, 7 do
  ZEP[i] = rnd()
end
local CRM = {}
for i = 0, 127 do
  CRM[i] = 15
end
CRM[116], CRM[112], CRM[119], CRM[4], CRM[0], CRM[7] = 12, 13, 14, 3, 7, 11

function M.sq(i) return ((i - 1) // 8) * 16 + (i - 1) % 8 end
function M.cell(sq) return (sq >> 4) * 8 + (sq & 7) + 1 end
local function name(sq) return string.char(97 + (sq & 7)) .. (8 - (sq >> 4)) end
M.name = name

local function attacked(b, sq, by)
  local t = sq + 16 * by - 1
  if t & 0x88 == 0 and b[t] == P * by then return true end
  t = t + 2
  if t & 0x88 == 0 and b[t] == P * by then return true end
  local n, k = N * by, K * by
  for i = 1, 8 do
    t = sq + KN[i]
    if t & 0x88 == 0 and b[t] == n then return true end
    t = sq + KG[i]
    if t & 0x88 == 0 and b[t] == k then return true end
  end
  local bq, rq, q = B * by, R * by, Q * by
  for i = 1, 4 do
    local d = DG[i]
    t = sq + d
    while t & 0x88 == 0 do
      local p = b[t]
      if p ~= 0 then
        if p == bq or p == q then return true end
        break
      end
      t = t + d
    end
    d = OR[i]
    t = sq + d
    while t & 0x88 == 0 do
      local p = b[t]
      if p ~= 0 then
        if p == rq or p == q then return true end
        break
      end
      t = t + d
    end
  end
  return false
end
M.attacked = attacked

local function slide(b, me, f, dirs, out, n, caps)
  for i = 1, #dirs do
    local d = dirs[i]
    local t = f + d
    while t & 0x88 == 0 do
      local q = b[t]
      if q == 0 then
        if not caps then
          n = n + 1
          out[n] = f | t << 7
        end
      else
        if q * me < 0 then
          n = n + 1
          out[n] = f | t << 7
        end
        break
      end
      t = t + d
    end
  end
  return n
end

local function gen(pos, out, caps)
  local b, me, n = pos.b, pos.side, 0
  local dir, home, last = -16 * me, me == 1 and 6 or 1, me == 1 and 0 or 7
  for r = 0, 7 do
    for c = 0, 7 do
      local f = r * 16 + c
      local p = b[f] * me
      if p > 0 then
        if p == P then
          local t = f + dir
          local promo = r + (me == 1 and -1 or 1) == last
          if b[t] == 0 then
            if promo then
              for pr = Q, caps and Q or N, -1 do
                n = n + 1
                out[n] = f | t << 7 | pr << 14
              end
            elseif not caps then
              n = n + 1
              out[n] = f | t << 7
              if r == home and b[t + dir] == 0 then
                n = n + 1
                out[n] = f | (t + dir) << 7 | 3 << 17
              end
            end
          end
          for dc = -1, 1, 2 do
            t = f + dir + dc
            if t & 0x88 == 0 then
              if b[t] * me < 0 then
                if promo then
                  for pr = Q, caps and Q or N, -1 do
                    n = n + 1
                    out[n] = f | t << 7 | pr << 14
                  end
                else
                  n = n + 1
                  out[n] = f | t << 7
                end
              elseif t == pos.ep then
                n = n + 1
                out[n] = f | t << 7 | 1 << 17
              end
            end
          end
        elseif p == N or p == K then
          local ds = p == N and KN or KG
          for i = 1, 8 do
            local t = f + ds[i]
            if t & 0x88 == 0 then
              local q = b[t] * me
              if q < 0 or (q == 0 and not caps) then
                n = n + 1
                out[n] = f | t << 7
              end
            end
          end
        else
          if p ~= R then n = slide(b, me, f, DG, out, n, caps) end
          if p ~= B then n = slide(b, me, f, OR, out, n, caps) end
        end
      end
    end
  end
  if not caps and pos.castle ~= 0 then
    local kf, cr = me == 1 and 116 or 4, pos.castle >> (me == 1 and 0 or 2)
    if b[kf] == K * me and not attacked(b, kf, -me) then
      if
        cr & 1 ~= 0
        and b[kf + 1] == 0
        and b[kf + 2] == 0
        and b[kf + 3] == R * me
        and not attacked(b, kf + 1, -me)
        and not attacked(b, kf + 2, -me)
      then
        n = n + 1
        out[n] = kf | (kf + 2) << 7 | 2 << 17
      end
      if
        cr & 2 ~= 0
        and b[kf - 1] == 0
        and b[kf - 2] == 0
        and b[kf - 3] == 0
        and b[kf - 4] == R * me
        and not attacked(b, kf - 1, -me)
        and not attacked(b, kf - 2, -me)
      then
        n = n + 1
        out[n] = kf | (kf - 2) << 7 | 2 << 17
      end
    end
  end
  return n
end

local Pos = {}
Pos.__index = Pos

function M.load(fen)
  local place, side, castle, ep, half, full = fen:match("^(%S+)%s*(%S*)%s*(%S*)%s*(%S*)%s*(%S*)%s*(%S*)")
  local b = {}
  for i = 0, 127 do
    b[i] = 0
  end
  local pos = setmetatable({
    b = b,
    side = side == "b" and -1 or 1,
    castle = 0,
    ep = -1,
    half = tonumber(half) or 0,
    full = tonumber(full) or 1,
    king = { [1] = -1, [-1] = -1 },
    sc = 0,
    ph = 0,
    sp = 0,
    hn = 0,
    hist = {},
    sm = {},
    scap = {},
    scas = {},
    sep = {},
    shalf = {},
    sfull = {},
    shash = {},
    ssc = {},
    sph = {},
  }, Pos)
  local r, c = 0, 0
  for ch in (place or ""):gmatch(".") do
    if ch == "/" then
      r, c = r + 1, 0
    elseif ch:match("%d") then
      c = c + tonumber(ch)
    elseif LETTER[ch] and r < 8 and c < 8 then
      b[r * 16 + c] = LETTER[ch]
      c = c + 1
    end
  end
  for ch, bit in pairs { K = 1, Q = 2, k = 4, q = 8 } do
    if (castle or ""):find(ch, 1, true) then pos.castle = pos.castle | bit end
  end
  if ep and ep:match("^[a-h][1-8]$") then pos.ep = (8 - tonumber(ep:sub(2))) * 16 + ep:byte() - 97 end
  local h = pos.side == -1 and ZSIDE or 0
  for sq = 0, 119 do
    local p = b[sq]
    if sq & 0x88 == 0 and p ~= 0 then
      h = h ~ Z[(p + 6) * 128 + sq]
      pos.sc = pos.sc + PV[(p + 6) * 128 + sq]
      pos.ph = pos.ph + PH[math.abs(p)]
      if math.abs(p) == K then pos.king[p > 0 and 1 or -1] = sq end
    end
  end
  h = h ~ ZC[pos.castle]
  if pos.ep >= 0 then h = h ~ ZEP[pos.ep & 7] end
  pos.hash = h
  return pos
end

function Pos:fen()
  local rows = {}
  for r = 0, 7 do
    local row, gap = {}, 0
    for c = 0, 7 do
      local p = self.b[r * 16 + c]
      if p == 0 then
        gap = gap + 1
      else
        if gap > 0 then row[#row + 1] = gap end
        gap = 0
        local l = ("pnbrqk"):sub(math.abs(p), math.abs(p))
        row[#row + 1] = p > 0 and l:upper() or l
      end
    end
    if gap > 0 then row[#row + 1] = gap end
    rows[#rows + 1] = table.concat(row)
  end
  local cs = ""
  for i, ch in ipairs { "K", "Q", "k", "q" } do
    if self.castle & (1 << (i - 1)) ~= 0 then cs = cs .. ch end
  end
  return string.format(
    "%s %s %s %s %d %d",
    table.concat(rows, "/"),
    self.side == 1 and "w" or "b",
    cs == "" and "-" or cs,
    self.ep >= 0 and name(self.ep) or "-",
    self.half,
    self.full
  )
end

function Pos:make(m)
  local b, me = self.b, self.side
  local f, t, pr, fl = m & 127, (m >> 7) & 127, (m >> 14) & 7, m >> 17
  local p, cap = b[f], b[t]
  local sp = self.sp + 1
  self.sp = sp
  self.sm[sp], self.scap[sp], self.scas[sp], self.sep[sp] = m, cap, self.castle, self.ep
  self.shalf[sp], self.sfull[sp], self.shash[sp], self.ssc[sp], self.sph[sp] =
    self.half, self.full, self.hash, self.sc, self.ph
  local hn = self.hn + 1
  self.hn, self.hist[hn] = hn, self.hash
  local h, sc, ph = self.hash ~ Z[(p + 6) * 128 + f], self.sc - PV[(p + 6) * 128 + f], self.ph
  if cap ~= 0 then
    h = h ~ Z[(cap + 6) * 128 + t]
    sc = sc - PV[(cap + 6) * 128 + t]
    ph = ph - PH[-cap * me]
  end
  local np = p
  if pr ~= 0 then
    np = pr * me
    ph = ph + PH[pr]
  end
  b[f], b[t] = 0, np
  h = h ~ Z[(np + 6) * 128 + t]
  sc = sc + PV[(np + 6) * 128 + t]
  if fl == 1 then
    local cs = t + 16 * me
    local cp = b[cs]
    b[cs] = 0
    h = h ~ Z[(cp + 6) * 128 + cs]
    sc = sc - PV[(cp + 6) * 128 + cs]
  elseif fl == 2 then
    local rf, rt = f - 4, f - 1
    if t > f then
      rf, rt = f + 3, f + 1
    end
    local rk = b[rf]
    b[rf], b[rt] = 0, rk
    h = h ~ Z[(rk + 6) * 128 + rf] ~ Z[(rk + 6) * 128 + rt]
    sc = sc - PV[(rk + 6) * 128 + rf] + PV[(rk + 6) * 128 + rt]
  end
  if p * me == K then self.king[me] = t end
  local oc = self.castle
  local nc = oc & CRM[f] & CRM[t]
  if nc ~= oc then
    h = h ~ ZC[oc] ~ ZC[nc]
    self.castle = nc
  end
  if self.ep >= 0 then h = h ~ ZEP[self.ep & 7] end
  local ep = -1
  if fl == 3 then
    local ip = -P * me
    if ((t - 1) & 0x88 == 0 and b[t - 1] == ip) or ((t + 1) & 0x88 == 0 and b[t + 1] == ip) then
      ep = (f + t) // 2
      h = h ~ ZEP[ep & 7]
    end
  end
  self.ep = ep
  self.half = (p * me == P or cap ~= 0) and 0 or self.half + 1
  if me == -1 then self.full = self.full + 1 end
  self.side, self.hash, self.sc, self.ph = -me, h ~ ZSIDE, sc, ph
end

function Pos:unmake()
  local sp, b = self.sp, self.b
  local m, me = self.sm[sp], -self.side
  local f, t, pr, fl = m & 127, (m >> 7) & 127, (m >> 14) & 7, m >> 17
  local p = pr ~= 0 and P * me or b[t]
  b[f], b[t] = p, self.scap[sp]
  if fl == 1 then
    b[t + 16 * me] = -P * me
  elseif fl == 2 then
    if t > f then
      b[f + 3], b[f + 1] = b[f + 1], 0
    else
      b[f - 4], b[f - 1] = b[f - 1], 0
    end
  end
  if p * me == K then self.king[me] = f end
  self.castle, self.ep, self.half, self.full = self.scas[sp], self.sep[sp], self.shalf[sp], self.sfull[sp]
  self.hash, self.sc, self.ph, self.side = self.shash[sp], self.ssc[sp], self.sph[sp], me
  self.sp, self.hn = sp - 1, self.hn - 1
end

function Pos:null()
  local sp = self.sp + 1
  self.sp = sp
  self.sep[sp], self.shalf[sp], self.shash[sp] = self.ep, self.half, self.hash
  local hn = self.hn + 1
  self.hn, self.hist[hn] = hn, self.hash
  local h = self.hash ~ ZSIDE
  if self.ep >= 0 then h = h ~ ZEP[self.ep & 7] end
  self.ep, self.half, self.hash, self.side = -1, 0, h, -self.side
end

function Pos:unnull()
  local sp = self.sp
  self.ep, self.half, self.hash, self.side = self.sep[sp], self.shalf[sp], self.shash[sp], -self.side
  self.sp, self.hn = sp - 1, self.hn - 1
end

function Pos:check() return attacked(self.b, self.king[self.side], -self.side) end

function Pos:legal()
  local buf, out, me = {}, {}, self.side
  for i = 1, gen(self, buf, false) do
    self:make(buf[i])
    if not attacked(self.b, self.king[me], -me) then out[#out + 1] = buf[i] end
    self:unmake()
  end
  return out
end

function Pos:perft(d)
  if d == 0 then return 1 end
  local buf, me, total = {}, self.side, 0
  for i = 1, gen(self, buf, false) do
    self:make(buf[i])
    if not attacked(self.b, self.king[me], -me) then total = total + (d == 1 and 1 or self:perft(d - 1)) end
    self:unmake()
  end
  return total
end

function Pos:remember(h)
  self.hn = self.hn + 1
  self.hist[self.hn] = h
end

function Pos:repeated(times)
  local seen = 1
  for i = self.hn, math.max(1, self.hn - self.half + 1), -1 do
    if self.hist[i] == self.hash then
      seen = seen + 1
      if seen >= times then return true end
    end
  end
  return false
end

function Pos:insufficient()
  local minors, colors = 0, {}
  for sq = 0, 119 do
    local p = sq & 0x88 == 0 and math.abs(self.b[sq]) or 0
    if p == P or p == R or p == Q then return false end
    if p == N or p == B then
      minors = minors + 1
      colors[p == B and ((sq >> 4) + sq) % 2 or "n"] = true
    end
  end
  if minors <= 1 then return true end
  return not colors.n and not (colors[0] and colors[1])
end

function Pos:san(m, legal)
  legal = legal or self:legal()
  local b = self.b
  local f, t, pr, fl = m & 127, (m >> 7) & 127, (m >> 14) & 7, m >> 17
  local kind = math.abs(b[f])
  local s
  if fl == 2 then
    s = t > f and "O-O" or "O-O-O"
  else
    local cap = b[t] ~= 0 or fl == 1
    if kind == P then
      s = (cap and name(f):sub(1, 1) .. "x" or "") .. name(t) .. (pr ~= 0 and "=" .. SAN[pr] or "")
    else
      local file, rank, other = false, false, false
      for _, o in ipairs(legal) do
        local of = o & 127
        if o ~= m and (o >> 7) & 127 == t and of ~= f and math.abs(b[of]) == kind then
          other = true
          if of & 7 == f & 7 then file = true end
          if of >> 4 == f >> 4 then rank = true end
        end
      end
      local from = ""
      if other then
        local n = name(f)
        from = not file and n:sub(1, 1) or not rank and n:sub(2) or n
      end
      s = SAN[kind] .. from .. (cap and "x" or "") .. name(t)
    end
  end
  self:make(m)
  if self:check() then s = s .. (#self:legal() == 0 and "#" or "+") end
  self:unmake()
  return s
end

local function clock() return os.clock() end

function Pos:think(o)
  o = o or {}
  local root = self:legal()
  if #root <= 1 then return root[1], { depth = 0, nodes = 0 } end
  local b, deadline = self.b, clock() + (o.budget or 1)
  local nodes, stop, timed = 0, false, false
  local tk, td, ts, tf, tm = {}, {}, {}, {}, {}
  local k1, k2, hist = {}, {}, {}
  local mbuf, sbuf = {}, {}

  local function tick()
    nodes = nodes + 1
    if timed and nodes & 1023 == 0 and clock() > deadline then stop = true end
    return stop
  end

  local function eval()
    local ph = self.ph < 24 and self.ph or 24
    local w, k = self.king[1], self.king[-1]
    local s = self.sc + ((KM[1][w] - KM[-1][k]) * ph + (KE[1][w] - KE[-1][k]) * (24 - ph)) // 24
    return s * self.side
  end

  local function order(ms, ss, n, ply, best)
    local a, c = k1[ply], k2[ply]
    for i = 1, n do
      local m = ms[i]
      local s
      if m == best then
        s = 1 << 30
      else
        local victim = b[(m >> 7) & 127]
        local pr = (m >> 14) & 7
        if victim ~= 0 or m >> 17 == 1 then
          s = (1 << 24) + math.abs(victim ~= 0 and victim or P) * 64 - math.abs(b[m & 127]) + pr * 8
        elseif pr ~= 0 then
          s = (1 << 23) + pr
        elseif m == a then
          s = (1 << 22) + 2
        elseif m == c then
          s = 1 << 22
        else
          s = hist[(b[m & 127] + 6) * 128 + ((m >> 7) & 127)] or 0
        end
      end
      ss[i] = s
    end
  end

  local function pick(ms, ss, i, n)
    local bi, bs = i, ss[i]
    for j = i + 1, n do
      if ss[j] > bs then
        bi, bs = j, ss[j]
      end
    end
    ms[i], ms[bi] = ms[bi], ms[i]
    ss[i], ss[bi] = ss[bi], ss[i]
    return ms[i]
  end

  local function quiesce(alpha, beta, ply)
    if tick() then return 0 end
    local stand = eval()
    if stand >= beta then return stand end
    if stand > alpha then alpha = stand end
    local ms, ss = mbuf[ply], sbuf[ply]
    if not ms then
      ms, ss = {}, {}
      mbuf[ply], sbuf[ply] = ms, ss
    end
    local n = gen(self, ms, true)
    order(ms, ss, n, ply, nil)
    local me = self.side
    for i = 1, n do
      local m = pick(ms, ss, i, n)
      self:make(m)
      if not attacked(b, self.king[me], -me) then
        local s = -quiesce(-beta, -alpha, ply + 1)
        self:unmake()
        if stop then return 0 end
        if s >= beta then return s end
        if s > alpha then alpha = s end
      else
        self:unmake()
      end
    end
    return alpha
  end

  local function search(depth, alpha, beta, ply, nulled)
    if tick() then return 0 end
    if ply > 0 and (self.half >= 100 or self:repeated(2)) then return 0 end
    local me = self.side
    local check = attacked(b, self.king[me], -me)
    if check then depth = depth + 1 end
    if depth <= 0 then return quiesce(alpha, beta, ply) end
    local slot = self.hash & 0xFFFFF
    local best = nil
    if tk[slot] == self.hash then
      best = tm[slot]
      if ply > 0 and td[slot] >= depth then
        local s, fl = ts[slot], tf[slot]
        if s > MATE - 500 then
          s = s - ply
        elseif s < -MATE + 500 then
          s = s + ply
        end
        if fl == 0 or (fl == 1 and s >= beta) or (fl == 2 and s <= alpha) then return s end
      end
    end
    if not check and not nulled and depth >= 3 and ply > 0 and self.ph > 0 and beta < MATE - 500 and eval() >= beta then
      self:null()
      local s = -search(depth - 3, -beta, -beta + 1, ply + 1, true)
      self:unnull()
      if stop then return 0 end
      if s >= beta then return beta end
    end
    local ms, ss = mbuf[ply], sbuf[ply]
    if not ms then
      ms, ss = {}, {}
      mbuf[ply], sbuf[ply] = ms, ss
    end
    local n = gen(self, ms, false)
    order(ms, ss, n, ply, best)
    local a0, top, legal = alpha, -INF, 0
    best = nil
    for i = 1, n do
      local m = pick(ms, ss, i, n)
      self:make(m)
      if attacked(b, self.king[me], -me) then
        self:unmake()
      else
        legal = legal + 1
        local s
        if legal == 1 then
          s = -search(depth - 1, -beta, -alpha, ply + 1)
        else
          s = -search(depth - 1, -alpha - 1, -alpha, ply + 1)
          if s > alpha and s < beta and not stop then s = -search(depth - 1, -beta, -alpha, ply + 1) end
        end
        self:unmake()
        if stop then return 0 end
        if s > top then
          top, best = s, m
          if s > alpha then
            alpha = s
            if alpha >= beta then
              if b[(m >> 7) & 127] == 0 and m >> 17 ~= 1 and (m >> 14) & 7 == 0 then
                if k1[ply] ~= m then
                  k1[ply], k2[ply] = m, k1[ply]
                end
                local hk = (b[m & 127] + 6) * 128 + ((m >> 7) & 127)
                hist[hk] = math.min(((hist[hk] or 0) + depth * depth), (1 << 21))
              end
              break
            end
          end
        end
      end
    end
    if legal == 0 then return check and -(MATE - ply) or 0 end
    local st = top
    if st > MATE - 500 then
      st = st + ply
    elseif st < -MATE + 500 then
      st = st - ply
    end
    tk[slot], td[slot], ts[slot], tm[slot] = self.hash, depth, st, best
    tf[slot] = top >= beta and 1 or top <= a0 and 2 or 0
    return top
  end

  local noise = o.noise or 0
  if noise > 0 then
    local d, pick_m, pick_s = math.min(o.depth or 1, 3), root[1], -INF
    for _, m in ipairs(root) do
      self:make(m)
      local s = -search(d - 1, -INF, INF, 1) + math.random() * noise
      self:unmake()
      if s > pick_s then
        pick_m, pick_s = m, s
      end
    end
    return pick_m, { depth = d, nodes = nodes }
  end

  local best, score, reached = root[1], 0, 0
  local start = clock()
  for depth = 1, o.depth or 64 do
    timed = depth > 1
    local alpha, top, found = -INF, -INF, nil
    for i, m in ipairs(root) do
      self:make(m)
      local s
      if i == 1 then
        s = -search(depth - 1, -INF, -alpha, 1)
      else
        s = -search(depth - 1, -alpha - 1, -alpha, 1)
        if s > alpha and not stop then s = -search(depth - 1, -INF, -alpha, 1) end
      end
      self:unmake()
      if stop then break end
      if s > top then
        top, found = s, m
      end
      if s > alpha then alpha = s end
    end
    if found then
      best, score, reached = found, top, depth
      for i, m in ipairs(root) do
        if m == found then
          table.remove(root, i)
          table.insert(root, 1, m)
          break
        end
      end
    end
    if stop or math.abs(score) > MATE - 500 then break end
    if clock() - start > (o.budget or 1) * 0.45 then break end
  end
  return best, { depth = reached, score = score, nodes = nodes, secs = clock() - start }
end

return M
