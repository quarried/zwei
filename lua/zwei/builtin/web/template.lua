local trim <const> = zwei.str.trim
local M = {}

function M.parse(target)
  local t = { target = target, fields = {}, path = target:sub(1, 1) == "/" or target:sub(1, 2) == "~/" }
  t.file = t.path or target:sub(1, 7):lower() == "file://"
  local seen, pos = {}, 1
  while true do
    local start = target:find("[{}]", pos)
    if not start then break end
    local stop = target:find("[{}]", start + 1)
    if target:sub(start, start) == "}" or not stop or target:sub(stop, stop) ~= "}" then
      return nil, "Close each placeholder with one brace"
    end
    local key = target:sub(start + 1, stop - 1)
    local label = key:match("^argument:(.+)$") or key:match("^arg:(.+)$")
    if key == "q" then
      label = "Query"
    elseif key == "selection" then
      label = "Selection"
    end
    if label then
      label = trim(label)
      if label == "" or label:find("%c") then return nil, "Give each argument a name" end
      local id = label:lower()
      if not seen[id] then
        t.fields[#t.fields + 1] = { label, key = id }
        seen[id] = true
      end
      t[key] = id
    elseif key == "clipboard" or key == "date" or key == "time" then
      t[key] = true
    else
      return nil, "Unknown placeholder “{" .. key .. "}”"
    end
    pos = stop + 1
  end
  return t
end

function M.render(t, values, clip)
  local now = (t.date or t.time) and os.time()
  return (
    t.target:gsub("{([^{}]+)}", function(key)
      local v
      if key == "clipboard" then
        v = clip
      elseif key == "date" then
        v = os.date("%Y-%m-%d", now)
      elseif key == "time" then
        v = os.date("%H:%M", now)
      else
        v = values[t[key]]
      end
      if v == nil then return "{" .. key .. "}" end
      return t.path and v or zwei.url.encode(v)
    end)
  )
end

function M.example(t)
  local values = {}
  for _, f in ipairs(t.fields) do
    values[f.key] = f.key == "query" and "sample text" or f[1]
  end
  return M.render(t, values, "clipboard text")
end

function M.resolve(t, name, value)
  local values = {}
  if value and t.fields[1] then values[t.selection or t.fields[1].key] = value end
  local missing = {}
  for _, field in ipairs(t.fields) do
    if not values[field.key] then missing[#missing + 1] = field end
  end
  if #missing > 0 then
    local result = zwei.form(missing, { title = name, icon = "symbol:link", ok = t.clipboard and "Continue" or "Open" })
    if not result then return end
    for _, field in ipairs(missing) do
      local v = result[field.key]
      if not v or not v:find("%S") then zwei.fail("Enter a value for " .. field[1]) end
      values[field.key] = v
    end
  end
  local clip
  if t.clipboard then
    local where = t.target:match("^%a[%w+.-]*://([^/?#]+)") or name
    if not zwei.confirm("Include clipboard text in “" .. where .. "”?", { ok = "Open", default = "cancel" }) then
      return
    end
    clip = zwei.clip.safe_text()
    if not clip or clip == "" then zwei.fail("Copy unprotected text first") end
  end
  return M.render(t, values, clip)
end

return M
