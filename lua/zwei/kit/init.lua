local N <const> = _zwei_native
local task <const> = zwei._task

local M = {}
local util = {}
M.util = util

local CATALOG <const> = [[
Apple: finder music podcasts tv notes reminders calendar contacts mail messages facetime maps photos preview quicktime
  shortcuts settings system textedit books news weather stocks voicememos findmy home freeform passwords
Browsers: safari chrome arc brave edge vivaldi chromium opera operagx orion firefox zen librewolf waterfox floorp
Editors: xcode vscode cursor zed sublime nova textmate idea phpstorm webstorm pycharm goland rubymine clion rider
  datagrip emacs nvim
Terminals: terminal iterm ghostty warp
Productivity: fantastical todoist things obsidian notion onepassword
Communication: slack discord teams zoom
Media & Design: spotify figma
Utilities: ice bruno onedrive keka unarchiver
Developer: brew git gh docker node python jq ffmpeg tailscale cargo go
]]

local GROUPS, BUILTIN = {}, {}
local order, specs, kits = {}, {}, {}
do
  local g
  for line in CATALOG:gmatch("[^\n]+") do
    local head, rest = line:match("^(%S[^:]*):(.*)$")
    if head then
      g = head
      GROUPS[#GROUPS + 1] = g
    end
    for name in (rest or line):gmatch("%S+") do
      BUILTIN[name] = g
      order[#order + 1] = name
    end
  end
  GROUPS[#GROUPS + 1] = "Apps"
  GROUPS[#GROUPS + 1] = "Command Line"
end

local TYPES <const> = {
  string = true,
  number = true,
  bool = true,
  enum = true,
  file = true,
  url = true,
  date = true,
  duration = true,
}
local KEYWORDS <const> = {}
for k in
  ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch(
    "%S+"
  )
do
  KEYWORDS[k] = true
end

local function identifier(k) return type(k) == "string" and k:match("^[%a_][%w_]*$") and not KEYWORDS[k] end

local function title(s) return (s:gsub("^%l", string.upper)) end

local function list(v)
  if v == nil then return {} end
  return type(v) == "table" and v or { v }
end

local function param(p, owner)
  local name = p[1] or p.name
  local kind = p[2] or p.type or "string"
  assert(identifier(name), owner .. ": bad parameter name " .. tostring(name))
  assert(TYPES[kind], owner .. ": unknown param type " .. tostring(kind))
  return {
    name = name,
    type = kind,
    title = p[3] or p.title or title(name),
    default = p.default,
    choices = p.choices,
    optional = p.opt or p.optional or p.default ~= nil,
    hint = p.hint,
    dir = p.dir,
    secret = p.secret,
  }
end

local function entry(s, e, kind)
  local name = e[1] or e.name
  local owner = s.name .. "." .. tostring(name)
  assert(identifier(name), owner .. ": bad action name")
  local params, seen = {}, {}
  for i, p in ipairs(e.params or {}) do
    local d = param(p, owner)
    assert(not seen[d.name], owner .. ": duplicate parameter " .. d.name)
    params[i], seen[d.name] = d, true
  end
  return {
    name = name,
    title = e[2] or e.title or title(name),
    kind = kind,
    params = params,
    returns = e.returns,
    summary = e.summary,
    run = assert(e.run, owner .. ": missing run"),
    item = e.item,
    needs = e.needs,
    icon = e.icon,
    ttl = e.ttl,
    show = e.show,
    keywords = e.keywords,
    secret = e.secret,
    confirm = e.confirm,
    row_type = e.row_type,
  }
end

local function group(s)
  local ids = list(s.app)
  if #ids == 0 then return "Command Line" end
  return ids[1]:find("^com%.apple%.") and "Apple" or "Apps"
end

local function describe(s)
  assert(type(s) == "table" and identifier(s.name), "a kit name must be a Lua identifier")
  assert(rawget(M, s.name) == nil, "reserved kit name " .. s.name)
  s.title = s.title or title(s.name)
  s.ids = list(s.app)
  s.group = s.group or BUILTIN[s.name] or group(s)
  return s
end

local function artwork(s) return s.icon or (s.ids[1] and "bundle:" .. s.ids[1]) or "symbol:terminal" end

local function normalize(s)
  local entries, index = {}, {}
  for _, e in ipairs(s.actions or {}) do
    entries[#entries + 1] = entry(s, e, "action")
  end
  for _, e in ipairs(s.sources or {}) do
    entries[#entries + 1] = entry(s, e, "source")
  end
  for _, e in ipairs(entries) do
    if BUILTIN[s.name] and not s.icon and s.ids[1] and not e.icon then
      e.icon = e.kind == "source" and "symbol:list.bullet" or "symbol:bolt"
    end
    assert(not index[e.name], s.name .. ": duplicate action " .. e.name)
    index[e.name] = e
  end
  s.icon = artwork(s)
  s.entries, s.index = entries, index
  return s
end

local function summary(name)
  local s = specs[name]
  if s then return s end
  if not BUILTIN[name] then return nil end
  s = describe(require("zwei.kit." .. name))
  specs[name] = s
  return s
end

local function spec(name)
  local s = summary(name)
  if s and not s.entries then return normalize(s) end
  return s
end

local function probe(s)
  local reason, fix
  if #s.ids > 0 or s.cli then
    local found = false
    for _, id in ipairs(s.ids) do
      if zwei.has("app:" .. id) then
        found = true
        break
      end
    end
    if not found and s.cli then
      local ok, r, f = zwei.has("cli:" .. s.cli)
      found = ok
      if not ok and #s.ids == 0 then
        reason, fix = r, f
      end
    end
    if not found then
      reason = reason or (s.title .. " isn't installed")
      if not fix and s.url then fix = { "Get " .. s.title, function() zwei.open(s.url) end } end
      return false, reason, fix
    end
  end
  if s.needs then return zwei.has(s.needs) end
  return true
end

zwei.has.define("kit", function(name)
  local s = summary(name)
  if not s then return false, "No kit named " .. name end
  return probe(s)
end)

local function check(s, e, level)
  local ok, reason = zwei.has("kit:" .. s.name)
  if ok and e and e.needs then
    ok, reason = zwei.has(e.needs)
  end
  if not ok then
    reason = reason or "unavailable"
    error(reason:find(s.title, 1, true) == 1 and reason or (s.title .. ": " .. reason), level + 1)
  end
end

local function coerce(p, v, owner)
  local k = p.type
  if k == "number" then
    local n = tonumber(v)
    if not n or not (n > -math.huge and n < math.huge) then error(owner .. ": " .. p.name .. " must be a number", 0) end
    return n
  elseif k == "bool" then
    if type(v) == "boolean" then return v end
    local key = zwei.str.trim(tostring(v)):lower()
    if key == "true" or key == "yes" or key == "on" or key == "1" then return true end
    if key == "false" or key == "no" or key == "off" or key == "0" then return false end
    error(owner .. ": choose Yes or No for " .. p.title, 0)
  elseif k == "enum" then
    local want = tostring(v):lower()
    for _, c in ipairs(p.choices or {}) do
      if c:lower() == want then return c end
    end
    error(owner .. ": " .. p.name .. " must be one of " .. table.concat(p.choices or {}, ", "), 0)
  elseif k == "file" then
    return zwei.path.expand(tostring(v))
  elseif k == "url" then
    local s = zwei.str.trim(tostring(v))
    local url = zwei.url.full(s, true)
    if
      not url
      or url:find("[%s%c]")
      or url:find("^%-")
      or url:find("^[%a][%w+.-]*:/*$")
      or url:lower():match("^https?:") and not url:lower():match("^https?://[^/#?]+")
    then
      error(owner .. ": " .. p.name .. " must be a URL", 0)
    end
    return url
  elseif k == "date" then
    if v == "" then return nil end
    return zwei.time.date(v, 9) or error(owner .. ": can't read date " .. tostring(v), 0)
  elseif k == "duration" then
    local n = zwei.time.parse(v)
    if not n then error(owner .. ": can't read duration " .. tostring(v), 0) end
    return n
  end
  return tostring(v)
end

local function bind(s, e, ...)
  local owner = s.name .. "." .. e.name
  local n, first = select("#", ...), ...
  local p = {}
  if n == 1 and type(first) == "table" and getmetatable(first) == nil then
    for k, v in pairs(first) do
      p[k] = v
    end
  else
    for i, d in ipairs(e.params) do
      p[d.name] = (select(i, ...))
    end
  end
  for _, d in ipairs(e.params) do
    local v = p[d.name]
    if type(v) == "string" and not v:find("%S") then v = nil end
    if v == nil then v = d.default end
    if v ~= nil then
      p[d.name] = coerce(d, v, owner)
    else
      p[d.name] = nil
    end
    if p[d.name] == nil and not d.optional then error(owner .. ": missing " .. d.name, 0) end
  end
  return p
end

local function invoke(s, e, p)
  if task.current() then return e.run(p) end
  local sync, res = true, nil
  local t = task.go(function()
    local r = table.pack(pcall(e.run, p))
    if sync then
      res = r
    elseif not r[1] then
      error(r[2], 0)
    end
  end)
  sync = false
  if not res then return t end
  if not res[1] then error(res[2], 0) end
  return table.unpack(res, 2, res.n)
end

local Kit = {}
local actions <const> = setmetatable({}, { __mode = "k" })
Kit.__index = function(k, key) error("kit " .. getmetatable(k).__name .. " has no action " .. tostring(key), 2) end

local function build(s)
  local k = {}
  for _, e in ipairs(s.entries) do
    local function run(...)
      check(s, e, 2)
      return invoke(s, e, bind(s, e, ...))
    end
    k[e.name], actions[run] = run, e
  end
  return setmetatable(k, { __index = Kit.__index, __name = s.name })
end

function M._action(fn) return actions[fn] end

function M.title(name)
  local s = type(name) == "string" and BUILTIN[name] and summary(name)
  return s and s.title or nil
end

function M.get(name)
  local k = kits[name]
  if k then return k end
  local s = spec(name)
  if not s then return nil end
  k = build(s)
  kits[name] = k
  return k
end

function M.define(s)
  s = normalize(describe(s))
  if not specs[s.name] and not BUILTIN[s.name] then order[#order + 1] = s.name end
  specs[s.name], kits[s.name] = s, nil
  zwei.has.reset("kit:" .. s.name)
  return M.get(s.name)
end

local function info(s)
  local ok, reason = zwei.has("kit:" .. s.name)
  return {
    name = s.name,
    title = s.title,
    icon = s.icon,
    group = s.group,
    summary = s.summary,
    available = ok,
    reason = reason,
    actions = #s.entries,
  }
end

local function each(fn, filter)
  local out = {}
  local function add(s)
    if not filter or filter(s.name, s.group, BUILTIN[s.name]) then out[#out + 1] = fn(s) end
  end
  for _, g in ipairs(GROUPS) do
    for _, name in ipairs(order) do
      local s = spec(name)
      if s and s.group == g then add(s) end
    end
  end
  for _, name in ipairs(order) do
    local s = spec(name)
    if s and not zwei.tbl.index(GROUPS, s.group) then add(s) end
  end
  return out
end

function M.list() return each(info) end

function M.available(name)
  if name then return zwei.has("kit:" .. name) end
  return zwei.tbl.filter(M.list(), function(i) return i.available end)
end

local function plain(v)
  if type(v) == "function" then return nil end
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do
    out[k] = plain(x)
  end
  return out
end

local function meta(s)
  local ok, reason = zwei.has("kit:" .. s.name)
  local out = {
    name = s.name,
    title = s.title,
    icon = s.icon,
    group = s.group,
    summary = s.summary,
    apps = plain(s.ids),
    cli = s.cli,
    url = s.url,
    needs = plain(s.needs),
    available = ok,
    reason = reason,
    actions = {},
  }
  for i, e in ipairs(s.entries) do
    out.actions[i] = {
      name = e.name,
      title = e.title,
      kind = e.kind,
      summary = e.summary,
      returns = e.returns,
      needs = plain(e.needs),
      params = plain(e.params),
      list = e.kind == "source",
      secret = e.secret,
    }
  end
  return out
end

function M.members(group)
  local out = {}
  for _, name in ipairs(order) do
    if BUILTIN[name] == group or (not BUILTIN[name] and specs[name] and specs[name].group == group) then
      out[#out + 1] = name
    end
  end
  return out
end

function M.meta(name)
  if name then
    local s = spec(name)
    return s and meta(s) or nil
  end
  return each(meta)
end

function M._provider(name)
  local s = summary(name)
  if not s then return nil end
  local can = {}
  for _, e in ipairs(s.actions or {}) do
    can[e[1] or e.name] = true
  end
  for _, e in ipairs(s.sources or {}) do
    can[e[1] or e.name] = true
  end
  can.private = can.private or can.window
  return { name = s.name, title = s.title, icon = artwork(s), apps = plain(s.ids), can = can }
end

local function lookup(name, action)
  local s = spec(name)
  if not s then error("no kit named " .. tostring(name), 3) end
  local e = s.index[action]
  if not e then error("kit " .. name .. " has no action " .. tostring(action), 3) end
  return s, e
end

local function source_entry(name, src)
  local s, e = lookup(name, src)
  if e.kind ~= "source" then error(s.name .. "." .. e.name .. " is not a source", 3) end
  return s, e
end

function M._source(name, src)
  local s = spec(name)
  return s and s.index[src] and s.index[src].kind == "source" and s
end

function M.run(name, action, params)
  local s, e = lookup(name, action)
  check(s, e, 2)
  return invoke(s, e, bind(s, e, params or {}))
end

local function needs(s, e)
  local n = { "kit:" .. s.name }
  if e.needs then n[2] = e.needs end
  return n
end

local function fallback(row)
  if type(row) ~= "table" then return { title = tostring(row), text = tostring(row) } end
  local t = row.title or row.name or row.id or "?"
  return {
    title = tostring(t),
    subtitle = row.subtitle or row.url or row.path,
    url = row.url,
    file = row.path,
    text = row.url or row.path or tostring(t),
  }
end

local function item(s, e, row)
  local it = (e.item or fallback)(row)
  if it == nil then return nil end
  it.icon = it.icon or e.icon or s.icon
  return it
end

local function failure(s, err)
  local msg = task.plain(err):match("^[^\n]*")
  return { { title = msg, subtitle = s.title, icon = "symbol:exclamationmark.triangle", disabled = msg } }
end

function M.items(name, src, params)
  local s, e = source_entry(name, src)
  local ok, rows, err = pcall(function()
    check(s, e, 1)
    return e.run(bind(s, e, params or {}))
  end)
  if not ok then return failure(s, rows) end
  if not rows and err then return failure(s, err) end
  local out, problem = {}, nil
  for _, row in ipairs(type(rows) == "table" and rows or {}) do
    local good, it = pcall(item, s, e, row)
    if good then
      out[#out + 1] = it
    else
      problem = problem or it
    end
  end
  if problem then out[#out + 1] = task.error_row(problem, s.name) end
  return out
end

function M.source(name, src, o)
  o = o or {}
  local s, e = source_entry(name, src)
  local out = {
    name = o.name or ("kit." .. name .. "." .. src),
    title = o.title or (s.title .. " " .. e.title),
    icon = o.icon or e.icon or s.icon,
    prefix = o.prefix,
    root = o.root,
    weight = o.weight,
    actions = o.actions,
    needs = needs(s, e),
    preview = o.preview,
  }
  if o.query then
    out.min_query, out.debounce = o.min_query or 1, o.debounce or 0.25
    out.query = function(text)
      local p = zwei.tbl.copy(o.params or {})
      p[o.query] = text
      return M.items(name, src, p)
    end
  else
    out.ttl = o.ttl or e.ttl or 15
    out.items = function() return M.items(name, src, o.params) end
  end
  return out
end

local function default(d, o)
  local value = o.defaults and o.defaults[d.name]
  if type(value) == "function" then value = value() end
  if value == nil then return d.default end
  return value
end

local function ask(s, e, p, o)
  local want = {}
  for _, n in ipairs(o.ask or {}) do
    want[n] = true
  end
  for _, d in ipairs(e.params) do
    local secret = d.secret or d.name == "token"
    if
      p[d.name] == nil
      and not (o.skip and o.skip[d.name])
      and (not d.optional or want[d.name] or (o.form and secret))
    then
      local v
      local label = d.title .. (d.hint and (" · " .. d.hint) or "")
      if d.type == "enum" then
        local choices = {}
        if d.optional and d.default == nil then choices[#choices + 1] = { title = "Skip", value = "" } end
        for _, c in ipairs(d.choices or {}) do
          choices[#choices + 1] = { title = c, value = c }
        end
        local it = zwei.pick(choices, { title = e.title, placeholder = d.title, icon = s.icon })
        v = it and it.value
      elseif d.type == "bool" then
        local it = zwei.pick(
          { { title = "Yes", value = true }, { title = "No", value = false } },
          { title = d.title, icon = s.icon }
        )
        if it then v = it.value end
      else
        local def = default(d, o)
        if def ~= nil then def = tostring(def) end
        v = zwei.ask(
          label,
          { title = s.title .. " · " .. e.title, default = def, icon = s.icon, secret = secret, verbatim = true }
        )
        if v == "" and d.optional then v = false end
      end
      if v == nil then return nil end
      if v ~= false or d.type == "bool" then p[d.name] = v end
    end
  end
  return p
end

local function form(s, e, p, o)
  local fields = {}
  for _, d in ipairs(e.params) do
    if p[d.name] == nil and not (o.skip and o.skip[d.name]) and not d.secret and d.name ~= "token" then
      local choices = d.choices
      if d.type == "enum" and d.optional and d.default == nil then
        choices = { "" }
        for _, c in ipairs(d.choices) do
          choices[#choices + 1] = c
        end
      end
      fields[#fields + 1] = {
        d.title,
        default = default(d, o),
        key = d.name,
        choices = choices,
        type = d.type == "bool" and "bool" or "text",
        hint = d.hint,
      }
    end
  end
  if #fields == 0 then return p end
  local values = zwei.form(
    fields,
    { title = s.title .. " · " .. e.title, icon = s.icon, ok = e.kind == "source" and "Open" or "Run" }
  )
  if not values then return nil end
  for _, d in ipairs(e.params) do
    local value = values[d.name]
    if type(value) == "string" and not value:find("%S") and not d.optional then error("Enter " .. d.title, 0) end
  end
  return zwei.tbl.merge(p, values)
end

local function lines_view(s, title, text)
  local items = {}
  for line in text:gmatch("[^\n]+") do
    if #items == 500 then
      table.insert(items, 1, {
        title = "Copy Full Output",
        subtitle = "Showing the first 500 lines",
        icon = "symbol:doc.on.doc",
        run = function() zwei.clip.copy(text) end,
      })
      break
    end
    items[#items + 1] = {
      title = zwei.str.oneline(line, 200),
      icon = "symbol:text.alignleft",
      text = line,
      action = "Copy",
      run = function() zwei.clip.copy(line) end,
    }
  end
  zwei.push { title = title, icon = s.icon, items = items }
end

function M.show(s, e, r, o)
  o = o or {}
  if e.secret then
    if type(r) ~= "string" or r == "" then return zwei.toast("No secret found", { icon = s.icon }) end
    if zwei.headless then error("Use the Zwei app to copy a secret", 0) end
    if
      not zwei.clip.copy(r, {
        concealed = true,
        clear = tonumber(zwei.option.get("passwords.clear_after", 30)),
        toast = "secret",
        icon = s.icon,
      })
    then
      error("Could not copy the secret", 0)
    end
    return
  end
  if type(r) == "boolean" and e.returns then
    return zwei.toast(e.title .. " · " .. (r and "Yes" or "No"), { icon = s.icon })
  end
  if r == false then error(e.title .. " failed", 0) end
  if r == nil or r == true then
    if o.done then zwei.toast(o.done, { icon = s.icon }) end
    return
  end
  local title = s.title .. " · " .. e.title
  if type(r) ~= "table" then
    local text = tostring(r)
    if o.copy then
      if not zwei.clip.set(text) then error("Could not copy the result", 0) end
      return zwei.toast("Copied " .. zwei.str.truncate(text, 60), { icon = s.icon })
    end
    if text:find("\n") or #text > 140 then return lines_view(s, title, text) end
    return zwei.toast(text ~= "" and text or (o.done or "Done"), { icon = s.icon })
  end
  local items = {}
  if #r > 0 or next(r) == nil then
    for _, row in ipairs(r) do
      items[#items + 1] = item(s, e, row)
    end
  else
    local keys = zwei.tbl.keys(r)
    table.sort(keys)
    for _, k in ipairs(keys) do
      local v = type(r[k]) == "table" and zwei.inspect(r[k], 1) or tostring(r[k])
      items[#items + 1] = {
        title = v,
        subtitle = k,
        text = v,
        icon = "symbol:info.circle",
        run = function() zwei.clip.set(v) end,
      }
    end
  end
  if #items == 0 then return zwei.toast("Nothing found", { icon = s.icon }) end
  zwei.push { title = title, icon = s.icon, items = items }
end

local function searchable(e)
  for _, d in ipairs(e.params) do
    if d.name == "query" then return d end
  end
end

function M.browse(name, src, params, o)
  o = o or {}
  local s, e = source_entry(name, src)
  local p = zwei.tbl.copy(params or {})
  local q = searchable(e)
  local view = {
    title = o.title or (s.title .. " · " .. e.title),
    icon = o.icon or s.icon,
    placeholder = o.placeholder or ("Search " .. e.title:lower()),
  }
  if q and p.query == nil then
    view.query = function(text)
      if text == "" and not q.optional then return {} end
      zwei.wait(0.15)
      local x = zwei.tbl.copy(p)
      x.query = text ~= "" and text or nil
      return M.items(name, src, x)
    end
  else
    view.items = function() return M.items(name, src, p) end
  end
  return zwei.push(view)
end

local function perform(s, e, given, o)
  local p = {}
  for k, v in pairs(given or {}) do
    if type(v) == "function" then v = v() end
    p[k] = v
  end
  local q = e.kind == "source" and searchable(e)
  if q and p.query == nil then o = zwei.tbl.merge(zwei.tbl.copy(o), { skip = { query = true } }) end
  check(s, e, 1)
  if e.secret and zwei.headless then error("Use the Zwei app to copy a secret", 0) end
  if o.form and not form(s, e, p, o) then return end
  if not ask(s, e, p, o) then return end
  if e.kind == "source" then return M.browse(s.name, e.name, p, { title = o.view_title }) end
  p = bind(s, e, p)
  local why = e.confirm
  if type(why) == "function" then why = why(p) end
  if why and not zwei.confirm(why, { danger = true, default = "cancel", ok = e.title }) then return end
  local r, err = e.run(p)
  if not r and err then error(tostring(err), 0) end
  M.show(s, e, r, { done = o.done, copy = o.copy })
end

function M.command(name, action, o)
  o = o or {}
  local s, e = lookup(name, action)
  local kw = { s.title, s.name, e.name }
  for _, k in ipairs(e.keywords or {}) do
    kw[#kw + 1] = k
  end
  for _, k in ipairs(o.keywords or {}) do
    kw[#kw + 1] = k
  end
  return {
    o.title or (s.title .. ": " .. e.title),
    icon = o.icon or e.icon or s.icon,
    subtitle = o.subtitle or e.summary,
    keywords = kw,
    alias = o.alias,
    needs = needs(s, e),
    keep_open = o.keep_open,
    run = function(_, args)
      local given = zwei.tbl.merge(zwei.tbl.copy(o.params or {}), args or {})
      local ok, err = pcall(perform, s, e, given, o)
      if not ok then
        local message = task.plain(err)
        zwei.toast(message, { kind = "error", icon = s.icon })
        return false, message
      end
    end,
  }
end

local function actions_view(s, filter)
  return {
    title = s.title,
    icon = s.icon,
    placeholder = "Search " .. s.title .. " actions",
    items = function()
      if filter and not filter(s.name, s.group, BUILTIN[s.name]) then return {} end
      local out = {}
      for _, e in ipairs(s.entries) do
        local args = {}
        for _, d in ipairs(e.params) do
          args[#args + 1] = d.optional and ("[" .. d.name .. "]") or d.name
        end
        local ok, reason, fix = zwei.has(needs(s, e))
        local row = {
          title = e.title,
          subtitle = e.summary or (#args > 0 and table.concat(args, " ") or nil),
          icon = e.icon or s.icon,
          badge = e.kind == "source" and "list" or nil,
          disabled = not ok and reason or nil,
          keywords = { e.name },
          text = "zwei.kit." .. s.name .. "." .. e.name .. "()",
          run = function()
            if filter and not filter(s.name, s.group, BUILTIN[s.name]) then return false end
            local ok2, err = pcall(perform, s, e, {}, { form = true })
            if not ok2 then zwei.toast((task.plain(err)), { kind = "error", icon = s.icon }) end
          end,
        }
        out[#out + 1] = ok and row or zwei.pkg._block(row, reason, fix)
      end
      return out
    end,
  }
end

function M._view(o)
  return {
    title = o.title or "App Actions",
    icon = o.icon or "symbol:square.stack.3d.up",
    placeholder = o.placeholder or "Search apps and tools",
    items = function()
      return each(function(s)
        local ok, reason, fix = zwei.has("kit:" .. s.name)
        local row = {
          title = s.title,
          subtitle = s.summary,
          icon = s.icon,
          badge = #s.entries .. "",
          section = s.group,
          keywords = { s.name },
          disabled = not ok and reason or nil,
          keep_open = true,
          run = function()
            if o.filter and not o.filter(s.name, s.group, BUILTIN[s.name]) then return false end
            zwei.push(actions_view(s, o.filter))
          end,
        }
        return ok and row or zwei.pkg._block(row, reason, fix)
      end, o.filter)
    end,
  }
end

function M.view(name)
  if name then return actions_view((assert(spec(name), "no kit named " .. name))) end
  return M._view {}
end

local LUATYPE <const> = {
  string = "string",
  number = "number",
  bool = "boolean",
  file = "string",
  url = "string",
  date = "string|integer",
  duration = "string|number",
}

local function luatype(d)
  if d.type == "enum" then
    local parts = {}
    for i, c in ipairs(d.choices or {}) do
      parts[i] = string.format("%q", c)
    end
    return table.concat(parts, "|")
  end
  return LUATYPE[d.type]
end

function M.types()
  local out, fields = {}, {}
  for _, s in ipairs(each(function(x) return x end)) do
    local cls = "zwei.kit." .. s.name
    fields[#fields + 1] = string.format("---@field %s %s %s", s.name, cls, s.title)
    out[#out + 1] = "---" .. s.title .. (s.summary and (": " .. s.summary) or "")
    out[#out + 1] = "---@class " .. cls
    out[#out + 1] = "local " .. s.name .. " = {}"
    for _, e in ipairs(s.entries) do
      out[#out + 1] = ""
      out[#out + 1] = "---" .. (e.summary or e.title)
      local names, shape = {}, {}
      for _, d in ipairs(e.params) do
        local t = luatype(d)
        if d.optional then t = (d.type == "enum" and ("(" .. t .. ")") or t) .. "?" end
        out[#out + 1] = string.format("---@param %s %s %s", d.name, t, d.title .. (d.hint and (", " .. d.hint) or ""))
        names[#names + 1] = d.name
        shape[#shape + 1] = d.name .. ": " .. t
      end
      if #shape > 0 then out[#out + 1] = "---@overload fun(p: {" .. table.concat(shape, ", ") .. "}): any" end
      if e.kind == "source" then
        out[#out + 1] = "---@return "
          .. (e.row_type == "string" and "string" or "table")
          .. "[] # "
          .. (e.returns or "rows")
      elseif e.returns then
        out[#out + 1] = "---@return any # " .. e.returns
      end
      out[#out + 1] = string.format("function %s.%s(%s) end", s.name, e.name, table.concat(names, ", "))
    end
    out[#out + 1] = ""
  end
  local header = assert(N.runtime_read("zwei/help/kit-header.luadoc"))
  return header:format(table.concat(fields, "\n")) .. "\n" .. table.concat(out, "\n")
end

function util.osa(script, ...) return zwei.auto.osa(script, { args = table.pack(...), timeout = 15, check = true }) end
function util.jxa(script, ...) return zwei.auto.jxa(script, { args = table.pack(...), timeout = 15, check = true }) end
function util.sh(argv, o) return zwei.proc.sh(argv, zwei.tbl.merge({ check = true }, o or {})) end
function util.json(argv, o) return zwei.proc.json(argv, zwei.tbl.merge({ check = true }, o or {})) or {} end
function util.jsonl(argv, o) return zwei.proc.json(argv, zwei.tbl.merge({ check = true, lines = true }, o or {})) or {} end

function util.exec(argv, o)
  local r = zwei.proc.run(argv, o)
  local out = (r.stdout .. (r.stderr ~= "" and ("\n" .. r.stderr) or "")):gsub("^%s+", ""):gsub("%s+$", "")
  if not r.ok then error(out ~= "" and out or ("exit " .. r.code), 0) end
  return out
end

function util.need(v, msg)
  if v == nil or v == false then error(msg, 0) end
  return v
end

function util.open(id, target)
  local argv = { "open", "-b", id }
  if target then argv[4] = target end
  return util.sh(argv)
end

function util.running(id) return zwei.app.running(id) end
function util.secret(key, value) return zwei.store.secret(key, value, { ns = "kit" }) end
util.rows, util.DATE = zwei.auto.rows, zwei.auto.DATE
function util.asdate(unix) return unix and zwei.time.stamp(unix, "applescript") or "" end
util.sibling = zwei.fs.free

function util.cdline(cmd, dir)
  if not dir then return cmd or "" end
  return "cd " .. zwei.str.shell(dir) .. (cmd and cmd ~= "" and (" && " .. cmd) or "")
end

local function num(s) return tonumber(((s or ""):gsub(",", "."))) end

function util.player(id, extra, o)
  o = o or {}
  local T <const> = { check = true }
  local fields = { { "title", "name of t" } }
  for _, f in ipairs(extra or {}) do
    fields[#fields + 1] = f
  end
  for _, f in ipairs { { "len", "duration of t" }, { "pos", "player position" }, { "playing", "player state as string" } } do
    fields[#fields + 1] = f
  end
  local names, exprs = {}, {}
  for i, f in ipairs(fields) do
    names[i], exprs[i] = f[1], "(" .. f[2] .. ")"
  end
  local now <const> = 'if player state is stopped then return ""\nset US to character id 31\nset t to current track\nreturn '
    .. table.concat(exprs, " & US & ")
  local function tell(s)
    return function() zwei.auto.tell(id, s, T) end
  end
  local a = {
    { "play", "Play", run = tell "play" },
    { "pause", "Pause", run = tell "pause" },
    { "toggle", "Play/Pause", run = tell "playpause" },
  }
  if o.tracks ~= false then
    a[#a + 1] = { "next", "Next Track", run = tell "next track" }
    a[#a + 1] = { "prev", "Previous Track", run = tell "previous track" }
  end
  a[#a + 1] = {
    "now",
    "Now Playing",
    returns = "{" .. table.concat(names, ", ") .. "} or nil",
    run = function()
      if not util.running(id) then return nil end
      local out = zwei.auto.tell(id, now, T)
      if out == "" then return nil end
      local f, r = zwei.str.split(out, "\31", true), {}
      for i, n in ipairs(names) do
        r[n] = f[i]
      end
      r.len, r.pos, r.playing = num(r.len), num(r.pos), r.playing == "playing"
      if o.ms and r.len then r.len = r.len / 1000 end
      return r
    end,
  }
  a[#a + 1] = {
    "volume",
    "Set Volume",
    params = { { "level", "number", hint = "0–100" } },
    run = function(p) zwei.auto.tell(id, "set sound volume to " .. math.floor(math.max(0, math.min(100, p.level))), T) end,
  }
  return a
end

function util.lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do
    if l:find("%S") then out[#out + 1] = l end
  end
  return out
end

zwei.has.define("secret", function(key)
  local v = util.secret(key)
  return v ~= nil and v ~= "",
    "Needs your " .. key .. " API token",
    {
      "Set Token",
      function()
        zwei.go(function()
          local t = zwei.ask(title(key) .. " API token", { secret = true, placeholder = "Paste the token" })
          if t and t ~= "" then util.secret(key, t) end
        end)
      end,
    }
end)

local ROLES <const> = {
  editor = {
    key = "launcher.editor",
    legacy = { "finder.editor" },
    group = "Editors",
    auto = { "zed", "cursor", "vscode", "sublime", "nova", "textmate", "emacs" },
  },
  terminal = {
    key = "launcher.terminal",
    legacy = { "agents.terminal", "finder.terminal", "system.terminal", "files.terminal" },
    group = "Terminals",
    auto = { "iterm", "ghostty", "warp", "terminal" },
  },
}

local function role_kit(role, v)
  if type(v) ~= "string" or v == "" or v == "auto" or v == "background" then return nil end
  local low = v:lower()
  local a = zwei.app.find(v)
  for _, name in ipairs(order) do
    local s = (BUILTIN[name] == nil or BUILTIN[name] == role.group) and spec(name)
    if
      s
      and s.group == role.group
      and (name == low or s.title:lower() == low or (a and zwei.tbl.index(s.ids, a.id)))
    then
      return name
    end
  end
end

function M.choose(kind, want, action)
  local role = assert(ROLES[kind], "kind is editor or terminal")
  local v = want or zwei.option.get(role.key)
  if v == "" or v == "auto" then
    for _, k in ipairs(role.legacy) do
      if zwei.option.origin(k) ~= "default" then
        v = zwei.option.get(k)
        break
      end
    end
  end
  local name = role_kit(role, v)
  if name then
    local ok, why = zwei.has("kit:" .. name)
    if ok then return name end
    return nil, nil, why
  end
  if type(v) == "string" and v ~= "" and v ~= "auto" and v ~= "background" and zwei.app.find(v) then return nil, v end
  for _, n in ipairs(role.auto) do
    if (not action or spec(n).index[action]) and zwei.has("kit:" .. n) then return n end
  end
  return nil, nil, "No " .. kind .. " app found"
end

function M.term(cmd, o)
  o = o or {}
  if type(cmd) == "table" then
    local q = {}
    for i, a in ipairs(cmd) do
      q[i] = zwei.str.shell(tostring(a))
    end
    cmd = table.concat(q, " ")
  end
  cmd = cmd or ""
  local name, app, why = M.choose("terminal", o.app, cmd ~= "" and "run" or nil)
  if not name then
    if not app then error(why, 0) end
    if cmd ~= "" then error(app .. " can't run commands from Zwei. Choose another terminal in Settings.", 0) end
    return zwei.app.open(app, { files = { zwei.path.expand(o.dir or "~") } })
  end
  local s = spec(name)
  if cmd ~= "" or not s.index.open then
    if not s.index.run then
      error(s.title .. " can't run commands from Zwei. Choose another terminal in Settings.", 0)
    end
    return M.get(name).run { cmd = cmd, dir = o.dir }
  end
  return M.get(name).open { dir = o.dir or "~" }
end

function M.edit(path, line)
  path = zwei.path.expand(path)
  local name, app = M.choose("editor")
  if name then
    local s = spec(name)
    if line and s.index.file then return M.get(name).file { path = path, line = line } end
    if s.index.open then return M.get(name).open { path = path } end
    return zwei.app.open(s.ids[1], { files = { path } })
  end
  if app then return zwei.open(path, { with = app }) end
  N.host("edit", { path = path, line = line })
end

function util.term(cmd, dir, app) return M.term(cmd, { dir = dir, app = app }) end

return setmetatable(M, {
  __index = function(_, k)
    local kit = M.get(k)
    if not kit then error("no kit named " .. tostring(k), 2) end
    return kit
  end,
})
