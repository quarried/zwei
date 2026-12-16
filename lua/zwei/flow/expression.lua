local values <const> = require "zwei.flow.values"

local FILTERS <const> = {
  url = function(s) return zwei.url.encode(s) end,
  upper = string.upper,
  lower = string.lower,
  trim = function(s) return zwei.str.trim(s) end,
  title = function(s) return zwei.str.title(s) end,
  slug = function(s) return zwei.str.slug(s) end,
  base64 = function(s) return zwei.str.b64(s) end,
  html = function(s) return zwei.str.html(s) end,
  json = function(s) return zwei.json.encode(s) end,
  sh = function(s) return zwei.str.shell(s) end,
  q = function(s) return string.format("%q", s) end,
  len = function(s) return tostring(utf8.len(s) or #s) end,
}

local function lookup(k, input, ctx, cfg)
  if k == "input" then return input, true end
  local sub = k:match("^input%.(.+)$")
  if sub then return zwei.tbl.get(type(input) == "table" and input or {}, sub), true end
  if k == "count" then return type(input) == "table" and #input or (input ~= nil and 1 or 0), true end
  if k == "clip" then
    if ctx.clip == nil then ctx.clip = zwei.clip.safe_text() or "" end
    return ctx.clip, true
  end
  if k == "date" then return os.date("%Y-%m-%d"), true end
  if k == "time" then return os.date("%H:%M"), true end
  if k == "now" then return os.time(), true end
  if k == "flow" then return ctx.flow.meta.name or "", true end
  local var = k:match("^var%.(.+)$")
  if var then return zwei.tbl.get(ctx.vars, var), true end
  local v = cfg and cfg[k]
  if v ~= nil and type(v) ~= "table" and type(v) ~= "function" then return v, true end
  local head = k:match("^[^.]+")
  if ctx.vars[head] ~= nil then return zwei.tbl.get(ctx.vars, k), true end
  return nil, false
end

local function expand(s, input, ctx, cfg)
  if type(s) ~= "string" then return s end
  return (
    s:gsub("{([%w_.*-]+)([|%w_]*)}", function(k, filters)
      local v, known = lookup(k, input, ctx, cfg)
      if not known then return nil end
      local out = values.show(v)
      for f in filters:gmatch("[^|]+") do
        local fn = FILTERS[f]
        if fn then out = fn(type(v) == "table" and f == "json" and v or out) end
      end
      return out
    end)
  )
end

local function value(s, input, ctx, cfg)
  if type(s) == "string" then
    local k = s:match("^{([%w_.*-]+)}$")
    if k then
      local v, known = lookup(k, input, ctx, cfg)
      if known then return v end
    end
  end
  return expand(s, input, ctx, cfg)
end

local exprs <const> = setmetatable({}, { __mode = "v" })

local function compile(src)
  local c = exprs[src]
  if c == nil then
    local fn, err = load("local _ENV = ...\nreturn " .. src, "=expression", "t")
    c = fn or err
    if fn then exprs[src] = fn end
  end
  if type(c) == "string" then error("can't read expression " .. src .. ": " .. c:gsub("^[^:]*:%d+: ", ""), 0) end
  return c
end

local function eval(src, input, ctx, extra)
  if type(src) == "function" then return src(input, ctx) end
  if type(src) ~= "string" then return src end
  local vars = ctx.vars
  local env = setmetatable({ input = input, num = tonumber(input), vars = vars, ctx = ctx }, {
    __index = function(_, k)
      if extra and extra[k] ~= nil then return extra[k] end
      local v = vars[k]
      if v ~= nil then return v end
      v = math[k]
      if v ~= nil then return v end
      return _G[k]
    end,
  })
  return compile(src)(env)
end

local function tester(t, ctx)
  if type(t) == "function" then
    return function(x) return values.truthy(t(x, ctx)) end
  end
  if t == nil or t == "" then return values.truthy end
  if type(t) == "string" then
    return function(x) return values.truthy(eval(t, x, ctx)) end
  end
  return function(x) return x == t end
end

return {
  expand = expand,
  value = value,
  lookup = lookup,
  compile = compile,
  eval = eval,
  tester = tester,
}
