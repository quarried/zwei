local U <const> = require "zwei.builtin.calc.units"

local M = { rate_reads = 0 }

local function fail() error(false, 0) end

local function Q(n, u, pct) return { n = math.type(n) == "integer" and n + 0.0 or n, u = u, pct = pct or nil } end

local function dim(u)
  local v = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
  for _, t in ipairs(u or {}) do
    for i = 1, 10 do
      v[i] = v[i] + t.d.dim[i] * t.p
    end
  end
  return U.key(v)
end

local function scale(d)
  if d.cur then M.rate_reads = M.rate_reads + 1 end
  if not d.f then error({ rates = true, code = d.cur }, 0) end
  return d.f
end

local function factor(u)
  local f = 1
  for _, t in ipairs(u or {}) do
    f = f * scale(t.d) ^ t.p
  end
  return f
end

local function affine(u) return u and #u == 1 and u[1].p == 1 and u[1].d.off and u[1].d end
local function si(q)
  local a = affine(q.u)
  if a then return q.n * a.f + a.off end
  return q.n * factor(q.u)
end
local function from_si(v, u)
  local a = affine(u)
  if a then return (v - a.off) / a.f end
  return v / factor(u)
end

local function what(u)
  if not u then return "a number", "Numbers" end
  local k = U.kind(dim(u))
  local name = k and k.name or "these units"
  return U.name(u), name:sub(1, 1):upper() .. name:sub(2)
end

local function mismatch(verb, a, b)
  local an, ak = what(a)
  local bn, bk = what(b)
  local join = verb == "convert" and " to " or " and "
  error({
    dim = true,
    title = "Can't " .. verb .. " " .. an .. join .. bn,
    subtitle = ak == bk and "These units don't match" or (ak .. " and " .. bk:lower() .. " are different quantities"),
  }, 0)
end

