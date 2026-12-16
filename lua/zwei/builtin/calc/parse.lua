local U <const> = require "zwei.builtin.calc.units"
local X <const> = require "zwei.builtin.calc.qty"

local M = {}
local LIMIT <const> = { dim = true, title = "Calculation is too complex" }

local Q, dim, si, to, fail, FUNCS = X.Q, X.dim, X.si, X.to, X.fail, X.FUNCS
local merge, mul, add, pow, fact, int, mismatch = X.merge, X.mul, X.add, X.pow, X.fact, X.int, X.mismatch

local CONST <const> = { pi = math.pi, tau = 2 * math.pi, phi = (1 + math.sqrt(5)) / 2, e = math.exp(1) }
local FRACTION <const> = { half = 0.5, third = 1 / 3, quarter = 0.25, double = 2, twice = 2, triple = 3 }
local KEYWORD <const> = {
  to = true,
  as = true,
  into = true,
  of = true,
  off = true,
  on = true,
  ["and"] = true,
  plus = true,
  minus = true,
  times = true,
  x = true,
  over = true,
  per = true,
  mod = true,
  modulo = true,
  divided = true,
  multiplied = true,
  by = true,
  xor = true,
  squared = true,
  cubed = true,
  percent = true,
  pct = true,
  is = true,
  what = true,
  the = true,
  ["or"] = true,
  ["not"] = true,
}

local SYMBOL <const> = {
  ["×"] = "*",
  ["÷"] = "/",
  ["·"] = "*",
  ["⋅"] = "*",
  ["∙"] = "*",
  ["−"] = "-",
  ["–"] = "-",
  ["→"] = "→",
  ["²"] = "²",
  ["³"] = "³",
  ["√"] = "sqrt",
  ["∛"] = "cbrt",
  ["π"] = "pi",
  ["τ"] = "tau",
  ["φ"] = "phi",
  ["½"] = 0.5,
  ["¼"] = 0.25,
  ["¾"] = 0.75,
  ["⅓"] = 1 / 3,
  ["⅔"] = 2 / 3,
}
local PRIME <const> = { ["′"] = true, ["″"] = true, ["’"] = true, ["”"] = true }
local SPACE <const> = { ["\u{a0}"] = true, ["\u{202f}"] = true, ["\u{2009}"] = true }
local TWO <const> = { ["**"] = "^", ["->"] = "→", ["=>"] = "→", ["<<"] = "<<", [">>"] = ">>" }
local BASES <const> = { x = 16, X = 16, b = 2, B = 2, o = 8, O = 8 }

local function thousands(s, sep)
  local first, rest = s:match("^(%d%d?%d?)(.*)$")
  if not first or s:sub(1, 1) == "0" and #first > 1 then return nil end
  local pat = "^" .. (sep == "." and "%." or ",") .. "%d%d%d"
  while rest ~= "" do
    if not rest:find(pat) then return nil end
    rest = rest:sub(5)
  end
  return (s:gsub(sep == "." and "%." or ",", ""))
end

local function numeric(s, dec, exponent)
  if not exponent and s:find("^%d+$") then return tonumber(s) end
  local function number(x) return x and tonumber(exponent and x .. exponent or x) end
  s = s:gsub("_", "")
  local c, d = s:find(",[^,]*$"), s:find("%.[^.]*$")
  if c and d then
    local mark = c > d and "," or "."
    local int, frac = s:match("^(.*)%" .. mark .. "(%d+)$")
    local whole = int and thousands(int, mark == "," and "." or ",")
    return whole and number(whole .. "." .. frac)
  end
  local mark = c and "," or d and "."
  if not mark then return number(s) end
  local _, count = s:gsub("%" .. mark, "")
  if count > 1 then return number(thousands(s, mark)) end
  local int, frac = s:match("^(%d*)%" .. mark .. "(%d+)$")
  if not int then return nil end
  if #frac == 3 and #int >= 1 and #int <= 3 and int:sub(1, 1) ~= "0" and mark ~= dec then return number(int .. frac) end
  return number((int == "" and "0" or int) .. "." .. frac)
end

