local function list(v)
  if type(v) == "table" then return v end
  if v == nil then return {} end
  return { v }
end

local function scalars(t)
  if #t == 0 and next(t) ~= nil then return false end
  for _, v in ipairs(t) do
    if type(v) == "table" then return false end
  end
  return true
end

local function show(v)
  if v == nil then return "" end
  if type(v) == "table" then
    if scalars(v) then
      local out = {}
      for i, x in ipairs(v) do
        out[i] = tostring(x)
      end
      return table.concat(out, " ")
    end
    return zwei.json.encode(v)
  end
  return tostring(v)
end

local function plain(v, depth)
  depth = depth or 0
  local t = type(v)
  if t == "table" and depth < 8 then
    local out = {}
    for k, x in pairs(v) do
      if type(k) == "string" or type(k) == "number" then out[k] = plain(x, depth + 1) end
    end
    return out
  end
  if t == "function" or t == "userdata" or t == "thread" or t == "table" then return tostring(v) end
  return v
end

local function fallback(v, default)
  if v == nil then return default end
  return v
end

local function decoded(text)
  local result, err = zwei.json.decode(text)
  if err then error(err, 0) end
  return result
end

local function truthy(v) return v ~= nil and v ~= false and v ~= "" and v ~= 0 end

local function pass(fn)
  return function(input, cfg, ctx)
    fn(input, cfg, ctx)
    return input, "out"
  end
end

local function paths(v)
  local out = {}
  for _, p in ipairs(list(v)) do
    out[#out + 1] = zwei.path.expand(tostring(p))
  end
  return out
end

local function one(v)
  if type(v) == "table" then return v[1] end
  return v
end

local function yield_round(i)
  if i % 256 == 0 and zwei._task.current() then zwei._task.wait(0) end
end

return {
  list = list,
  one = one,
  paths = paths,
  show = show,
  plain = plain,
  fallback = fallback,
  decoded = decoded,
  truthy = truthy,
  pass = pass,
  yield_round = yield_round,
}
