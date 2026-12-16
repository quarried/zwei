local M = {}
local header <const> = "--[===[ zwei:designer v1"
local anchor <const> = "do end"
local limit <const> = 256 * 1024

local function line(s, i)
  local a, b = s:find("\r?\n", i)
  return a or #s + 1, b or #s
end

local function quoted_end(s, i, q)
  repeat
    local at = s:find("[\\" .. q .. "]", i + 1)
    if not at or s:sub(at, at) == q then return at or #s end
    i = at + 1
  until i >= #s
  return #s
end

function M.locate(s)
  if type(s) ~= "string" then return nil, "Expected workflow source" end
  local i, hit = 1, nil
  while i <= #s do
    local at = s:find("[\"'%[%-]", i)
    if not at then break end
    local ch = s:sub(at, at)
    local comment = s:sub(at, at + 1) == "--"
    local bracket = comment and at + 2 or at
    local eq, body = s:match("^%[(=*)%[()", bracket)
    if ch == '"' or ch == "'" then
      i = quoted_end(s, at, ch) + 1
    elseif eq then
      local stop, last = s:find("]" .. eq .. "]", body, true)
      if comment and s:match("^%s*zwei:designer", body) then
        if hit then return nil, "Multiple managed form blocks" end
        local eol, start = line(s, at)
        local tail, nextline = line(s, (last or #s) + 1)
        local anchor_end, finish = line(s, nextline + 1)
        local previous = s:sub(1, at - 1):match("[^\n]*$")
        if
          not stop
          or previous:find("[^ \t]")
          or s:sub(at, eol - 1) ~= header
          or s:sub(last + 1, tail - 1):find("[^ \t]")
          or s:sub(nextline + 1, anchor_end - 1) ~= anchor
          or s:sub(stop - 1, stop - 1) ~= "\n"
        then
          return nil, "Broken managed form block"
        end
        hit = { start = at, finish = finish, first = start + 1, last = stop - 1, eol = s:sub(eol, start) }
      end
      i = (last or #s) + 1
    elseif comment then
      local _, last = line(s, at)
      i = last + 1
    else
      i = at + 1
    end
  end
  return hit
end

local function check_json(s)
  local i, shape = 1, {}
  local function ws()
    i = s:match("^%s*()", i)
    return s:sub(i, i)
  end
  local function value(path, depth)
    if depth > 64 then error("The form tree is too deep", 0) end
    local ch = ws()
    if ch == "{" or ch == "[" then
      local object = ch == "{"
      local stop, seen, n = object and "}" or "]", {}, 0
      shape[path] = object and "object" or "array"
      i = i + 1
      while ws() ~= stop do
        local key
        if object then
          local last = quoted_end(s, i, '"')
          key = zwei.json.decode(s:sub(i, last))
          if seen[key] then error("Duplicate JSON property " .. key, 0) end
          seen[key] = true
          i = last + 1
          ws()
          i = i + 1
        else
          n = n + 1
          key = tostring(n)
        end
        value(path .. "/" .. key:gsub("~", "~0"):gsub("/", "~1"), depth + 1)
        if ws() == "," then i = i + 1 end
      end
      i = i + 1
    elseif ch == '"' then
      i = quoted_end(s, i, ch) + 1
    else
      if ch == "n" then error("Null is not a form value", 0) end
      i = s:match("^[^%s,}%]]+()", i)
    end
  end
  value("", 0)
  return shape
end

function M.decode(s, hit)
  local raw = s:sub(hit.first, hit.last)
  if #raw > limit then return nil, "The form data is too large" end
  local tree, err = zwei.json.decode(raw)
  if err then return nil, "Invalid form JSON: " .. err end
  local ok, shape = pcall(check_json, raw)
  if not ok then return nil, shape end
  return tree, nil, shape
end

return M
