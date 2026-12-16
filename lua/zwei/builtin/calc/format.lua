local U <const> = require "zwei.builtin.calc.units"
local P <const> = require "zwei.builtin.calc.parse"

local M = {}

local SUP <const> = {
  ["-"] = "⁻",
  ["0"] = "⁰",
  ["1"] = "¹",
  ["2"] = "²",
  ["3"] = "³",
  ["4"] = "⁴",
  ["5"] = "⁵",
  ["6"] = "⁶",
  ["7"] = "⁷",
  ["8"] = "⁸",
  ["9"] = "⁹",
}

local function finite(x) return x == x and math.abs(x) ~= math.huge end
M.finite = finite

local function trim(s)
  if s:find(".", 1, true) then s = s:gsub("0+$", ""):gsub("%.$", "") end
  return s == "-0" and "0" or s
end

function M.plain(x, o)
  if not finite(x) then return tostring(x) end
  local sig, places = o.sig or 15, o.places or 10
  local a = math.abs(x)
  if a <= 2 ^ 53 and math.tointeger(x) then return string.format("%d", x) end
  if a ~= 0 and (a >= 1e15 or a < 1e-6) and not o.fixed then
    local m, e = string.format("%." .. (sig - 1) .. "e", x):match("^(.-)e(.*)$")
    return trim(m) .. "e" .. math.tointeger(tonumber(e))
  end
  if a ~= 0 then
    x = tonumber(string.format("%." .. sig .. "g", x))
    places = math.min(places, math.max(0, sig - 1 - math.floor(math.log(a, 10))))
  end
  return trim(string.format("%." .. places .. "f", x))
end

function M.group(s, o)
  local sign, int, frac = s:match("^(-?)(%d+)(.*)$")
  if not int then return s end
  local comma = o.dec == ","
  local sep = comma and "." or ","
  if o.group ~= false and #int > 3 then
    int = int:reverse():gsub("(%d%d%d)", "%1" .. sep):reverse():gsub("^%" .. sep, "")
  end
  return sign .. int .. (comma and frac:gsub("^%.", ",") or frac)
end

local function pretty(s, o)
  local m, e = s:match("^(.-)e(.*)$")
  if m then return M.group(m, o) .. " × 10" .. e:gsub(".", SUP) end
  return M.group(s, o)
end

function M.show(x, o) return pretty(M.plain(x, o), o) end

function M.fraction(x)
  if not finite(x) or x == math.floor(x) or math.abs(x) > 1e9 then return nil end
  local h0, h1, k0, k1, y = 0, 1, 1, 0, x
  for _ = 1, 24 do
    local a = math.floor(y)
    h0, h1 = h1, a * h1 + h0
    k0, k1 = k1, a * k1 + k0
    if k1 > 1000 then return nil end
    if h1 ~= 0 and math.abs(x - h1 / k1) <= 1e-12 * math.abs(x) then return string.format("%d/%d", h1, k1) end
    if y == a then return nil end
    y = 1 / (y - a)
  end
end

local PREFIX <const> = { [16] = "0x", [2] = "0b", [8] = "0o" }

function M.radix(x, base)
  local n = math.tointeger(x)
  if not n then return nil end
  if base == 10 then return tostring(n) end
  local sign, m = n < 0 and "-" or "", n < 0 and -n or n
  if base == 16 then return sign .. "0x" .. string.format("%X", m) end
  local digits, alphabet = "", "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  if m < 0 then return nil end
  repeat
    local i = m % base + 1
    digits, m = alphabet:sub(i, i) .. digits, m // base
  until m == 0
  return sign .. (PREFIX[base] or "") .. digits
end

function M.precise(n)
  if math.tointeger(n) then return string.format("%d", n) end
  for i = 15, 17 do
    local s = string.format("%." .. i .. "g", n)
    if tonumber(s) == n then return s end
  end
end

function M.scientific(x, o)
  local m, e = string.format("%." .. ((o.sig or 15) - 1) .. "e", x):match("^(.-)e(.*)$")
  return trim(m) .. "e" .. math.tointeger(tonumber(e))
end

local function opts(q, o)
  if q.u and #q.u == 1 and q.u[1].d.cur then
    return setmetatable({ sig = 15, places = math.abs(q.n) >= 1 and 2 or 4, fixed = true }, { __index = o })
  end
  return o
end

function M.quantity(q, o)
  o = opts(q, o)
  if q.pct then
    local p = M.plain(q.n * 100, o)
    return { title = M.show(q.n * 100, o) .. "%", plain = p .. "%", short = p .. "%", value = q.n * 100 }
  end
  local plain = M.plain(q.n, o)
  local shown = M.show(q.n, o)
  if not q.u then return { title = shown, plain = plain, short = plain, value = q.n } end
  local cur = #q.u == 1 and q.u[1].d.cur
  if cur and o.fixed then
    local two = math.abs(q.n) >= 1 and string.format("%.2f", q.n) or plain
    shown, plain = M.group(two, o), two
  end
  local one = tonumber(plain) == 1 or tonumber(plain) == -1
  local name, sym = U.name(q.u, one), U.sym(q.u, one)
  return { title = shown .. " " .. name, plain = plain, short = plain .. " " .. sym, value = q.n, unit = sym }
end

