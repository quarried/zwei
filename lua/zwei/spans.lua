local N <const> = _zwei_native

local M = {}

M.kinds = { "number", "operator", "unit", "function", "variable", "keyword", "date", "entity", "prefix", "comment" }
local KIND <const> = {}
for _, k in ipairs(M.kinds) do
  KIND[k] = true
end

local owners, views, warned = {}, {}, {}

function M.add(owner, fn)
  for i, e in ipairs(owners) do
    if e[1] == owner then
      owners[i][2] = fn
      return
    end
  end
  owners[#owners + 1] = { owner, fn }
end

function M.remove(owner)
  for i = #owners, 1, -1 do
    if owners[i][1] == owner then table.remove(owners, i) end
  end
end

function M.view(id, fn) views[id] = fn end

local function collect(out, owner, fn, text, rank)
  local ok, list = xpcall(fn, zwei._task.traceback, text)
  if not ok then
    if not warned[owner] then
      warned[owner] = true
      zwei.log.warn("spans " .. owner .. ": " .. list)
    end
    return
  end
  if type(list) ~= "table" then return end
  local n = #text
  for index = 1, rawlen(list) do
    local s = rawget(list, index)
    if type(s) == "table" then
      local i = math.tointeger(rawget(s, 1) or rawget(s, "i"))
      local j = math.tointeger(rawget(s, 2) or rawget(s, "j"))
      local k = rawget(s, 3) or rawget(s, "kind")
      if i and j and i >= 1 and j >= i and j <= n and KIND[k] then out[#out + 1] = { i, j, k, rank } end
    end
  end
end

local function merge(list)
  table.sort(list, function(a, b)
    if a[4] ~= b[4] then return a[4] < b[4] end
    if a[2] - a[1] ~= b[2] - b[1] then return a[2] - a[1] > b[2] - b[1] end
    return a[1] < b[1]
  end)
  local out = {}
  for _, s in ipairs(list) do
    local lo, hi = 1, #out + 1
    while lo < hi do
      local mid = (lo + hi) // 2
      if out[mid][2] < s[1] then
        lo = mid + 1
      else
        hi = mid
      end
    end
    if not out[lo] or out[lo][1] > s[2] then table.insert(out, lo, { s[1], s[2], s[3] }) end
  end
  return out
end

function M.of(text)
  if type(text) ~= "string" or text == "" then return {} end
  local out, id = {}, N.view_id()
  if id then
    local fn = views[id]
    if fn then collect(out, "view", fn, text, 1) end
  else
    if next(views) then views = {} end
    local i, j = N.query_prefix(text)
    if i > 0 then return { { i, j, "prefix" } } end
    for r, e in ipairs(owners) do
      collect(out, e[1], e[2], text, r)
    end
  end
  return merge(out)
end

function M.flat(text, spans)
  local out = {}
  if not spans or #spans == 0 then return out end
  local map
  if text:find("[\128-\255]") then
    map = {}
    local u = 0
    local ok = pcall(function()
      for p, c in utf8.codes(text) do
        map[p] = u
        u = u + (c >= 0x10000 and 2 or 1)
      end
    end)
    if not ok then
      map = nil
    else
      map[#text + 1] = u
    end
  end
  local function at(b)
    if not map then return b - 1 end
    while not map[b] and b <= #text do
      b = b + 1
    end
    return map[b] or map[#text + 1]
  end
  for _, s in ipairs(spans) do
    local a, b = at(s[1]), at(s[2] + 1)
    if b > a then
      out[#out + 1], out[#out + 2], out[#out + 3] = a, b - a, s[3]
    end
  end
  return out
end

function M.json(text)
  local f = M.flat(text, M.of(text))
  if #f == 0 then return nil end
  for i = 3, #f, 3 do
    f[i] = '"' .. f[i] .. '"'
  end
  return "[" .. table.concat(f, ",") .. "]"
end

zwei._spans = M.json

return M
