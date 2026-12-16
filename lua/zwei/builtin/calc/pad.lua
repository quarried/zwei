local P <const> = require "zwei.builtin.calc.parse"
local F <const> = require "zwei.builtin.calc.format"
local X <const> = require "zwei.builtin.calc.qty"

local M = {}

local AGG <const> = { sum = "sum", total = "sum", average = "avg", avg = "avg" }
local MAX_BYTES <const>, MAX_LINES <const>, MAX_WORK <const> = 512 * 1024, 5000, 150000

local function split(line)
  if line:find("^%s*#") then return { heading = true } end
  local c = line:find("//", 1, true)
  local body = c and line:sub(1, c - 1) or line
  local label = body:match("^%s*%a[^:]-:%s+")
  local off = label and #label + 1 or 1
  return { expr = body:sub(off), off = off, comment = c }
end

local function total(a, q)
  if not a or a.bad or a.rates then return a or q end
  local ok, v = pcall(X.add, a, q, 1)
  if ok or type(v) == "table" and v.rates then return v end
  return { bad = "Can't add these units" }
end

local function why(r, err, expr, o)
  if type(err) == "table" then
    if err.dim then return err.title end
    if err.rates then return o.rate_error or "No exchange rates yet" end
  end
  if r then
    local n = r.q and r.q.n
    if n and n == n and math.abs(n) ~= math.huge then return "Can't show this result that way" end
    return expr:find("/", 1, true) and "Division by zero" or "Not a finite number"
  end
  if #expr > 300 then return expr:find("%d") and "Use at most 300 bytes per calculation" or nil end
  local _, unknown, ops = P.tokens(expr, o)
  if #unknown == 1 and ops > 0 then return "Unknown name " .. unknown[1] end
  if expr:match("^%s*[%a_][%w_]*%s*=") or expr:match("^%s*[%d.+-]") and (ops > 0 or expr:find("[+*/^=]")) then
    return "Check the expression"
  end
end

local memo = { text = {} }