function M.mixed(v, defs, o)
  o = setmetatable({ places = math.min(o.places or 10, 2) }, { __index = o })
  local sign, rest = v < 0 and "-" or "", math.abs(v)
  local parts = {}
  for i, d in ipairs(defs) do
    local x = rest / d.f
    if i < #defs then
      local w = math.floor(x + 1e-9)
      parts[i], rest = w, rest - w * d.f
    else
      parts[i] = tonumber(M.plain(x, o))
      for j = i, 2, -1 do
        if parts[j] * defs[j].f < defs[j - 1].f * (1 - 1e-9) then break end
        parts[j], parts[j - 1] = 0, parts[j - 1] + 1
      end
    end
  end
  local title, short = {}, {}
  for i, d in ipairs(defs) do
    if parts[i] ~= 0 or (i == #defs and #title == 0) then
      local n = parts[i]
      local u = { { d = d, p = 1 } }
      title[#title + 1] = M.show(n, o) .. " " .. U.name(u, n == 1)
      short[#short + 1] = M.plain(n, o) .. " " .. U.sym(u, n == 1)
    end
  end
  return {
    title = sign .. table.concat(title, " "),
    plain = sign .. table.concat(short, " "),
    short = sign .. table.concat(short, " "),
  }
end

local function kind(q)
  if not q.u then return q.pct and "percent" or "number" end
  local k = U.kind(P.dim(q.u))
  return k and k.name or "unit"
end

local function counterpart(q)
  if not q.u then return nil end
  local d = #q.u == 1 and q.u[1].p == 1 and q.u[1].d or U.find(U.sym(q.u))
  local text = d and U.alt(d)
  local t = text and P.unit(text)
  if not t then return nil end
  local ok, n = pcall(P.to, q, t.u)
  if ok and finite(n) then return P.Q(n / t.n, t.u) end
end
M.counterpart = counterpart

local function finish(rec, q, r)
  rec.kind, rec.q, rec.r = kind(q), q, r
  return rec
end

function M.result(r, o)
  local q = r.q
  if not finite(q.n) or (r.mixed and not finite(r.v)) then return nil end
  local src = r.src and M.quantity(r.src, o).title or r.input
  if r.radix == "sci" then
    local s = M.scientific(q.n, o)
    return finish({ title = pretty(s, o), plain = s, short = s, value = q.n, subtitle = src }, q, r)
  elseif r.radix == "frac" then
    local s = M.fraction(q.n)
    if not s then return nil end
    return finish({ title = s, plain = s, short = s, value = q.n, subtitle = src }, q, r)
  elseif r.radix == "pct" then
    local rec = M.quantity(P.Q(q.n, nil, true), o)
    rec.subtitle = src
    return finish(rec, q, r)
  elseif r.radix then
    local s = M.radix(q.n, r.radix)
    if not s then return nil end
    return finish({ title = s, plain = s, short = s, value = q.n, subtitle = src }, q, r)
  elseif r.places then
    local x = setmetatable({ places = r.places, sig = 15, fixed = true }, { __index = o })
    local s = string.format("%." .. r.places .. "f", tonumber(M.plain(q.n, x)))
    return finish({ title = M.group(s, o), plain = s, short = s, value = tonumber(s), subtitle = src }, q, r)
  elseif r.mixed then
    local rec = M.mixed(r.v, r.mixed, o)
    rec.subtitle = src
    return finish(rec, q, r)
  end
  local rec = M.quantity(q, o)
  if r.conv then
    rec.subtitle = src
    return finish(rec, q, r)
  end
  local alt = counterpart(q)
  if alt then
    local other = M.quantity(alt, o)
    if r.alone or (r.p and r.p.mixed) then
      other.subtitle, other.alt = rec.title, true
      return finish(other, alt, r)
    end
    rec.subtitle = other.title
  end
  if r.notes then
    local parts = {}
    if r.split then parts[1] = "Each of " .. r.split end
    for _, note in ipairs(r.notes) do
      parts[#parts + 1] = note[1] .. " " .. M.quantity(note[2], o).short
    end
    rec.subtitle = table.concat(parts, " · ")
  end
  rec.subtitle = rec.subtitle or r.input
  return finish(rec, q, r)
end

local function duration(v, o)
  local defs = {}
  for _, s in ipairs({ "y", "d", "h", "min", "s" }) do
    local d = U.find(s)
    if math.abs(v) >= d.f or s == "s" then defs[#defs + 1] = d end
  end
  return #defs > 1 and M.mixed(v, defs, o) or nil
end

function M.alternatives(rec, o)
  local q, out = rec.q, {}
  local function add(name, title, plain, id)
    out[#out + 1] = { name = name, title = title, plain = plain or title, id = id }
  end
  if not q.u then
    local n = q.pct and q.n * 100 or q.n
    add("Decimal", M.show(n, o), M.plain(n, o), "decimal")
    if math.tointeger(n) and math.abs(n) < 2 ^ 53 then
      add("Hexadecimal", M.radix(n, 16), nil, "hex")
      add("Binary", M.radix(n, 2), nil, "binary")
      add("Octal", M.radix(n, 8), nil, "octal")
    end
    add("Scientific Notation", M.scientific(n, o), nil, "scientific")
    local f = M.fraction(n)
    if f then add("Fraction", f, nil, "fraction") end
    return out
  end
  if rec.kind == "time" then
    local d = duration(P.si(q), o)
    if d then add("Duration", d.title, d.plain, "duration") end
  end
  local k = #q.u == 1 and q.u[1].p == 1 and q.u[1].d.kind or U.kind(P.dim(q.u))
  local current = #q.u == 1 and q.u[1].p == 1 and q.u[1].d
  for _, d in ipairs(k and k.list or {}) do
    if d ~= current and (not current or d ~= current.original) and d.f then
      local d = U.scaled(d, rec.r)
      local ok, n = pcall(P.to, q, { { d = d, p = 1 } })
      if ok and finite(n) then
        local x = M.quantity(P.Q(n, { { d = d, p = 1 } }), o)
        add(U.name({ { d = d, p = 1 } }), x.title, x.plain, d.sym or d.name)
      end
    end
  end
  return out
end

return M
