local M = {}

function M.map(t, f)
  local out = {}
  for i, v in ipairs(t) do
    out[i] = f(v, i)
  end
  return out
end

function M.filter(t, f)
  local out = {}
  for i, v in ipairs(t) do
    if f(v, i) then out[#out + 1] = v end
  end
  return out
end

function M.find(t, f)
  for i, v in ipairs(t) do
    if f(v, i) then return v, i end
  end
end

function M.index(t, v)
  for i, x in ipairs(t) do
    if x == v then return i end
  end
end

function M.keys(t)
  local out = {}
  for k in pairs(t) do
    out[#out + 1] = k
  end
  table.sort(out, function(a, b)
    local na, nb = type(a) == "number", type(b) == "number"
    if na and nb then return a < b end
    if na ~= nb then return na end
    return tostring(a) < tostring(b)
  end)
  return out
end

function M.sort(t, key)
  local f = type(key) == "function" and key or key and function(v) return v[key] end or function(v) return v end
  table.sort(t, function(a, b) return f(a) < f(b) end)
  return t
end

function M.uniq(t, key)
  local seen, out = {}, {}
  for _, v in ipairs(t) do
    local k = v
    if key ~= nil and v[key] ~= nil then k = v[key] end
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = v
    end
  end
  return out
end

function M.merge(a, b)
  for k, v in pairs(b) do
    a[k] = v
  end
  return a
end

function M.copy(t, deep)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do
    out[k] = deep and M.copy(v, true) or v
  end
  return setmetatable(out, getmetatable(t))
end

function M.slice(t, a, b) return { table.unpack(t, a, b or #t) } end

function M.sum(t, f)
  local n = 0
  for _, v in ipairs(t) do
    n = n + (f and f(v) or v)
  end
  return n
end

local function steps(path)
  if type(path) ~= "string" then return { path } end
  path = path:gsub("^%$%.?", ""):gsub("%[%*%]", ".*")
  path = path:gsub("%[(%d+)%]", function(i) return "." .. (tonumber(i) + 1) end)
  path = path:gsub("%[[\"']([^\"']*)[\"']%]", ".%1")
  local out = {}
  for part in path:gmatch("[^.]+") do
    out[#out + 1] = tonumber(part) or part
  end
  return out
end

local function dig(v, parts, i)
  for k = i, #parts do
    local p = parts[k]
    if type(v) ~= "table" then return nil end
    if p == "*" then
      local out = {}
      for _, x in ipairs(v) do
        local r = dig(x, parts, k + 1)
        if r ~= nil then out[#out + 1] = r end
      end
      return out
    end
    if type(p) == "number" and p < 0 then p = #v + p + 1 end
    v = v[p]
  end
  return v
end

function M.get(t, path)
  if path == nil or path == "" then return t end
  return dig(t, steps(path), 1)
end

function M.set(t, path, value)
  local parts = steps(path)
  local cur = t
  for i = 1, #parts - 1 do
    local p = parts[i]
    if type(cur[p]) ~= "table" then cur[p] = {} end
    cur = cur[p]
  end
  cur[parts[#parts]] = value
  return t
end

function M.range(a, b, step)
  if b == nil then
    a, b = 1, a
  end
  step = step or (a <= b and 1 or -1)
  local out = {}
  if step == 0 then return out end
  local limit <const> = 1000000
  local function too_many() error("Use a range of at most 1,000,000 values", 0) end
  if (b * 1.0 - a) / step >= limit then too_many() end
  for i = a, b, step do
    if #out >= limit then too_many() end
    out[#out + 1] = i
  end
  return out
end

function M.reverse(t)
  local out = {}
  for i = #t, 1, -1 do
    out[#out + 1] = t[i]
  end
  return out
end

function M.flatten(t, deep)
  local out = {}
  local function add(list, d)
    for _, v in ipairs(list) do
      if type(v) == "table" and (#v > 0 or next(v) == nil) and (d == 0 or deep) then
        add(v, d + 1)
      else
        out[#out + 1] = v
      end
    end
  end
  add(t, 0)
  return out
end

function M.shuffle(t)
  local out = { table.unpack(t) }
  for i = #out, 2, -1 do
    local j = math.random(i)
    out[i], out[j] = out[j], out[i]
  end
  return out
end

function M.values(t)
  local out = {}
  for _, k in ipairs(M.keys(t)) do
    out[#out + 1] = t[k]
  end
  return out
end

function M.count(t, f)
  local n = 0
  for i, v in ipairs(t) do
    if not f or f(v, i) then n = n + 1 end
  end
  return n
end

local function pick(t, key, better)
  local best, bv
  for _, v in ipairs(t) do
    local x = v
    if type(key) == "function" then
      x = key(v)
    elseif key ~= nil then
      x = M.get(v, key)
    end
    if x ~= nil and (bv == nil or better(x, bv)) then
      best, bv = v, x
    end
  end
  return best, bv
end

function M.min(t, key)
  return pick(t, key, function(a, b) return a < b end)
end
function M.max(t, key)
  return pick(t, key, function(a, b) return a > b end)
end

function M.group(t, key)
  local out = {}
  for _, v in ipairs(t) do
    local k
    if type(key) == "function" then
      k = key(v)
    else
      k = M.get(v, key)
    end
    if k ~= nil then
      local list = out[k]
      if not list then
        list = {}
        out[k] = list
      end
      list[#list + 1] = v
    end
  end
  return out
end

return M