local function signature(o)
  local keys = {}
  for k, v in pairs(o) do
    if type(v) ~= "table" and type(v) ~= "function" then keys[#keys + 1] = k .. "=" .. tostring(v) end
  end
  table.sort(keys)
  local R = package.loaded["zwei.builtin.calc.rates"]
  return table.concat(keys, ";"), R and R.current
end

function M.eval(text, o, rate_error)
  o = o or {}
  text = text or ""
  local limited = #text > MAX_BYTES
  if limited then
    local endline = text:sub(1, MAX_BYTES):match("^.*()\n") or 0
    text = text:sub(1, endline)
  end
  local src = {}
  for line in (limited and text or text .. "\n"):gmatch("([^\n]*)\n") do
    if #src == MAX_LINES then
      limited = true
      break
    end
    src[#src + 1] = line
  end
  local sig, rates = signature(o)
  local keep = 0
  if memo.sig == sig then
    while keep < #src and keep < #memo.text and src[keep + 1] == memo.text[keep + 1] do
      keep = keep + 1
    end
    if memo.fx and (memo.rates ~= rates or memo.rate_error ~= rate_error) then keep = math.min(keep, memo.fx - 1) end
    if keep == #src and keep == #memo.text and limited == memo.limited then return memo.out, memo.fx, memo.missing end
  end
  local fx = memo.fx and memo.fx <= keep and memo.fx or nil
  local missing = memo.missing and memo.missing <= keep and memo.missing or nil
  local after = memo.after or {}
  local snap = keep > 0 and after[keep] or nil
  local res, row, sum, count = {}, 0, nil, 0
  local bindings, changes = { vars = {}, funcs = {} }, {}
  local work = { left = MAX_WORK }
  local lines, spans, pos = {}, {}, 1
  if snap then
    table.move(memo.out.lines, 1, keep, 1, lines)
    table.move(memo.out.spans, 1, snap.spans, 1, spans)
    table.move(memo.res, 1, keep, 1, res)
    pos, sum, count = snap.pos, snap.sum, snap.count
    work.left = snap.work
    table.move(memo.changes, 1, snap.changes, 1, changes)
    for i = 1, snap.changes do
      local c = changes[i]
      bindings[c[1]][c[2]] = c[3]
    end
  else
    keep, after = 0, {}
  end
  local function special(k)
    if k == "prev" then return res[row - 1] end
    local agg = AGG[k:lower()]
    if agg then
      if not sum then return P.Q(0) end
      return agg == "avg" and sum.n and P.Q(sum.n / count, sum.u, sum.pct) or sum
    end
    local n = k:match("^line(%d+)$")
    return n and res[tonumber(n)] or nil
  end
  local function bind(which, fallback)
    return setmetatable({}, {
      __index = function(_, k)
        local v = bindings[which][k]
        if v == nil and fallback then return fallback(k) end
        return v
      end,
      __newindex = function(_, k, v)
        bindings[which][k] = v
        changes[#changes + 1] = { which, k, v }
      end,
    })
  end
  local env = { vars = bind("vars", special), funcs = bind("funcs") }
  local po = setmetatable({ env = env, work = { pad = work }, rate_error = rate_error }, { __index = o })
  for n = keep + 1, #src do
    row = n
    local reads = X.rate_reads
    local line, start = src[n], pos
    pos = pos + #line + 1
    local L = { kind = "blank" }
    lines[n] = L
    local sp = not line:find("^%s*$") and split(line)
    if not sp or sp.heading then
      sum, count = nil, 0
      if sp then L.kind = "heading" end
    else
      if sp.comment then spans[#spans + 1] = { start + sp.comment - 1, start + #line - 1, "comment" } end
      local expr = sp.expr
      if not expr:find("%S") then
        L.kind = "comment"
      else
        po.work.left, po.work.lexed, po.work.tokens = 4096, nil, nil
        local ok, r, err = pcall(P.run, expr, po)
        if not ok then
          zwei.log.warn("calc pad: " .. tostring(r))
          r, err = nil, nil
        end
        if r and r.def then
          L.kind = "def"
        elseif r and r.q then
          local fine, rec = pcall(F.result, r, o)
          if not fine then rec = nil end
          if rec then
            L.kind, L.text, L.plain = "result", rec.title, rec.plain
            if rec.short ~= rec.title then L.short = rec.short end
            res[n], env.vars.ans = r.q, r.q
            if not AGG[expr:lower():match("^%s*(.-)%s*$")] then
              sum, count = total(sum, r.q), count + 1
            end
          else
            if r.name then env.vars[r.name] = { bad = "Fix the value of " .. r.name } end
            L.kind, L.err = "error", why(r, nil, expr, po)
          end
        else
          if err and err.rates then
            res[n], sum, missing = err, err, missing or n
          end
          L.err = why(nil, err, expr, po)
          L.kind = L.err and "error" or "prose"
        end
        if L.kind == "error" and not (sum and (sum.bad or sum.rates)) then
          sum = { bad = "Fix line " .. n .. " to complete the total" }
        end
        if L.kind ~= "prose" then
          local base = start + sp.off - 2
          for _, s in ipairs((P.tokens(expr, po))) do
            spans[#spans + 1] = { base + s[1], base + s[2], s[3] }
          end
        end
      end
    end
    if not fx and X.rate_reads ~= reads then fx = n end
    after[n] = { spans = #spans, sum = sum, count = count, pos = pos, changes = #changes, work = work.left }
  end
  for k = #src + 1, #after do
    after[k] = nil
  end
  if limited then lines[#src + 1] = { kind = "error", err = "Pad evaluation limit reached" } end
  local out = { lines = lines, spans = spans }
  memo.text, memo.sig, memo.rates, memo.after, memo.res, memo.out = src, sig, rates, after, res, out
  memo.changes, memo.limited = changes, limited
  memo.fx, memo.rate_error, memo.missing = fx, rate_error, missing
  return out, fx, missing
end

return M
