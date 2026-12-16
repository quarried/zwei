local N <const> = _zwei_native

local M = {}

function M.split(s, sep, plain)
  local out, pos = {}, 1
  if sep == nil then
    sep, plain = "%s+", false
  elseif plain == nil then
    plain = true
  end
  while true do
    local a, b = s:find(sep, pos, plain)
    if not a or b < a then break end
    out[#out + 1] = s:sub(pos, a - 1)
    pos = b + 1
  end
  out[#out + 1] = s:sub(pos)
  return out
end

function M.lines(s) return M.split(s:gsub("\n$", ""), "\n", true) end
function M.trim(s)
  local first <const> = s:find("%S")
  if not first then return "" end
  if first == 1 and s:find("%S", #s) then return s end
  return s:sub(first, s:match("^.*()%S"))
end
function M.starts(s, p) return s:sub(1, #p) == p end
function M.ends(s, p) return p == "" or s:sub(-#p) == p end
function M.slug(s) return (s:lower():gsub("[^%w]+", "-"):gsub("^-+", ""):gsub("-+$", "")) end
function M.title(s)
  return (s:gsub("[_%-]+", " "):gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end))
end

function M.fmt(template, vars)
  return (
    template:gsub("{([%w_.]+)}", function(k)
      if k:sub(1, 1) == "." or k:sub(-1) == "." or k:find("..", 1, true) then return end
      local v = vars
      for part in k:gmatch("[^.]+") do
        if type(v) ~= "table" then return nil end
        v = v[part]
      end
      if type(v) == "string" or type(v) == "number" or type(v) == "boolean" then return tostring(v) end
    end)
  )
end

function M.truncate(s, n)
  n = math.floor(n)
  if n <= 0 then return "" end
  if #s <= n then return s end
  local length = utf8.len(s)
  if length and length > n then return s:sub(1, utf8.offset(s, n) - 1) .. "…" end
  return s
end

M.fuzzy = N.fuzzy
M.rank = N.rank

local function words(s)
  local out = {}
  s = s:gsub("(%l)(%u)", "%1 %2"):gsub("(%u)(%u%l)", "%1 %2")
  for w in s:gmatch("[%w\128-\255]+") do
    out[#out + 1] = w:lower()
  end
  return out
end

local function native(op)
  return function(s) return (N.text_transform(op, s)) end
end

local CASES <const> = {
  upper = native("upper"),
  lower = native("lower"),
  title = native("title"),
  sentence = function(s)
    return (s:lower():gsub("^%s*%l", string.upper):gsub("([.!?]%s+)(%l)", function(a, b) return a .. b:upper() end))
  end,
  slug = native("slug"),
  snake = function(s) return table.concat(words(s), "_") end,
  kebab = function(s) return table.concat(words(s), "-") end,
  camel = function(s)
    local w = words(s)
    for i = 2, #w do
      w[i] = w[i]:gsub("^%l", string.upper)
    end
    return table.concat(w)
  end,
  pascal = function(s)
    local w = words(s)
    for i = 1, #w do
      w[i] = w[i]:gsub("^%l", string.upper)
    end
    return table.concat(w)
  end,
}

function M.case(s, style)
  local f = CASES[style or "lower"]
  if not f then error("unknown case " .. tostring(style), 2) end
  return f(s)
end

M.reverse = native("reverse")
function M.len(s) return tonumber((N.text_transform("chars", s))) end

function M.plural(n, word, many)
  return n
    .. " "
    .. (n == 1 and word or many or (word:find("[sxz]$") or word:find("[cs]h$")) and word .. "es" or word .. "s")
end

function M.join(sep, ...)
  local out = {}
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if v ~= nil and v ~= "" then out[#out + 1] = tostring(v) end
  end
  return table.concat(out, sep)
end

function M.oneline(s, max)
  s = tostring(s or "")
  local cut = max and utf8.offset(s, max * 4 + 1)
  if cut then s = s:sub(1, cut - 1) end
  s = s:gsub("%s+", " "):match("^%s*(.-)%s*$")
  return max and M.truncate(s, max) or s
end

M._find = N.text_find
function M._excerpt(s, at)
  local start = utf8.offset(s, 0, math.max(1, at - 32))
  local stop = utf8.offset(s, 0, math.min(#s + 1, at + 480))
  return (start > 1 and "…" or "") .. M.oneline(s:sub(start, stop - 1), 120)
end

function M.bytes(n)
  n = tonumber(n) or 0
  if n < 1000 then return math.floor(n) .. " B" end
  for _, u in ipairs { "KB", "MB", "GB", "TB" } do
    n = n / 1000
    if n < 1000 or u == "TB" then return string.format(n < 10 and "%.1f %s" or "%.0f %s", n, u) end
  end
end

function M.compact(n)
  n = tonumber(n) or 0
  local a = math.abs(n)
  if a < 1000 then return tostring(math.floor(n)) end
  for _, u in ipairs { { 1e9, "B" }, { 1e6, "M" }, { 1e3, "k" } } do
    if a >= u[1] then return (string.format("%.1f", n / u[1]):gsub("%.0$", "")) .. u[2] end
  end
end

function M.mdlink(title, url)
  return "["
    .. tostring(title):gsub("[%[%]\\]", "\\%0")
    .. "]("
    .. tostring(url):gsub("[()%s]", function(c) return string.format("%%%02X", c:byte()) end)
    .. ")"
end

function M.b64(s) return N.base64(s, false) end
function M.unb64(s) return N.base64(s, true) end

local ENT <const> = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;" }
local UNENT <const> = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = "\194\160" }

function M.html(s) return (s:gsub("[&<>\"']", ENT)) end

local function char(n)
  if n and n >= 0 and n <= 0x10FFFF and (n < 0xD800 or n > 0xDFFF) then return utf8.char(n) end
end

function M.unhtml(s)
  return (
    s:gsub("&(#?x?)(%w+);", function(p, v)
      if p == "#" then return char(tonumber(v, 10)) end
      if p == "#x" then return char(tonumber(v, 16)) end
      return UNENT[v]
    end)
  )
end

function M.shell(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
function M.applescript(s) return '"' .. tostring(s):gsub('[\\"]', "\\%0") .. '"' end

function M.uuid()
  local f <close> = assert(io.open("/dev/urandom", "rb"))
  local r = { f:read(16):byte(1, 16) }
  r[7] = (r[7] & 0x0f) | 0x40
  r[9] = (r[9] & 0x3f) | 0x80
  return string.format("%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x", table.unpack(r))
end

function M.hex(s)
  return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end
function M.unhex(s)
  return (s:gsub("%X", ""):gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end))
end

local HASH <const> = {
  md5 = { "md5", "-q" },
  sha1 = { "shasum", "-a", "1" },
  sha256 = { "shasum", "-a", "256" },
  sha512 = { "shasum", "-a", "512" },
}

function M.hash(s, algo)
  if (not algo or algo == "sha256") and N.sha256 then return M.hex(N.sha256(s)) end
  local argv = HASH[algo or "sha256"]
  if not argv then error("unknown hash " .. tostring(algo), 2) end
  local out, err = zwei.sh(argv, { stdin = s })
  if not out then error(err, 2) end
  return (out:match("^%x+"))
end

local EXTRACT <const> = {
  urls = "%a[%w+.-]*://[^%s<>\"')%]]+",
  emails = "[%w._%%+-]+@[%w.-]+%.%a%a+",
  numbers = "%-?%d[%d,]*%.?%d*",
  hashtags = "#[%w_]+",
  mentions = "@[%w_]+",
  words = "[%w\128-\255']+",
}

function M.extract(s, kind)
  local pat = EXTRACT[kind or "urls"] or kind
  local out = {}
  for m in s:gmatch(pat) do
    out[#out + 1] = kind == "numbers" and (tonumber((m:gsub(",", ""))) or m) or m
  end
  return out
end

function M.csv(s, o)
  o = o or {}
  local sep = o.sep ~= "" and o.sep or ","
  local rows, row, field, i, n, quoted = {}, {}, {}, 1, #s, false
  local had_quote = false
  while i <= n do
    local c = s:sub(i, i)
    if quoted then
      if c == '"' then
        if s:sub(i + 1, i + 1) == '"' then
          field[#field + 1] = '"'
          i = i + 1
        else
          quoted = false
        end
      else
        field[#field + 1] = c
      end
    elseif c == '"' then
      quoted, had_quote = true, true
    elseif c == sep or (#sep > 1 and s:sub(i, i + #sep - 1) == sep) then
      row[#row + 1] = table.concat(field)
      field = {}
      i = i + #sep - 1
    elseif c == "\n" or c == "\r" then
      if c == "\r" and s:sub(i + 1, i + 1) == "\n" then i = i + 1 end
      row[#row + 1] = table.concat(field)
      rows[#rows + 1], row, field, had_quote = row, {}, {}, false
    else
      field[#field + 1] = c
    end
    i = i + 1
  end
  if had_quote or #field > 0 or #row > 0 then
    row[#row + 1] = table.concat(field)
    rows[#rows + 1] = row
  end
  if not o.header or #rows == 0 then return rows end
  local keys, out = table.remove(rows, 1), {}
  for r, vals in ipairs(rows) do
    local t = {}
    for k, key in ipairs(keys) do
      t[key] = vals[k]
    end
    out[r] = t
  end
  return out
end

function M.tocsv(rows, o)
  o = o or {}
  local sep = o.sep ~= "" and o.sep or ","
  local function cell(v)
    v = v == nil and "" or tostring(v)
    if v:find(sep, 1, true) or v:find('["\n\r]') then return '"' .. v:gsub('"', '""') .. '"' end
    return v
  end
  local out, keys, seen, keyed = {}, {}, {}, false
  for _, r in ipairs(rows) do
    if type(r) ~= "table" then r = { r } end
    for k in pairs(r) do
      if type(k) ~= "number" then keyed = true end
      if not seen[k] then
        seen[k], keys[#keys + 1] = true, k
      end
    end
  end
  if keyed then
    table.sort(keys, function(a, b)
      if type(a) == "number" then return type(b) ~= "number" or a < b end
      return type(b) ~= "number" and tostring(a) < tostring(b)
    end)
    local head = {}
    for i, k in ipairs(keys) do
      head[i] = cell(k)
    end
    out[1] = table.concat(head, sep)
  end
  for _, r in ipairs(rows) do
    local line = {}
    if type(r) ~= "table" then r = { r } end
    if keyed then
      for i, k in ipairs(keys) do
        line[i] = cell(r[k])
      end
    else
      for i, v in ipairs(r) do
        line[i] = cell(v)
      end
    end
    out[#out + 1] = #line == 1 and line[1] == "" and '""' or table.concat(line, sep)
  end
  return table.concat(out, "\n")
end

return M
