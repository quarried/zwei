local N <const> = _zwei_native

local M = {}

local function clean(err)
  err = tostring(err or "failed"):gsub("^%d+:%d+: ", ""):gsub("^execution error: ", "")
  if err:find("%-1743") then
    return "Zwei isn't allowed to control this app: allow it in Privacy & Security › Automation"
  end
  return (err:gsub("%s*%(%-?%d+%)$", ""))
end
M.clean = clean

local function opts(o)
  if type(o) ~= "table" then return {} end
  if o[1] ~= nil then return { args = o } end
  return o
end

local function argv(o)
  local out = {}
  local args = o.args or {}
  for i = 1, args.n or #args do
    out[i] = args[i] == nil and "" or tostring(args[i])
  end
  return out
end

local function substitute(s, fill, js, ref)
  local keys, slot, vals = {}, {}, {}
  for k in pairs(fill) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b) return #a > #b end)
  local out, i, n, q, depth = {}, 1, #s, nil, 0
  local function emit(x) out[#out + 1] = x end
  while i <= n do
    local c, two = s:sub(i, i), s:sub(i, i + 1)
    if depth > 0 then
      local close = js and "*/" or "*)"
      if two == close then
        depth, i = depth - 1, i + 2
        emit(two)
      elseif not js and two == "(*" then
        depth, i = depth + 1, i + 2
        emit(two)
      else
        emit(c)
        i = i + 1
      end
    elseif not q and (two == "--" and not js or c == "#" and not js or two == "//" and js) then
      local j = s:find("\n", i, true) or n + 1
      emit(s:sub(i, j - 1))
      i = j
    elseif not q and two == (js and "/*" or "(*") then
      depth, i = 1, i + 2
      emit(two)
    elseif q and c == "\\" then
      emit(two)
      i = i + 2
    elseif q and c == q then
      q = nil
      emit(c)
      i = i + 1
    elseif not q and (c == '"' or js and (c == "'" or c == "`")) then
      q = c
      emit(c)
      i = i + 1
    elseif c == "{" then
      local hit
      for _, k in ipairs(keys) do
        if s:sub(i, i + #k - 1) == k then
          hit = k
          break
        end
      end
      if hit then
        if not slot[hit] then
          vals[#vals + 1] = fill[hit]
          slot[hit] = #vals
        end
        emit(ref(slot[hit], q))
        i = i + #hit
      else
        emit(c)
        i = i + 1
      end
    else
      emit(c)
      i = i + 1
    end
  end
  return table.concat(out), vals
end

local function as_run(s)
  local lines, top, body, hd = {}, {}, {}, nil
  for l in (s .. "\n"):gmatch("(.-)\r?\n") do
    lines[#lines + 1] = l
  end
  local named = false
  for _, l in ipairs(lines) do
    local p = l:match("^%s*on%s+run%f[%W](.*)$")
    if p then
      p = p:match("^%s*(.-)%s*$")
      if p:find("^{") then error("this script's run handler takes a list: use `on run argv`", 0) end
      named = true
    end
  end
  for _, l in ipairs(lines) do
    if named then
      local ind, p = l:match("^(%s*)on%s+run%f[%W]%s*([%w_]*)%s*$")
      if ind then
        top[#top + 1] = ind .. "on run " .. (p ~= "" and p or "zwei_args")
        top[#top + 1] = ind .. "  set zwei_argv to " .. (p ~= "" and p or "zwei_args")
      else
        top[#top + 1] = l
      end
    elseif hd then
      top[#top + 1] = l
      local ind = l:match("^(%s*)end%f[%W]")
      if ind and (l:find("^%s*end%s+" .. hd.name .. "%f[%W]") or (ind == hd.ind and l:find("^%s*end%s*$"))) then
        hd = nil
      end
    else
      local ind, name = l:match("^(%s*)on%s+([%a_][%w_]*)")
      if not ind then
        ind, name = l:match("^(%s*)to%s+([%a_][%w_]*)")
      end
      if name and name ~= "error" then
        hd = { name = name, ind = ind }
        top[#top + 1] = l
      elseif l:find("^%s*property%s") or l:find("^%s*global%s") or l:find("^%s*use%s") then
        top[#top + 1] = l
      else
        body[#body + 1] = l
      end
    end
  end
  local out = { "global zwei_argv" }
  table.move(top, 1, #top, 2, out)
  if not named then
    out[#out + 1] = "on run zwei_args"
    out[#out + 1] = "set zwei_argv to zwei_args"
    table.move(body, 1, #body, #out + 1, out)
    out[#out + 1] = "end run"
  end
  return table.concat(out, "\n")
end

local function bind(script, o)
  if not o.fill or next(o.fill) == nil then return script, o end
  local js, args = o.lang == "js", argv(o)
  local base = #args
  local s, vals = substitute(script, o.fill, js, function(n, q)
    local r = js and ("argv[" .. (base + n - 1) .. "]") or ("(item " .. (base + n) .. " of zwei_argv)")
    if not q then return r end
    if q == "`" then return "${" .. r .. "}" end
    return q .. (js and " + " or " & ") .. r .. (js and " + " or " & ") .. q
  end)
  for i, v in ipairs(vals) do
    args[base + i] = v == nil and "" or tostring(v)
  end
  local c = {}
  for k, v in pairs(o) do
    c[k] = v
  end
  c.fill, c.args = nil, args
  return js and s or as_run(s), c
end

local function result(out, err, o)
  if out then return out end
  err = clean(err)
  if o.check then error(err, 0) end
  return nil, err
end

function M.osa(script, o, cb)
  if type(o) == "function" then
    cb, o = o, nil
  end
  o = opts(o)
  local ok, s, b = pcall(bind, script, o)
  if not ok then
    if cb then return cb(result(nil, s, {})) end
    return result(nil, s, o)
  end
  script, o = s, b
  local cmd = { "osascript" }
  if o.lang == "js" then
    cmd[2], cmd[3] = "-l", "JavaScript"
  end
  cmd[#cmd + 1] = "-"
  for _, a in ipairs(argv(o)) do
    cmd[#cmd + 1] = a
  end
  local run = { stdin = script, timeout = o.timeout or 30 }
  if cb then
    return zwei.proc.sh(cmd, run, function(out, err) cb(result(out, err, {})) end)
  end
  local out, err = zwei.proc.sh(cmd, run)
  return result(out, err, o)
end

function M.jxa(script, o, cb)
  if type(o) == "function" then
    cb, o = o, nil
  end
  o = opts(o)
  local ok, s, b = pcall(bind, script, { args = o.args, fill = o.fill, lang = "js" })
  if not ok then
    if o.check then error(s, 0) end
    if cb then return cb(nil, s) end
    return nil, s
  end
  script = s
  local wrapped = "function run(argv){var __r=(function(){\n"
    .. script
    .. "\n})();return JSON.stringify(__r===undefined?null:__r);}"
  local function decode(out, err)
    if not out then
      if o.check then error(err, 0) end
      return nil, err
    end
    if out == "" then return nil end
    local v, derr = zwei.json.decode(out)
    if derr then
      if o.check then error("unreadable script result: " .. derr, 0) end
      return nil, derr
    end
    return v
  end
  local run = { lang = "js", args = b.args, timeout = o.timeout }
  if cb then
    return M.osa(wrapped, run, function(out, err) cb(decode(out, err)) end)
  end
  return decode(M.osa(wrapped, run))
end

function M.tell(app, body, o, cb)
  if type(o) == "function" then
    cb, o = o, nil
  end
  local target = app:find("^[%w-]+%.[%w.-]+$") and ("id " .. zwei.str.applescript(app)) or zwei.str.applescript(app)
  return M.osa("tell application " .. target .. "\n" .. body .. "\nend tell", o, cb)
end

function M.rows(out, keys)
  local rows = {}
  for rec in (out or ""):gmatch("[^\30]+") do
    if rec:find("%S") then
      local row, i = {}, 0
      for f in (rec .. "\31"):gmatch("([^\31]*)\31") do
        i = i + 1
        if keys[i] then row[keys[i]] = f:gsub("^\n", "") end
      end
      rows[#rows + 1] = row
    end
  end
  return rows
end

M.DATE = [[
on mkdate(s)
  set w to words of s
  set t to current date
  set day of t to 1
  set year of t to (item 1 of w) as integer
  set month of t to (item 2 of w) as integer
  set day of t to (item 3 of w) as integer
  set time of t to (item 4 of w) as integer
  return t
end mkdate
]]

function M.shortcut(name, input, cb)
  if type(input) == "function" then
    cb, input = input, nil
  end
  local argv = { "shortcuts", "run", name }
  local stdin
  if input then
    argv[#argv + 1], argv[#argv + 2] = "-i", "-"
    stdin = tostring(input)
  end
  argv[#argv + 1], argv[#argv + 2] = "-o", "-"
  return zwei.proc.sh(argv, { stdin = stdin, timeout = 120 }, cb)
end

function M.tab(app)
  local B <const> = require "zwei.kit.browser"
  local scripted = B.scripting()
  local id
  if app then
    local a = scripted[app] and { id = app } or zwei.app.find(app)
    id = a and scripted[a.id] and a.id
  else
    local front = zwei.app.front()
    id = front and scripted[front.id] and front.id
      or zwei.tbl.find(B.recent(), function(x) return scripted[x] ~= nil end)
  end
  if not id then return nil, "no supported browser is running" end
  local ok, t = pcall(B.front, id)
  if not ok then return nil, t end
  if not t then return nil, "no browser window is open" end
  local a = zwei.app.find(id)
  return { url = t.url, title = t.title, app = a and a.name or id }
end

local names, listing
function M.shortcuts(refresh)
  if not listing and (names == nil or refresh) then
    listing, names = true, names or {}
    zwei.proc.run({ "shortcuts", "list" }, { timeout = 10 }, function(r)
      listing = false
      if not r.ok then return end
      local out = {}
      for name in (r.stdout or ""):gmatch("[^\n]+") do
        out[#out + 1] = name
      end
      names = out
    end)
  end
  return names
end

return M