local function reciprocal(a, b)
  local x, y = {}, {}
  for n in a:gmatch("-?%d+") do
    x[#x + 1] = tonumber(n)
  end
  for n in b:gmatch("-?%d+") do
    y[#y + 1] = tonumber(n)
  end
  for i = 1, 10 do
    if x[i] + y[i] ~= 0 then return false end
  end
  return true
end

local function single(u) return u and #u == 1 and u[1].p == 1 and u[1].d end

local function interval(u)
  local d = single(u)
  if not d or d.kind.name ~= "temperature" then return u end
  local delta = U.interval(d)
  if delta == d then fail() end
  return { { d = delta, p = 1 } }
end

local function to(q, u, verb)
  if q.u and u and #q.u == 1 and #u == 1 and q.u[1].d == u[1].d and q.u[1].p == u[1].p then return q.n end
  local a, b = dim(q.u), dim(u)
  local x, y = single(q.u), single(u)
  local fuel = x and x.kind.name == "fuel consumption" or y and y.kind.name == "fuel consumption"
  if a == b then
    if fuel and not (x and y and x.kind == y.kind) then mismatch(verb or "convert", q.u, u) end
    if x and y and x.delta ~= y.delta then
      if x.delta and not verb then return q.n * x.f / y.f end
      mismatch(verb or "convert", q.u, u)
    end
    return from_si(si(q), u)
  end
  if not verb and not q.u and b == U.ANGLE then return from_si(q.n, u) end
  if not verb and a ~= U.ZERO and reciprocal(a, b) then
    if not fuel and (U.kind(a) and U.kind(a).name == "area" or U.kind(b) and U.kind(b).name == "area") then
      mismatch("convert", q.u, u)
    end
    return from_si(1 / si(q), u)
  end
  mismatch(verb or "convert", q.u, u)
end

M.interval = interval

local function merge(a, b, s)
  local out, k = {}, 1
  for i, t in ipairs(a or {}) do
    out[i] = { d = t.d, p = t.p }
  end
  for _, t in ipairs(b or {}) do
    local p, hit = t.p * s, nil
    for _, o in ipairs(out) do
      if o.d == t.d then
        hit = o
        break
      end
    end
    if not hit then
      for _, o in ipairs(out) do
        if o.d.kind == t.d.kind and not o.d.off and not t.d.off then
          k, hit = k * (scale(t.d) / scale(o.d)) ^ p, o
          break
        end
      end
    end
    if hit then
      hit.p = hit.p + p
    else
      out[#out + 1] = { d = t.d, p = p }
    end
  end
  local u = {}
  for _, o in ipairs(out) do
    if o.p ~= 0 then u[#u + 1] = o end
  end
  return #u > 0 and u or nil, k
end

local function tidy(q)
  if not q.u or (#q.u == 1 and q.u[1].p == 1) then return q end
  local kind = U.kind(dim(q.u))
  if not kind then return q end
  local derived = kind.simplify
  for _, t in ipairs(q.u) do
    derived = derived or t.d.compound
  end
  if not derived or not factor(q.u) then return q end
  local v = si(q)
  local d = U.best(kind, v, q.u[1].d.us)
  if not d then return q end
  return Q(v / d.f, { { d = d, p = 1 } })
end

local function mul(a, b, s, simplify)
  local u, k = merge(a.u, b.u, s)
  local n = (s == 1 and a.n * b.n or a.n / b.n) * k
  local q = Q(n, u, a.pct and not b.u and not b.pct)
  return simplify and tidy(q) or q
end

local function add(a, b, s)
  if b.pct and not a.pct then return Q(a.n * (1 + s * b.n), a.u) end
  if not a.u and not b.u then return Q(a.n + s * b.n, nil, a.pct and b.pct) end
  if not a.u or not b.u then fail() end
  local n
  local x, y = single(a.u), single(b.u)
  if x and y and x.kind.name == "temperature" and y.kind == x.kind then
    if s > 0 then error({ dim = true, title = "Add a temperature difference such as 5 Δ°C" }, 0) end
    return Q(x == y and a.n - b.n or (si(a) - si(b)) / x.f, interval(a.u))
  elseif x and y and x.kind.name == "temperature" and y.delta then
    n = b.n * y.f / x.f
  elseif x and y and x.delta and y.kind.name == "temperature" and s > 0 then
    return add(b, a, 1)
  elseif dim(a.u) == dim(b.u) then
    n = to(b, a.u, s > 0 and "add" or "subtract")
  else
    mismatch(s > 0 and "add" or "subtract", a.u, b.u)
  end
  return Q(a.n + s * n, a.u)
end

local function plain(q, name)
  if q.u then
    error(
      { dim = true, title = (name or "This") .. " needs a plain number", subtitle = "Remove the units and try again" },
      0
    )
  end
  return q.n
end

local function int(q, name)
  local n = math.tointeger(plain(q, name))
  if not n then error({ dim = true, title = name .. " needs whole numbers", subtitle = "Try round() first" }, 0) end
  return n
end

local function pow(a, b)
  local e = plain(b, "An exponent")
  if not a.u then return Q(a.n ^ e) end
  local u = {}
  for i, t in ipairs(a.u) do
    local p = t.p * e
    if p ~= math.floor(p) then
      error(
        { dim = true, title = "Can't raise " .. U.name(a.u) .. " to " .. e, subtitle = "Use whole powers of units" },
        0
      )
    end
    local ip = math.tointeger(p)
    if not ip then error({ dim = true, title = "Can't raise " .. U.name(a.u) .. " to " .. e }, 0) end
    u[i] = { d = t.d, p = ip }
  end
  return Q(a.n ^ e, u)
end

local function root(a, k)
  if not a.u then
    if k == 3 or (k % 2 == 1 and a.n < 0) then return Q(a.n < 0 and -((-a.n) ^ (1 / k)) or a.n ^ (1 / k)) end
    return Q(a.n ^ (1 / k))
  end
  return pow(a, Q(1 / k))
end

local function fact(q)
  local n = int(q, "Factorial")
  if n < 0 or n > 170 then error({ dim = true, title = "Factorial needs a whole number from 0 to 170" }, 0) end
  local r = 1.0
  for i = 2, n do
    r = r * i
  end
  return Q(r)
end

local function gcd(a, b)
  while b ~= 0 do
    a, b = b, a % b
  end
  return math.abs(a)
end

local function angle(q, name)
  if not q.u then return q.n end
  if dim(q.u) == U.ANGLE then return si(q) end
  error({ dim = true, title = name .. " needs an angle or a number", subtitle = "Try sin(30°) or sin(pi/6)" }, 0)
end

local function num(f, name)
  return function(a) return Q(f(plain(a, name))) end
end
local function trig(f, name)
  return function(a)
    local x = angle(a, name)
    local r = f(x)
    return Q(math.abs(r) < 1e-15 and math.abs(x) > 1e-9 and 0 or r)
  end
end
local function keep(f)
  return function(a) return Q(f(a.n), a.u, a.pct) end
end
local function many(f)
  return function(...)
    local args, ns = { ... }, {}
    for i, q in ipairs(args) do
      ns[i] = i == 1 and q.n or (q.u or args[1].u) and to(q, args[1].u, "compare") or q.n
    end
    return Q(f(ns), args[1].u, args[1].pct)
  end
end
local function sum(ns)
  local s = 0
  for _, n in ipairs(ns) do
    s = s + n
  end
  return s
end
local function hyp(x) return math.sqrt(x * x + 1) end
local function sorted(ns)
  local t = table.move(ns, 1, #ns, 1, {})
  table.sort(t)
  return t
end
local function median(ns)
  local t, m = sorted(ns), #ns // 2
  return #t % 2 == 1 and t[m + 1] or (t[m] + t[m + 1]) / 2
end
local function mode(ns)
  local count, best, n = {}, nil, 0
  for _, x in ipairs(sorted(ns)) do
    count[x] = (count[x] or 0) + 1
    if count[x] > n then
      best, n = x, count[x]
    end
  end
  return best
end
local function stdev(sample)
  return function(ns)
    local m, s = sum(ns) / #ns, 0
    for _, x in ipairs(ns) do
      s = s + (x - m) ^ 2
    end
    return math.sqrt(s / (#ns - (sample and 1 or 0)))
  end
end
local function perm(a, b, choose)
  local n, k = int(a, choose and "nCr" or "nPr"), int(b, choose and "nCr" or "nPr")
  if k < 0 or k > n then return Q(0) end
  if choose then k = math.min(k, n - k) end
  local r = 1.0
  for i = 1, k do
    r = choose and r * (n - k + i) / i or r * (n - k + i)
    if r == math.huge then break end
  end
  return Q(math.floor(r + 0.5))
end

local FUNCS <const> = {
  sqrt = function(a) return root(a, 2) end,
  cbrt = function(a) return root(a, 3) end,
  root = function(a, b) return root(a, plain(b, "root")) end,
  abs = keep(math.abs),
  floor = keep(math.floor),
  ceil = keep(math.ceil),
  trunc = keep(function(x) return x < 0 and math.ceil(x) or math.floor(x) end),
  round = function(a, b)
    local m = 10 ^ (b and plain(b, "round") or 0)
    local x = a.n * m
    return Q((x < 0 and -math.floor(-x + 0.5) or math.floor(x + 0.5)) / m, a.u, a.pct)
  end,
  sign = num(function(x) return x > 0 and 1 or x < 0 and -1 or 0 end),
  ln = num(math.log, "ln"),
  exp = num(math.exp, "exp"),
  log = function(a, b)
    if b then return Q(math.log(plain(a, "log")) / math.log(plain(b, "log"))) end
    return Q(math.log(plain(a, "log"), 10))
  end,
  log2 = num(function(x) return math.log(x, 2) end, "log2"),
  log10 = num(function(x) return math.log(x, 10) end, "log10"),
  sin = trig(math.sin, "sin"),
  cos = trig(math.cos, "cos"),
  tan = trig(math.tan, "tan"),
  sec = trig(function(x) return 1 / math.cos(x) end, "sec"),
  csc = trig(function(x) return 1 / math.sin(x) end, "csc"),
  cot = trig(function(x) return 1 / math.tan(x) end, "cot"),
  asin = num(math.asin, "asin"),
  acos = num(math.acos, "acos"),
  atan = function(a, b) return Q(b and math.atan(plain(a, "atan"), plain(b, "atan")) or math.atan(plain(a, "atan"))) end,
  sinh = num(function(x) return (math.exp(x) - math.exp(-x)) / 2 end, "sinh"),
  cosh = num(function(x) return (math.exp(x) + math.exp(-x)) / 2 end, "cosh"),
  tanh = num(function(x)
    local a, b = math.exp(x), math.exp(-x)
    return (a - b) / (a + b)
  end, "tanh"),
  asinh = num(function(x) return math.log(x + hyp(x)) end, "asinh"),
  acosh = num(function(x) return math.log(x + math.sqrt(x * x - 1)) end, "acosh"),
  atanh = num(function(x) return 0.5 * math.log((1 + x) / (1 - x)) end, "atanh"),
  min = many(function(ns) return math.min(table.unpack(ns)) end),
  max = many(function(ns) return math.max(table.unpack(ns)) end),
  sum = many(sum),
  avg = many(function(ns) return sum(ns) / #ns end),
  hypot = many(function(ns)
    local s = 0
    for _, n in ipairs(ns) do
      s = s + n * n
    end
    return math.sqrt(s)
  end),
  gcd = function(a, b) return Q(gcd(int(a, "gcd"), int(b, "gcd"))) end,
  lcm = function(a, b)
    local x, y = int(a, "lcm"), int(b, "lcm")
    return Q(x == 0 and 0 or math.abs((x // gcd(x, y)) * (y + 0.0)))
  end,
  fact = fact,
  ncr = function(a, b) return perm(a, b, true) end,
  npr = function(a, b) return perm(a, b, false) end,
  median = many(median),
  mode = many(mode),
  stdev = many(stdev(true)),
  stdevp = many(stdev(false)),
  range = many(function(ns) return math.max(table.unpack(ns)) - math.min(table.unpack(ns)) end),
  count = function(...) return Q(select("#", ...)) end,
  product = function(a, ...)
    for _, b in ipairs({ ... }) do
      a = mul(a, b, 1)
    end
    return a
  end,
  clamp = function(a, lo, hi)
    local l, h =
      a.u and to(lo, a.u, "compare") or plain(lo, "clamp"), a.u and to(hi, a.u, "compare") or plain(hi, "clamp")
    return Q(math.min(math.max(a.n, l), h), a.u, a.pct)
  end,
  random = function(a, b)
    if not a then return Q(math.random()) end
    local lo, hi = b and plain(a, "random") or 0, plain(b or a, "random")
    return Q(lo + (hi - lo) * math.random())
  end,
  randint = function(a, b)
    local lo, hi = b and int(a, "randint") or 1, int(b or a, "randint")
    if hi < lo then fail() end
    return Q(math.random(lo, hi))
  end,
  ["not"] = function(a) return Q(~int(a, "not")) end,
}
FUNCS.var = function(...) return pow(FUNCS.stdev(...), Q(2)) end
FUNCS.varp = function(...) return pow(FUNCS.stdevp(...), Q(2)) end
FUNCS.factorial, FUNCS.arcsin, FUNCS.arccos, FUNCS.arctan, FUNCS.atan2 =
  fact, FUNCS.asin, FUNCS.acos, FUNCS.atan, FUNCS.atan
FUNCS.mean, FUNCS.average, FUNCS.choose, FUNCS.lg = FUNCS.avg, FUNCS.avg, FUNCS.ncr, FUNCS.log10
FUNCS.perm, FUNCS.comb, FUNCS.rand = FUNCS.npr, FUNCS.ncr, FUNCS.random
M.PAREN = {
  median = true,
  mode = true,
  stdev = true,
  stdevp = true,
  var = true,
  varp = true,
  range = true,
  count = true,
  product = true,
  clamp = true,
  random = true,
  rand = true,
  randint = true,
  npr = true,
  ncr = true,
  perm = true,
  comb = true,
}

local ARITY <const> = {
  root = 2,
  gcd = 2,
  lcm = 2,
  npr = 2,
  ncr = 2,
  comb = 2,
  perm = 2,
  choose = 2,
  atan2 = 2,
  clamp = 3,
  log = { 1, 2 },
  round = { 1, 2 },
  atan = { 1, 2 },
  arctan = { 1, 2 },
  randint = { 1, 2 },
  random = { 0, 2 },
  rand = { 0, 2 },
}
for name in ("min max sum avg mean average hypot median mode stdevp varp range count product"):gmatch("%S+") do
  ARITY[name] = { 1 }
end
ARITY.stdev, ARITY.var = { 2 }, { 2 }

function M.check(name, n)
  local a = ARITY[name] or 1
  local lo, hi
  if type(a) == "number" then
    lo, hi = a, a
  else
    lo, hi = a[1], a[2]
  end
  if n >= lo and (not hi or n <= hi) then return end
  local need = not hi and "at least " .. lo or lo == hi and lo or lo .. "–" .. hi
  error({ dim = true, title = name .. " needs " .. need .. (hi == 1 and " value" or " values") }, 0)
end

M.Q, M.dim, M.si, M.to, M.fail, M.FUNCS = Q, dim, si, to, fail, FUNCS
M.merge, M.mul, M.add, M.pow, M.fact, M.int, M.mismatch = merge, mul, add, pow, fact, int, mismatch

return M
