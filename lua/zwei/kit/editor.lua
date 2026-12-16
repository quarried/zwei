local u = require("zwei.kit").util
local B = require("zwei.kit.browser")

local M = {}

local function support(p) return zwei.path.expand("~/Library/Application Support/" .. p) end

function M.bundled(id, rel, cli)
  if cli and zwei.proc.which(cli) then return cli end
  local a = zwei.app.find(id)
  local path = a and a.path and (a.path .. "/" .. rel)
  return path and zwei.fs.exists(path) and path or nil
end

function M.cli(id, rel, name)
  local function bin() return M.bundled(id, rel, name) end
  local function open(path, line)
    local c = bin()
    if c then return u.sh { c, line and (path .. ":" .. line) or path } end
    u.open(id, path)
  end
  return open, open, bin
end

function M.item(open)
  return function(r)
    return {
      title = zwei.path.base(r.path),
      subtitle = zwei.path.short(r.path),
      file = r.path,
      icon = r.dir == false and ("file:" .. r.path) or "symbol:folder",
      run = function()
        if not zwei.fs.exists(r.path) then zwei.fail("Project no longer available") end
        open(r.path)
      end,
      actions = {
        {
          "Reveal in Finder",
          key = "cmd+enter",
          icon = "symbol:folder",
          run = function() zwei.open(r.path, { reveal = true }) end,
        },
        { "Copy Path", key = "cmd+shift+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.copy(r.path) end },
        {
          "Open in Terminal",
          key = "cmd+t",
          icon = "symbol:terminal",
          run = function()
            local info = u.need(zwei.fs.stat(r.path), "Project no longer available")
            u.term(nil, info.dir and r.path or zwei.path.dir(r.path))
          end,
        },
      },
    }
  end
end

local function base(o, open, file, recent, extra)
  local actions = {
    { "open", "Open", params = { { "path", "file", hint = "file or folder" } }, run = function(p) open(p.path) end },
    {
      "file",
      "Open File at Line",
      params = { { "path", "file" }, { "line", "number", default = 1 } },
      run = function(p)
        if p.line < 1 or not math.tointeger(p.line) then error("Choose a whole line number starting at 1", 0) end
        file(p.path, math.tointeger(p.line))
      end,
    },
  }
  for _, a in ipairs(extra or {}) do
    actions[#actions + 1] = a
  end
  return {
    name = o.name,
    title = o.title,
    app = o.id,
    cli = o.cli,
    url = o.url,
    summary = o.summary
      or (recent and "Recent projects, open folders and files at a line" or "Open folders and files at a line"),
    actions = actions,
    sources = recent and {
      { "recent", "Recent Projects", returns = "{path, dir}", ttl = 60, run = recent, item = M.item(open) },
    } or nil,
  }
end

local function uri(s)
  if type(s) ~= "string" then return end
  local path = s:match("^file://(/.*)$") or s:match("^file://localhost(/.*)$")
  return path and zwei.url.unescape(path) or nil
end

function M.vscode(o)
  local open, _, cli = M.cli(o.id, "Contents/Resources/app/bin/" .. o.cli, o.cli)
  local function file(path, line)
    local enc = path:gsub("[^%w/%._~-]", function(c) return string.format("%%%02X", c:byte()) end)
    zwei.open(o.scheme .. "://file" .. enc .. ":" .. line)
  end
  local function recent()
    local rows = B.sql(
      support(o.dir .. "/User/globalStorage/state.vscdb"),
      "SELECT value FROM ItemTable WHERE key = 'history.recentlyOpenedPathsList'"
    )
    local data = rows[1] and zwei.json.decode(rows[1].value) or {}
    local out = {}
    if type(data) ~= "table" or type(data.entries) ~= "table" then return out end
    for _, row in ipairs(data.entries) do
      local e = type(row) == "table" and row or {}
      local folder = e.folderUri and uri(e.folderUri)
      local ws = type(e.workspace) == "table" and uri(e.workspace.configPath)
      local f = e.fileUri and uri(e.fileUri)
      if folder or ws then
        out[#out + 1] = { path = folder or ws, dir = true }
      elseif f then
        out[#out + 1] = { path = f, dir = false }
      end
    end
    return out
  end
  return base(o, open, file, recent, {
    {
      "window",
      "New Window",
      run = function()
        local c = cli()
        if c then
          u.sh { c, "-n" }
        else
          u.open(o.id)
        end
      end,
    },
    {
      "diff",
      "Compare Files",
      params = { { "a", "file", "Left" }, { "b", "file", "Right" } },
      run = function(p) u.sh { u.need(cli(), o.title .. " command line tool not found"), "--diff", p.a, p.b } end,
    },
  })
end

local entities <const> = { amp = "&", apos = "'", quot = '"', lt = "<", gt = ">" }

function M.jetbrains(o)
  local function open(path) u.open(o.id, path) end
  local function file(path, line)
    if o.scheme then
      zwei.open(o.scheme .. "://open?file=" .. zwei.url.encode(path) .. "&line=" .. line)
    else
      local bin = M.bundled(o.id, "Contents/MacOS/" .. o.name)
      if bin then
        zwei.proc.spawn({ bin, "--line", tostring(line), path }, { detach = true })
      else
        u.sh { "open", "-b", o.id, "--args", "--line", tostring(line), path }
      end
    end
  end
  local function recent()
    local out, seen, home = {}, {}, zwei.path.home
    for _, f in ipairs(zwei.fs.glob(support("JetBrains/" .. o.dir .. "*/options/recentProjects.xml"))) do
      for key, body in (zwei.fs.read(f) or ""):gmatch('<entry key="([^"]+)">(.-)</entry>') do
        if not key:find("^%$APPLICATION") and not body:find('hidden="true"') then
          local path = key:gsub("&(%a+);", entities):gsub("%$USER_HOME%$", function() return home end)
          local time = tonumber(body:match('activationTimestamp" value="(%d+)')) or 0
          if not seen[path] or seen[path].time < time then
            if not seen[path] then out[#out + 1] = { path = path, dir = true } end
            seen[path] = seen[path] or out[#out]
            seen[path].time = time
          end
        end
      end
    end
    table.sort(out, function(a, b) return a.time > b.time end)
    return out
  end
  return base(o, open, file, recent)
end

function M.simple(o, open, file, recent, extra) return base(o, open, file, recent, extra) end

return M
