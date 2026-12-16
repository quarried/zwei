local M = {}

local function opt(key, default) return zwei.option.get("calc." .. key, default) end

local system

function M.options()
  local decimal = opt("decimal", "system")
  if decimal == "system" and not system then
    system = not zwei.headless and _zwei_native.host("bar", { op = "decimal" }) or "."
  end
  local comma = decimal == "comma" or decimal == "system" and system == ","
  return {
    places = opt("precision", 10),
    group = opt("grouping", true),
    dec = comma and "," or ".",
    money = opt("currency", true),
  }
end

function M.eval(expr, opts)
  if type(expr) ~= "string" then return nil, "Pass the expression as a string" end
  local P, F = require "zwei.builtin.calc.parse", require "zwei.builtin.calc.format"
  require("zwei.builtin.calc.rates").load()
  local o = M.options()
  for k, v in pairs(opts or {}) do
    o[k] = v
  end
  local ok, r, err = pcall(P.run, expr, o)
  if not ok then return nil, tostring(r) end
  if not r then return nil, err and (err.title or err.rates and "No exchange rates yet") or nil end
  if r.def then return { title = r.def, plain = r.def, short = r.def, kind = "function" } end
  local shown, rec = pcall(F.result, r, o)
  if not shown or not rec then
    if r.name then o.env.vars[r.name] = { bad = "Fix the value of " .. r.name } end
    return nil, "Can’t show this result in that format"
  end
  if o.env then o.env.vars.ans = r.q end
  return {
    value = rec.value,
    unit = rec.unit,
    title = rec.title,
    plain = rec.plain,
    short = rec.short,
    subtitle = rec.subtitle,
    kind = rec.kind,
  }
end

function M.pad(text, opts)
  require("zwei.builtin.calc.rates").load()
  local o = M.options()
  for k, v in pairs(opts or {}) do
    o[k] = v
  end
  return (require("zwei.builtin.calc.pad").eval(text, o))
end

return M