local function lex(s, dec, env)
  local t, i, n, stack, sp, done = {}, 1, #s, {}, false, 0
  local vars, funcs = env and env.vars or {}, env and env.funcs or {}
  local function push(k, v, extra)
    local tok = extra or {}
    tok.k, tok.v, tok.sp, tok.a = k, v, sp, i
    if k == "id" then tok.l = v:lower() end
    t[#t + 1], sp = tok, false
  end
  while i <= n do
    for k = done + 1, #t do
      t[k].b = i - 1
    end
    done = #t
    local c = s:sub(i, i)
    local u8 = s:match("^[\xC2-\xF4][\x80-\xBF]+", i)
    local fuel = s:match("^[Ll]/100 ?km", i)
    if c:find("%s") or (u8 and SPACE[u8]) then
      sp, i = true, i + (u8 and #u8 or 1)
    elseif fuel then
      push("id", "L/100km")
      i = i + #fuel
    elseif c:find("%d") or ((c == "." or dec == "," and c == ",") and s:find("^%d", i + 1)) then
      local b, digits = s:match("^0([xXbBoO])([%w_]+)", i)
      if b and digits:find("^[%x_]+$") then
        local clean = digits:gsub("_", "")
        if #clean * math.log(BASES[b], 2) > 53 then return nil end
        local v = tonumber(clean, BASES[b])
        if not v then return nil end
        push("num", v + 0.0, { base = BASES[b] })
        i = i + 2 + #digits
      else
        local call = stack[#stack] == "call" and dec ~= ","
        local m = s:match(call and "^[%d_.]*" or "^[%d_.,]*", i)
        m = m:gsub("[.,_]+$", "")
        local e = s:match("^[eE][+-]?%d+", i + #m)
        local v = numeric(m, dec, e)
        if not v then return nil end
        local frac = not e and s:match("^/(%d+)%s+%a", i + #m)
        local prev = t[#t]
        if frac and sp and prev and prev.k == "num" and v < tonumber(frac) and prev.v % 1 == 0 then
          prev.v = prev.v + v / tonumber(frac)
          i = i + #m + 1 + #frac
          prev.b, sp = i - 1, false
        elseif frac and m:find("^%d+$") and (#t == 0 or prev.k == "op" or prev.l and U.find(prev.v)) then
          push("num", v / tonumber(frac), { frac = true })
          i = i + #m + 1 + #frac
        else
          push("num", v + 0.0, { sci = e ~= nil })
          i = i + #m + (e and #e or 0)
        end
      end
    elseif TWO[s:sub(i, i + 1)] then
      push("op", TWO[s:sub(i, i + 1)])
      i = i + 2
    elseif u8 and SYMBOL[u8] then
      local v = SYMBOL[u8]
      if type(v) == "number" then
        local prev = t[#t]
        if prev and prev.k == "num" and prev.v % 1 == 0 then
          prev.v, prev.b, sp = prev.v + v, i + #u8 - 1, false
        else
          push("num", v, { frac = true })
        end
      elseif v:find("%a") then
        push("id", v)
      else
        push("op", v)
      end
      i = i + #u8
    elseif u8 and PRIME[u8] or c == "'" or c == '"' then
      push("id", u8 or c)
      i = i + (u8 and #u8 or 1)
    elseif c:find("[%a_$]") or u8 then
      local j = i
      while j <= n do
        local ch = s:sub(j, j)
        local w = s:match("^[\xC2-\xF4][\x80-\xBF]+", j)
        if ch:find("[%a_$]") then
          j = j + 1
        elseif w and not SYMBOL[w] and not PRIME[w] and not SPACE[w] then
          j = j + #w
        else
          break
        end
      end
      local w = s:sub(i, j - 1)
      local d = s:match("^%d+", j)
      local unit = (d == "2" or d == "3") and U.find(w)
      if d and (FUNCS[(w .. d):lower()] or vars[w .. d] ~= nil or funcs[w .. d]) and not s:find("^[%w.]", j + #d) then
        w, j = w .. d, j + #d
        push("id", w)
      elseif unit and not unit.cur and not s:find("^[%w.]", j + 1) then
        push("id", w)
        push("op", "^")
        push("num", tonumber(d))
        j = j + 1
      else
        push("id", w)
      end
      i = j
    elseif ("+-*/^()!%,;&|~=?"):find(c, 1, true) then
      if c == "(" then
        local prev = t[#t]
        stack[#stack + 1] = prev and prev.k == "id" and (FUNCS[prev.l] or funcs[prev.v]) and "call" or "group"
      elseif c == ")" then
        stack[#stack] = nil
      end
      push("op", c)
      i = i + 1
    else
      return nil
    end
  end
  for k = done + 1, #t do
    t[k].b = n
  end
  while t[#t] and t[#t].k == "op" and (t[#t].v == "=" or t[#t].v == "?") do
    t[#t] = nil
  end
  return t
end

local function peek(p, k)
  local i = p.i + (k or 0)
  if i <= p.j then return p.t[i] end
end
local function take(p)
  local t = peek(p)
  p.i = p.i + 1
  return t
end
local function op(t, v) return t and t.k == "op" and t.v == v end
local function word(t, w) return t and t.k == "id" and t.l == w end

local function var(p, t)
  local v = p.env and t.k == "id" and p.env.vars[t.v]
  if v ~= nil then return v end
end

local MAGNITUDE <const> = { K = "k", M = "mn", B = "bn" }

local function unit_of(p, t)
  if t.k ~= "id" or KEYWORD[t.l] or var(p, t) then return nil end
  local s = p.second[t.v] and U.SECOND[t.v]
  if MAGNITUDE[t.v] and not t.sp and p.money and p.i > 1 and p.t[p.i - 1].k == "num" then
    local a, b = p.t[p.i - 2], peek(p, 1)
    if a and a.l and (U.find(a.v) or {}).cur or b and b.l and (U.find(b.v) or {}).cur then s = MAGNITUDE[t.v] end
  end
  local d = U.find(s or t.v)
  if d and d.cur and not p.money then return nil end
  return d
end

local function lookup(p)
  local t = peek(p)
  if not t or t.k ~= "id" then return nil end
  local best, used = unit_of(p, t), 1
  local key, k = t.v, 1
  while k < 6 do
    local nx = peek(p, k)
    local sep = " "
    if op(nx, "-") and not nx.sp then
      local after = peek(p, k + 1)
      if not after or after.sp or after.k ~= "id" then break end
      sep, nx, k = "-", after, k + 1
    end
    if not nx or nx.k ~= "id" or (sep == " " and not nx.sp) then break end
    key, k = key .. sep .. nx.v, k + 1
    local d = U.phrase(key)
    if d and not (d.cur and not p.money) then
      best, used = d, k
    end
  end
  if best and best.kind.name ~= "number" and FUNCS[t.l] and op(peek(p, 1), "(") then return nil end
  return best, used
end

local function is_unit(p, k)
  local save = p.i
  p.i = p.i + (k or 0)
  local t = peek(p)
  local mod = t and (word(t, "square") or word(t, "sq") or word(t, "cubic") or word(t, "cu"))
  if mod then p.i = p.i + 1 end
  local d = lookup(p)
  p.i = save
  return d ~= nil
end

local function power(p)
  local t = peek(p)
  if op(t, "²") or word(t, "squared") then
    take(p)
    return 2
  end
  if op(t, "³") or word(t, "cubed") then
    take(p)
    return 3
  end
  if op(t, "^") then
    local sign, k = 1, 1
    if op(peek(p, 1), "-") then
      sign, k = -1, 2
    end
    local x = peek(p, k)
    if x and x.k == "num" and math.tointeger(x.v) then
      p.i = p.i + k + 1
      return sign * math.tointeger(x.v)
    end
  end
  return 1
end

local function read_unit(p)
  local pw = 1
  local t = peek(p)
  if word(t, "square") or word(t, "sq") then
    pw = 2
    take(p)
  elseif word(t, "cubic") or word(t, "cu") then
    pw = 3
    take(p)
  end
  local d, used = lookup(p)
  if not d then fail() end
  p.i = p.i + used
  p.units = p.units + 1
  return U.scaled(d, p.o), pw * power(p)
end

local function with_unit(q, d, pw)
  if d.scalar then return Q(q.n * d.f ^ pw, q.u, q.pct) end
  if q.pct then fail() end
  local u, k = merge(q.u, { { d = d, p = pw } }, 1)
  return Q(q.n * k, u)
end

local function money_first(p, t)
  if t.k ~= "id" then return nil end
  local d = U.find(t.v)
  local nx = peek(p)
  if d and d.cur and p.money and nx and nx.k == "num" and not KEYWORD[t.l] then return d end
end

local expr

local BINARY <const> = {
  ["|"] = { 1, function(a, b) return Q(int(a, "|") | int(b, "|")) end },
  xor = { 2, function(a, b) return Q(int(a, "xor") ~ int(b, "xor")) end },
  ["&"] = { 3, function(a, b) return Q(int(a, "&") & int(b, "&")) end },
  ["<<"] = { 4, function(a, b) return Q(int(a, "<<") << int(b, "<<")) end },
  [">>"] = { 4, function(a, b) return Q(int(a, ">>") >> int(b, ">>")) end },
  ["+"] = { 5, function(a, b) return add(a, b, 1) end },
  ["-"] = { 5, function(a, b) return add(a, b, -1) end },
  ["*"] = { 6, function(a, b) return mul(a, b, 1, true) end },
  ["/"] = { 6, function(a, b) return mul(a, b, -1, true) end, bare = true },
  mod = {
    6,
    function(a, b)
      local m = to(b, a.u, "divide")
      return Q(a.n - math.floor(a.n / m) * m, a.u)
    end,
  },
  of = {
    6,
    function(a, b)
      if not a.pct and not a.frac then fail() end
      return Q(a.n * b.n, b.u)
    end,
  },
  off = {
    6,
    function(a, b)
      if not a.pct then fail() end
      return Q(b.n * (1 - a.n), b.u)
    end,
  },
  on = {
    6,
    function(a, b)
      if not a.pct then fail() end
      return Q(b.n * (1 + a.n), b.u)
    end,
  },
  ["^"] = { 8, pow, right = true },
  choose = { 6, function(a, b) return FUNCS.ncr(a, b) end },
}
BINARY["and"], BINARY["or"] = BINARY["&"], BINARY["|"]
local IMPLICIT <const> = { 7, function(a, b) return mul(a, b, 1) end }
local WORDS <const> = {
  plus = "+",
  minus = "-",
  times = "*",
  over = "/",
  per = "/",
  modulo = "mod",
  mod = "mod",
  of = "of",
  off = "off",
  on = "on",
  xor = "xor",
  choose = "choose",
  ["and"] = "and",
  ["or"] = "or",
}

local function operand(p, k, implicit)
  local t = peek(p, k)
  if not t then return false end
  if t.k == "num" then return not implicit end
  if t.k == "op" then return t.v == "(" or (not implicit and (t.v == "-" or t.v == "+" or t.v == "~")) end
  if p.env and (var(p, t) or p.env.funcs[t.v]) then return true end
  if KEYWORD[t.l] then return false end
  if FUNCS[t.l] or CONST[t.l] or FRACTION[t.l] then return true end
  if (t.l == "square" or t.l == "cube") and word(peek(p, k + 1), "root") then return true end
  return not implicit and p.target and is_unit(p, k)
end

local function modulo(p)
  local next = peek(p, 1)
  return not op(next, "+") and not op(next, "-") and operand(p, 1)
end

local function binary(p)
  local t = peek(p)
  if not t then return nil end
  if t.k == "op" then
    if t.v == "%" then return modulo(p) and BINARY.mod, 1 end
    return BINARY[t.v], 1
  end
  if t.k ~= "id" then return nil end
  local l = t.l
  if (l == "divided" or l == "multiplied") and word(peek(p, 1), "by") then
    return BINARY[l == "divided" and "/" or "*"], 2
  end
  if l == "to" and word(peek(p, 1), "the") and word(peek(p, 2), "power") and word(peek(p, 3), "of") then
    return BINARY["^"], 4
  end
  if l == "raised" and word(peek(p, 1), "to") then
    local k = word(peek(p, 2), "the") and word(peek(p, 3), "power") and word(peek(p, 4), "of") and 5 or 2
    return BINARY["^"], k
  end
  if l == "x" then return not var(p, t) and operand(p, 1) and BINARY["*"], 1 end
  return WORDS[l] and BINARY[WORDS[l]], 1
end

local function call(p, name, f)
  f = f or FUNCS[name]
  local args = {}
  if op(peek(p), "(") then
    take(p)
    if not op(peek(p), ")") then
      repeat
        args[#args + 1] = expr(p, 0)
      until not ((op(peek(p), ",") or op(peek(p), ";")) and take(p))
    end
    if peek(p) then
      if not op(take(p), ")") then fail() end
    end
  else
    if X.PAREN[name] then fail() end
    if word(peek(p), "of") then take(p) end
    args[1] = expr(p, 7)
  end
  if f == FUNCS[name] then X.check(name, #args) end
  p.ops = p.ops + 1
  local ok, q = pcall(f, table.unpack(args))
  if ok then return q end
  if type(q) == "string" then fail() end
  error(q, 0)
end

local primary

local function user(p, def)
  return function(...)
    local args = { ... }
    if #args ~= #def.params then
      error(
        { dim = true, title = def.sig .. " needs " .. #def.params .. (#def.params == 1 and " value" or " values") },
        0
      )
    end
    local depth = (p.depth or 0) + 1
    if depth > 64 then error({ dim = true, title = "Too many nested calls" }, 0) end
    local vars = setmetatable({}, { __index = p.env.vars })
    for k, name in ipairs(def.params) do
      vars[name] = args[k]
    end
    local q = p.whole(
      def.t,
      1,
      #def.t,
      setmetatable({ env = { vars = vars, funcs = p.env.funcs }, depth = depth }, { __index = p.o })
    )
    return q
  end
end

local function postfix(p, q)
  while true do
    local t = peek(p)
    if not t then break end
    if op(t, "!") then
      take(p)
      q, p.ops = fact(q), p.ops + 1
    elseif (op(t, "%") and not modulo(p)) or word(t, "percent") or word(t, "pct") then
      take(p)
      if q.u or q.pct then fail() end
      q, p.ops = Q(q.n / 100, nil, true), p.ops + 1
    elseif op(t, "²") or op(t, "³") or word(t, "squared") or word(t, "cubed") then
      q, p.ops = pow(q, Q(power(p))), p.ops + 1
    elseif t.k == "id" and not q.pct and is_unit(p) then
      local last = q.u and q.u[#q.u].d
      local save = p.i
      local d, pw = read_unit(p)
      if last and (last.dimkey == d.dimkey or last.sym == "in") and not d.scalar then
        p.i = save
        break
      end
      q = with_unit(q, d, pw)
      if d.scalar then p.ops = p.ops + 1 end
      while op(peek(p), "/") and not peek(p).sp and peek(p, 1) and not peek(p, 1).sp and is_unit(p, 1) do
        take(p)
        local d2, pw2 = read_unit(p)
        q = with_unit(q, d2, -pw2)
      end
      while peek(p) and peek(p).k == "num" and is_unit(p, 1) do
        local n = take(p)
        local d2, pw2 = read_unit(p)
        q = add(q, with_unit(Q(n.v), d2, pw2), 1)
        p.ops, p.mixed = p.ops + 1, true
      end
    else
      break
    end
  end
  return q
end

function primary(p, bare)
  local t = take(p)
  if not t then fail() end
  if t.k == "num" then
    p.lits = p.lits + 1
    if t.base then p.base = t.base end
    if t.sci then p.ops = p.ops + 1 end
    local q = Q(t.v)
    q.frac = t.frac
    return q
  end
  if op(t, "(") then
    local q = expr(p, 0)
    if peek(p) and not op(take(p), ")") then fail() end
    return q
  end
  if t.k ~= "id" then fail() end
  local l = t.l
  local env = p.env
  if env then
    local def, paren = env.funcs[t.v], op(peek(p), "(")
    if def and (paren or var(p, t) == nil) then return call(p, t.v, user(p, def)) end
    local v = var(p, t)
    if v ~= nil and not (paren and FUNCS[l]) then
      if v.rates then error(v, 0) end
      if v.bad then error({ dim = true, title = v.bad }, 0) end
      p.lits, p.vars = p.lits + 1, true
      return Q(v.n, v.u, v.pct)
    end
  end
  if (l == "a" or l == "an" or l == "one") and FRACTION[(peek(p) or {}).l] then
    t = take(p)
    l = t.l
  end
  if FRACTION[l] then
    if word(peek(p), "of") then take(p) end
    p.ops = p.ops + 1
    local q = expr(p, 7)
    return Q(q.n * FRACTION[l], q.u, q.pct)
  end
  if (l == "square" or l == "cube") and word(peek(p), "root") then
    take(p)
    local f = l == "square" and "sqrt" or "cbrt"
    return call(p, f)
  end
  if FUNCS[l] and not ((bare or p.target) and is_unit(p, -1)) then return call(p, l) end
  if CONST[l] and (t.v == l or l ~= "e") then
    p.consts = p.consts + (l == "e" and 0 or 1)
    p.lits = p.lits + 1
    return Q(CONST[l])
  end
  local d = money_first(p, t)
  if d then
    local n = take(p)
    p.lits, p.units = p.lits + 1, p.units + 1
    return Q(n.v, { { d = d, p = 1 } })
  end
  if bare or p.target then
    p.i = p.i - 1
    local u, pw = read_unit(p)
    return with_unit(Q(1), u, pw)
  end
  fail()
end

local function prefix(p, bare)
  local t = peek(p)
  if op(t, "~") then
    take(p)
    p.ops = p.ops + 1
    return Q(~X.int(expr(p, 7), "~"))
  end
  if op(t, "-") or op(t, "+") then
    take(p)
    local q = expr(p, 7)
    return op(t, "-") and Q(-q.n, q.u, q.pct) or q
  end
  return postfix(p, primary(p, bare))
end

function expr(p, min, bare)
  local work = p.o.work
  if work then
    work.left = work.left - 1
    if work.pad then work.pad.left = work.pad.left - 1 end
    if work.left < 0 or work.pad and work.pad.left < 0 then error(LIMIT, 0) end
  end
  local left = prefix(p, bare)
  while true do
    local o, used = binary(p)
    if not o and operand(p, 0, true) then
      o, used = IMPLICIT, 0
    end
    if not o or o[1] < min then break end
    p.i = p.i + used
    p.ops = p.ops + 1
    local right = expr(p, o.right and o[1] or o[1] + 1, o.bare)
    left = o[2](left, right)
  end
  return left
end

local whole

local function state(t, i, j, o, target)
  return {
    t = t,
    i = i,
    j = j,
    target = target,
    second = o.second or {},
    money = o.money ~= false,
    lits = 0,
    ops = 0,
    units = 0,
    consts = 0,
    env = o.env,
    o = o,
    depth = o.depth,
    whole = whole,
  }
end

function whole(t, i, j, o, target)
  if i > j then fail() end
  local p = state(t, i, j, o, target)
  local q = expr(p, 0)
  if p.i <= j then fail() end
  return q, p
end

local RADIX <const> = {
  hex = 16,
  hexadecimal = 16,
  bin = 2,
  binary = 2,
  oct = 8,
  octal = 8,
  dec = 10,
  decimal = 10,
  sci = "sci",
  scientific = "sci",
  fraction = "frac",
  fractions = "frac",
  ["%"] = "pct",
  percent = "pct",
  percentage = "pct",
}
local PLACES <const> = { decimals = true, dp = true, places = true, digits = true }

local function target(t, i, j, o)
  local first = t[i]
  if i == j then
    local r = RADIX[first.l or first.v]
    if r then return { radix = r } end
  end
  if j == i + 1 and word(first, "scientific") and word(t[j], "notation") then return { radix = "sci" } end
  if first.k == "num" and math.tointeger(first.v) and j > i then
    local rest = {}
    for k = i + 1, j do
      rest[#rest + 1] = t[k].l or ""
    end
    local s = table.concat(rest, " ")
    if PLACES[s] or s == "decimal places" or s == "decimal digits" then
      return { places = math.min(math.tointeger(first.v), 20) }
    end
  end
  if word(first, "base") and j == i + 1 and t[j].k == "num" then
    local n = math.tointeger(t[j].v)
    if not n or n < 2 or n > 36 then error({ dim = true, title = "Choose a base from 2 to 36" }, 0) end
    return { radix = n }
  end
  if i == j and (word(first, "timespan") or word(first, "duration")) then
    return { mixed = { U.find("d"), U.find("h"), U.find("min"), U.find("s") } }
  end
  for k = i, j do
    local x = t[k]
    if x.k == "num" and not op(t[k - 1], "^") and not (op(t[k - 1], "-") and op(t[k - 2], "^")) then
      error({ dim = true, title = "Use just the target unit", subtitle = "Try 1 kg in g" }, 0)
    end
    if x.k == "id" and o.env and o.env.vars[x.v] then fail() end
  end
  local parts, from = {}, i
  for k = i, j + 1 do
    if k > j or word(t[k], "and") or op(t[k], ",") then
      parts[#parts + 1] = { from, k - 1 }
      from = k + 1
    end
  end
  if #parts == 1 then
    local p, defs = state(t, i, j, o, true), {}
    while p.i <= j do
      local d, used = lookup(p)
      if not d then break end
      p.i = p.i + used
      defs[#defs + 1] = U.scaled(d, o)
    end
    if p.i > j and #defs > 1 then
      local same = true
      for _, d in ipairs(defs) do
        same = same and d.dimkey == defs[1].dimkey and not d.off
      end
      if same then return { mixed = defs } end
    end
    local q = whole(t, i, j, o, true)
    if q.n ~= 1 then fail() end
    return { q = q }
  end
  local defs = {}
  for k, r in ipairs(parts) do
    local q = whole(t, r[1], r[2], o, true)
    if not q.u or #q.u ~= 1 or q.u[1].p ~= 1 or q.n ~= 1 then fail() end
    defs[k] = q.u[1].d
    if defs[k].dimkey ~= defs[1].dimkey then fail() end
  end
  return { mixed = defs }
end

local CONVERT <const> = { to = true, ["in"] = true, into = true, as = true, ["→"] = true }

local function convert(src, tg)
  if tg.radix or tg.places then
    if src.u then fail() end
    return { q = src, radix = tg.radix, places = tg.places, src = src }
  end
  if tg.mixed then
    if tg.mixed[1].cur then error({ dim = true, title = "Choose one target currency" }, 0) end
    local seen = {}
    for _, d in ipairs(tg.mixed) do
      if d.off or d.delta or d.kind.name == "temperature" or d.scalar or seen[d.f] then
        error({ dim = true, title = "Choose distinct units such as feet and inches" }, 0)
      end
      seen[d.f] = true
    end
    table.sort(tg.mixed, function(a, b) return a.f > b.f end)
    if not src.u then fail() end
    to(src, { { d = tg.mixed[1], p = 1 } }, "convert")
    return { q = src, mixed = tg.mixed, v = si(src), src = src }
  end
  local u = tg.q.u
  if not src.u and dim(u) ~= U.ANGLE then fail() end
  if not u then fail() end
  if src.u and src.u[1].d.delta then u = X.interval(u) end
  return { q = Q(to(src, u), u), src = src, conv = true }
end

local function attempt(t, o)
  local err
  for k = #t - 1, 2, -1 do
    local c = t[k]
    if CONVERT[c.l or c.v] then
      local ok, r = pcall(function()
        local src, p = whole(t, 1, k - 1, o)
        local tg = target(t, k + 1, #t, o)
        local res = convert(src, tg)
        res.p = p
        return res
      end)
      if ok then return r end
      if r == LIMIT then error(r, 0) end
      if type(r) == "table" and not err then err = r end
      if type(r) == "string" then error(r, 0) end
    end
  end
  local ok, q, p = pcall(whole, t, 1, #t, o)
  if ok then return { q = q, p = p } end
  if type(q) == "string" then error(q, 0) end
  error(err or q, 0)
end

local function evaluate(text, o)
  local t = lex(text, o.dec or ".", o.env)
  if not t or #t == 0 then fail() end
  if o.work and o.work.pad then
    o.work.lexed, o.work.tokens = text, t
  end
  local ok, r = pcall(attempt, t, o)
  if ok then return r end
  if type(r) == "table" and r.dim and r ~= LIMIT then
    local tried = {}
    for _, tok in ipairs(t) do
      if tok.k == "id" and U.SECOND[tok.v] and not tried[tok.v] then
        tried[tok.v] = true
        local second = { [tok.v] = true }
        local ok2, r2 = pcall(attempt, t, setmetatable({ second = second }, { __index = o }))
        if ok2 then return r2 end
        if r2 == LIMIT or type(r2) == "table" and r2.rates then error(r2, 0) end
      end
    end
  end
  error(r, 0)
end

local LEAD <const> = {
  "what is ",
  "what's ",
  "whats ",
  "how much is ",
  "calculate ",
  "calc ",
  "compute ",
  "convert ",
  "evaluate ",
  "solve ",
}

local function strip(s)
  s = s:match("^[%s=]*(.-)[%s=?]*$")
  local l = s:lower()
  for _, w in ipairs(LEAD) do
    if l:sub(1, #w) == w then return strip(s:sub(#w + 1)) end
  end
  return s
end

local function noise(s)
  if
    s:find("^%d%d%d%d[-/.]%d%d?[-/.]%d%d?$")
    or s:find("^%d%d?[-/.]%d%d?[-/.]%d%d%d%d$")
    or s:find("^%d%d?/%d%d?/%d%d$")
  then
    return true
  end
  if s:find("^%+?[%d%-]+$") and #s >= 8 and (s:find("%d%d%d%-%d%d%d%d$") or s:find("^%d%d%d%d%-%d%d%d%d$")) then
    return true
  end
  return s:find("%f[%w]%d*1st%f[%W]") ~= nil
end

local RATIO <const> = {
  { "^(.-)%s+is%s+what%s*%%%s+of%s+(.+)$" },
  { "^(.-)%s+is%s+what%s+percent%a*%s+of%s+(.+)$" },
  { "^(.-)%s+as%s+an?%s+percent%a*%s+of%s+(.+)$" },
  { "^(.-)%s+as%s+a?%s*%%%s+of%s+(.+)$" },
  { "^what%s*%%%s+of%s+(.-)%s+is%s+(.+)$", swap = true },
  { "^what%s+percent%a*%s+of%s+(.-)%s+is%s+(.+)$", swap = true },
}

local function slices(l, s, pat)
  local a1, a2, b1, b2 = l:match((pat:gsub("%(%.([-+])%)", "().%1()")))
  if a1 then return s:sub(a1, a2 - 1), s:sub(b1, b2 - 1) end
end

local function value(text, o)
  local t = lex(text, o.dec or ".", o.env)
  if not t or #t == 0 then fail() end
  return (whole(t, 1, #t, o))
end

local function ratio(s, o)
  local l = s:lower()
  for _, r in ipairs(RATIO) do
    local a, b = slices(l, s, r[1])
    if a then
      if r.swap then
        a, b = b, a
      end
      local x, y = value(a, o), value(b, o)
      if dim(x.u) ~= dim(y.u) then mismatch("compare", x.u, y.u) end
      local money = dim(y.u) == U.MONEY
      local d = money and y.n or si(y)
      if d == 0 then fail() end
      return { q = Q((money and to(x, y.u) or si(x)) / d, nil, true), p = { ops = 1, lits = 2, units = 0, consts = 0 } }
    end
  end
  local a, b = slices(l, s, "^(.-)%s+is%s+(.-)%s+of%s+what$")
  if a then
    local x, y = value(a, o), value(b, o)
    if not y.pct or y.n == 0 then fail() end
    return { q = Q(x.n / y.n, x.u), p = { ops = 1, lits = 2, units = 0, consts = 0 } }
  end
  a, b = slices(l, s, "^how%s+many%s+(.-)%s+a?r?e?%s*in%s+(.+)$")
  if a then
    b = b:gsub("^[Aa][Nn]?%s+", "1 "):gsub("^[Oo]ne%s+", "1 ")
    return evaluate(b .. " to " .. a, o)
  end
end

local function practical(s, o)
  local l = s:lower()
  local split, count = l:match("()%s+split%s+(%d+)%s*%a*$")
  if not split then
    split, count = l:match("()%s+split%s+between%s+(%d+)%s*%a*$")
  end
  if split then
    count = tonumber(count)
    if count < 1 or count > 1e9 then error({ dim = true, title = "Use a positive whole number for the split" }, 0) end
    if not (l:match("%d$") or l:match(" people$") or l:match(" ways?$")) then fail() end
    s, l = s:sub(1, split - 1), l:sub(1, split - 1)
  end
  local function result(q, notes)
    if split then
      notes[#notes + 1] = { "Total", q }
      q = Q(q.n / count, q.u)
    end
    return { q = q, notes = notes, split = count, p = { ops = 1, lits = 2, units = 0, consts = 0 } }
  end
  local pct, kind, dir, at = l:match("^([%d.,]+)%%%s+(%a+)%s+(%a+)%s+()")
  if (kind == "tip" or kind == "tax" or kind == "vat") and (dir == "on" or dir == "in" or dir == "of") then
    local v, amount = numeric(pct, o.dec or "."), value(s:sub(at), o)
    if not v or amount.pct or amount.u and dim(amount.u) ~= U.MONEY then fail() end
    local rate = v / 100
    local base = dir == "in" and amount.n / (1 + rate) or amount.n
    local extra, total = Q(base * rate, amount.u), Q(base * (1 + rate), amount.u)
    local label = kind == "tip" and "Tip" or kind == "tax" and "Tax" or "VAT"
    if dir ~= "on" and not split then return result(extra, { { "Net", Q(base, amount.u) }, { "Total", total } }) end
    return result(total, { { label, extra } })
  end
  local start, rate, suffix = l:match("()%s*%+%s*([%d.,]+)%%%s+(%a+)$")
  if start and (suffix == "tax" or suffix == "tip" or suffix == "vat") then
    return practical(rate .. "% " .. suffix .. " on " .. s:sub(1, start - 1) .. (split and " split " .. count or ""), o)
  end
  if split then return result(value(s, o), {}) end
  local size, speed = slices(l, s, "^transfer%s+(.+)%s+at%s+(.+)$")
  if size then
    local a, b = value(size, o), value(speed, o)
    if dim(a.u) ~= U.find("B").dimkey or dim(b.u) ~= U.find("bps").dimkey or a.n < 0 or b.n <= 0 then fail() end
    local r = result(Q(si(a) / si(b), { { d = U.find("s"), p = 1 } }), {})
    r.mixed, r.v = { U.find("d"), U.find("h"), U.find("min"), U.find("s") }, r.q.n
    return r
  end
end

local function define(text, o)
  local env = o.env
  local name, params, body = text:match("^%s*([%a_][%w_]*)%s*%(([%w_,;%s]*)%)%s*=%s*([^=].-)%s*$")
  if name and not FUNCS[name:lower()] or name and env.funcs[name] then
    local list = {}
    for w in params:gmatch("[^,;]+") do
      local id = w:match("^%s*([%a_][%w_]*)%s*$")
      if not id then return nil end
      list[#list + 1] = id
    end
    local sig = name .. "(" .. table.concat(list, ", ") .. ")"
    local def = { params = list, sig = sig, body = body }
    local previous = env.funcs[name]
    env.funcs[name] = def
    def.t = lex(body, o.dec or ".", env)
    if not def.t or #def.t == 0 then
      env.funcs[name] = previous
      return nil
    end
    return { def = sig }
  end
  name, body = text:match("^%s*([%a_][%w_]*)%s*=%s*([^=].-)%s*$")
  if not name or CONVERT[name] then return nil end
  local r, err = M.run(body, o)
  if r and r.q then
    env.vars[name] = r.q
    r.name = name
  elseif name ~= "ans" then
    env.vars[name] = err and err.rates and err or { bad = "Fix the value of " .. name }
  end
  return r, err
end

local BARE <const> = { pi = true, tau = true, phi = true, e = true, many = true }
local function plausible(text)
  for w in text:gmatch("%a+") do
    if BARE[w] or BARE[w:lower()] then return true end
  end
  return false
end

function M.run(text, o)
  o = o or {}
  if #text > 300 then return nil end
  text = text:match("^%s*(.-)%s*$")
  if not o.work then o = setmetatable({ work = { left = 4096 } }, { __index = o }) end
  if o.env and text:find("=", 1, true) and not text:find("^%s*=") and not text:find("=[%s?]*$") then
    local r, err = define(text, o)
    if r or err then return r, err end
  end
  if not (o.env or text:find("[%d\128-\255]") or plausible(text)) then return nil end
  local s = strip(text)
  if s == "" or #s > 300 then return nil end
  local l = s:lower()
  if
    not (
      o.env
      or s:find("%d")
      or s:find("\194[\188-\190]")
      or s:find("\226\133[\147\148]")
      or l:find("^how many ")
      or s:find("[πτφ]")
      or l:find("%f[%a]pi%f[%A]")
      or l:find("%f[%a]tau%f[%A]")
      or l:find("%f[%a]phi%f[%A]")
      or s:find("%f[%a]e%f[%A]")
    )
  then
    return nil
  end
  if not o.env and not text:find("=$") and text == s and noise(s) then return nil end
  local start, base, unit
  if l:find("p[xi]$") then
    start, base, unit = l:match("()%s+at%s+([%d.,]+)%s*(%a+)$")
    if not start then
      start, base, unit = l:match("()%s*@%s*([%d.,]+)%s*(%a+)$")
    end
  end
  if unit == "px" or unit == "ppi" or unit == "dpi" then
    base = numeric(base, o.dec or ".")
    if not base or base <= 0 or base > 1e9 then return nil end
    s = s:sub(1, start - 1)
    o = setmetatable({ [unit == "px" and "em" or "ppi"] = base }, { __index = o })
  end
  local reads = X.rate_reads
  local ok, r
  if l:find("%s") and l:find("%a") then
    ok, r = pcall(function() return practical(s, o) or ratio(s, o) or evaluate(s, o) end)
  else
    ok, r = pcall(evaluate, s, o)
  end
  if not ok then
    if type(r) == "table" then return nil, r end
    if type(r) == "string" then error(r, 0) end
    return nil
  end
  if r.q.n ~= r.q.n or math.abs(r.q.n) == math.huge or r.q.pct and math.abs(r.q.n * 100) == math.huge then
    return nil,
      {
        dim = true,
        title = s:find("/%s*0%f[^%d.]") and "Division by zero" or "Not a finite number",
        subtitle = "Check the values and operation",
      }
  end
  local p = r.p
  r.rates, r.em, r.ppi = reads ~= X.rate_reads, o.em, o.ppi
  r.trivial = not r.conv
    and not r.mixed
    and not r.radix
    and not r.places
    and p.ops == 0
    and p.consts == 0
    and not p.base
    and p.lits <= 1
  r.alone = r.trivial and p.units > 0
  r.input = text
  return r
end

local CONVERT_WORDS <const> = { to = true, ["in"] = true, into = true, as = true, ["→"] = true, ["and"] = true }
local WORDY <const> = {
  what = true,
  is = true,
  the = true,
  how = true,
  many = true,
  much = true,
  calculate = true,
  calc = true,
  compute = true,
  convert = true,
  evaluate = true,
  solve = true,
  ["what's"] = true,
  power = true,
  raised = true,
  root = true,
  square = true,
  cube = true,
  sq = true,
  cubic = true,
  cu = true,
  notation = true,
  decimal = true,
  a = true,
  an = true,
  one = true,
  by = true,
}

function M.tokens(text, o)
  if #text > 300 then return {}, {}, 0 end
  o = o or {}
  local work = o.work
  local t = work and work.lexed == text and work.tokens or lex(text, o.dec or ".", o.env)
  if not t then return {}, {}, 0 end
  local p = state(t, 1, #t, o, true)
  local out, unknown, ops, k = {}, {}, 0, 1
  local function add(a, b, kind) out[#out + 1] = { a, b, kind } end
  while k <= #t do
    local tok, used = t[k], 1
    local prev, nx = t[k - 1], t[k + 1]
    if tok.k == "num" then
      if not (prev and prev.a == tok.a) then add(tok.a, tok.b, "number") end
    elseif tok.k == "op" then
      if not (prev and prev.a == tok.a) then add(tok.a, tok.b, "operator") end
      if not ("(),?"):find(tok.v, 1, true) then ops = ops + 1 end
    else
      local l = tok.l
      p.i = k
      local d, n = lookup(p)
      local after_num = prev and (prev.k == "num" or op(prev, ")"))
      if p.env and (var(p, tok) ~= nil or p.env.funcs[tok.v]) then
        add(tok.a, tok.b, p.env.funcs[tok.v] and op(nx, "(") and "function" or "variable")
      elseif d and after_num and not (CONVERT_WORDS[l] and not (l == "in" and (not nx or prev.k == "num"))) then
        used = n
        add(tok.a, t[k + n - 1].b, "unit")
      elseif CONVERT_WORDS[l] or RADIX[l] or PLACES[l] or WORDY[l] or KEYWORD[l] or FRACTION[l] then
        add(tok.a, tok.b, (l == "in" and not nx and prev) and "unit" or "keyword")
      elseif FUNCS[l] then
        add(tok.a, tok.b, "function")
      elseif CONST[l] then
        add(tok.a, tok.b, "variable")
      elseif d then
        used = n
        add(tok.a, t[k + n - 1].b, "unit")
      else
        unknown[#unknown + 1] = tok.v
      end
    end
    k = k + used
  end
  return out, unknown, ops
end

local known <const> = {}
function M.unit(text)
  local q = known[text]
  if q == nil then
    local t = lex(text, ".")
    local ok, r = pcall(target, t, 1, #t, {})
    q = ok and r.q or false
    known[text] = q
  end
  return q or nil
end

M.si, M.dim, M.Q, M.to = si, dim, Q, to

return M
