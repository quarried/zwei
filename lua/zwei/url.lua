local M = {}
local routes <const> = {}

function M.encode(s)
  return (tostring(s):gsub("[^%w%-_.~]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function pct(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

function M.decode(s) return pct((s:gsub("%+", " "))) end
M.unescape = pct

function M.build(base, query)
  local parts = {}
  for k, v in pairs(query or {}) do
    parts[#parts + 1] = M.encode(k) .. "=" .. M.encode(v)
  end
  table.sort(parts)
  if #parts == 0 then return base end
  local body, fragment = base:match("^([^#]*)(.*)$")
  local sep = "?"
  local q = body:find("?", 1, true)
  if q then sep = (q == #body or body:sub(-1) == "&") and "" or "&" end
  return body .. sep .. table.concat(parts, "&") .. fragment
end

function M.file(path) return "file://" .. zwei.path.expand(path):gsub("[^/]+", M.encode) end

function M.parse(s)
  local scheme, rest = s:match("^([%a][%w+.-]*):/?/?(.*)$")
  if not scheme then return nil end
  local main, fragment = rest:match("^([^#]*)(.*)$")
  local body, q = main:match("^([^?]*)%??(.*)$")
  local host, path = body:match("^([^/]*)(.*)$")
  host, path = pct(host), pct(path)
  local query = {}
  for k, v in q:gmatch("([^&=]+)=?([^&]*)") do
    query[M.decode(k)] = M.decode(v)
  end
  return {
    scheme = scheme,
    host = host,
    path = path,
    query = query,
    fragment = fragment ~= "" and pct(fragment:sub(2)) or nil,
  }
end

local FILES <const> = {}
for e in
  (
    "py rs md sh js ts jsx tsx lua json txt pdf png jpg jpeg gif svg zip gz tar swift go c h cc cpp hpp rb pl php "
    .. "java kt toml yml yaml csv tsv html htm css scss log xml plist ini cfg conf env lock bak tmp mov mp3 mp4 wav doc "
    .. "docx xls xlsx ppt pptx key pages numbers dmg pkg app sql db"
  ):gmatch("%S+")
do
  FILES[e] = true
end

local function domain(s)
  if s:find("%s") then return nil end
  local host, rest = s:match("^([%w-]+%.[%w.-]*%w)(.*)$")
  if not host or (rest ~= "" and not rest:find("^[:/?#]")) then return nil end
  local tld = host:match("%.(%a%a+)$") or host:match("%.(xn%-%-[%w-]+)$")
  if tld then return host, rest, tld:lower() end
end

function M.is(s)
  if s:find("%s") then return false end
  if s:match("^%a[%w+.-]*://.") then return true end
  local host, rest, tld = domain(s)
  return host ~= nil and (rest ~= "" or host:find("^www%.") ~= nil or not FILES[tld])
end

function M.full(s, loose)
  if s:find("^%a[%w+.-]*://") then return s end
  if M.is(s) or (loose and domain(s)) then return "https://" .. s end
  if s:find("^%a[%w+.-]*:") then return s end
end

local reserved <const> = { run = true, help = true }

function M._verification(text)
  local i = type(text) == "string" and text:find("%S")
  if i and text:sub(i, i + 9):lower() == "otpauth://" then return zwei.str.trim(text) end
end

local function key(route) return (route:gsub("^[^/]*", string.lower)) end

function M.handle(route, fn)
  local k <const> = key(route)
  assert(not reserved[k:match("^[^/]*")], "zwei://" .. route .. " is reserved")
  local entry <const> = { fn = zwei._task.bind(fn), key = k, owner = _zwei_native.owner() }
  routes[k] = entry
  return function()
    if routes[k] == entry then routes[k] = nil end
  end
end

local INVISIBLE <const> = {
  "\u{200B}",
  "\u{200C}",
  "\u{200D}",
  "\u{200E}",
  "\u{200F}",
  "\u{202A}",
  "\u{202B}",
  "\u{202C}",
  "\u{202D}",
  "\u{202E}",
  "\u{2066}",
  "\u{2067}",
  "\u{2068}",
  "\u{2069}",
  "\u{061C}",
  "\u{FEFF}",
  "\u{2028}",
  "\u{2029}",
  "\u{00AD}",
  "\u{034F}",
  "\u{115F}",
  "\u{1160}",
  "\u{180E}",
  "\u{2060}",
  "\u{2061}",
  "\u{2062}",
  "\u{2063}",
  "\u{2064}",
  "\u{3164}",
  "\u{FFA0}",
  "\239\184[\128-\143]",
  "\243\160[\128\129][\128-\191]",
}
local BUDGET <const> = 240

local function clean(s, max)
  s = tostring(s)
  local n = utf8.len(s) or #s
  if not utf8.len(s) then s = s:gsub("[\128-\255]", "?") end
  s = s:gsub("\194[\128-\159]", " "):gsub("%c", " ")
  for _, c in ipairs(INVISIBLE) do
    s = s:gsub(c, "")
  end
  s = s:gsub("%s+", " "):match("^%s*(.-)%s*$")
  if utf8.len(s) <= max then return s end
  return s:sub(1, utf8.offset(s, max + 1) - 1) .. ("… (%d characters)"):format(n)
end

local function quote(s)
  if s ~= "" and not s:find('[%s%c="]') then return s end
  return '"' .. s:gsub('"', '\\"') .. '"'
end

local function payload(extra, query)
  local parts = {}
  if extra ~= "" then parts[1] = quote(extra) end
  local keys = {}
  for k in pairs(query) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  for _, k in ipairs(keys) do
    parts[#parts + 1] = quote(k) .. "=" .. quote(query[k])
  end
  local at, hidden = 0, 0
  for _, p in ipairs(parts) do
    if at >= BUDGET then hidden = hidden + 1 end
    at = at + utf8.len(clean(p, math.huge)) + 1
  end
  local text = clean(table.concat(parts, " "), BUDGET)
  if hidden > 0 then text = text .. (" and %d more value%s"):format(hidden, hidden == 1 and "" or "s") end
  return text
end

local pending, warned, since = false, false, 0
local STALE <const> = 120

local function allowed(from, what, ok, data)
  if pending and os.time() - since < STALE then
    if not warned then
      zwei.toast("Blocked a zwei:// link from " .. from .. " while another one waits", { kind = "warn" })
    end
    warned = true
    return false
  end
  pending, warned, since = true, false, os.time()
  local text = ("%s wants to %s"):format(from, what)
  if data ~= "" then text = text .. " with: " .. data end
  local done, yes = pcall(zwei.confirm, text, { ok = ok, danger = true, default = "cancel" })
  pending = false
  if done and yes == true then return true end
  zwei.toast("Blocked a zwei:// link from " .. from, { kind = "warn" })
  return false
end

zwei._rpc.url = function(a)
  local u = M.parse(a.url)
  if not u then return false end
  local from = clean(type(a.from) == "string" and a.from or "", 60)
  if from == "" then from = "A link" end
  local host <const> = u.host:lower()
  if host == "help" then
    local help = require "zwei.help"
    local page, anchor = u.path:match("^/([%w-]+)#([%w-]+)$")
    page = page or u.path:match("^/([%w-]+)/?$") or u.query.page
    anchor = anchor or u.fragment or u.query.anchor
    if page and anchor then
      help.open(page, anchor)
    else
      help.open(page or u.query.topic or "")
    end
    return true
  end
  if host == "run" then
    local title, run = require("zwei.pkg").lookup(u.path:sub(2), u.query)
    if not title then error(run, 0) end
    title = clean(title, 80)
    zwei.go(function()
      if allowed(from, ("run “%s”"):format(title), "Run " .. title, payload("", u.query)) then run() end
    end)
    return true
  end
  local e = routes[host .. u.path] or routes[host]
  if not e then return false end
  local extra <const> = u.path:sub(#e.key - #host + 1) .. (u.fragment and "#" .. u.fragment or "")
  zwei.go(function()
    local what = ("open zwei://%s%s"):format(clean(e.key, 80), e.owner and (" in " .. clean(e.owner, 60)) or "")
    if allowed(from, what, "Open", payload(extra, u.query)) and routes[e.key] == e then e.fn(u.query, u) end
  end)
  return true
end

return M
