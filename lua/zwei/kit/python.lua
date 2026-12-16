local u = require("zwei.kit").util

local servers = {}
local SERVE <const> = [[
import http.server, sys
with http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), http.server.SimpleHTTPRequestHandler) as server:
    print("ready", flush=True)
    server.serve_forever()
]]

local function port(n)
  if n < 1 or n > 65535 or not math.tointeger(n) then error("Enter a port from 1 to 65535", 0) end
  return tostring(math.tointeger(n))
end

local function serve(p)
  local key = port(p.port)
  local url = "http://127.0.0.1:" .. key
  if servers[key] then error("Zwei already serves " .. servers[key].dir .. " on this port", 0) end
  local ok, why = zwei.await(function(done)
    local s = { dir = p.dir, url = url, port = key }
    local err, timeout
    local function finish(value, cause)
      if not done then return end
      local callback = done
      done = nil
      if timeout then timeout:stop() end
      callback(value, cause)
    end
    s.proc = zwei.proc.spawn({ "python3", "-I", "-u", "-c", SERVE, key }, {
      cwd = p.dir,
      on_out = function(line)
        if done and line == "ready" then
          servers[key] = s
          finish(true)
        end
      end,
      on_err = function(line)
        if done and line ~= "" then err = line end
      end,
      on_exit = function()
        if servers[key] == s then servers[key] = nil end
        finish(nil, err or "Could not start the Python server")
      end,
    })
    if done then
      timeout = zwei.timer.after(10, function()
        if done then
          s.proc:kill()
          finish(nil, "Timed out starting the Python server")
        end
      end)
    end
    return function()
      done = nil
      if timeout then timeout:stop() end
      s.proc:kill()
    end
  end)
  if not ok then error(why, 0) end
  return url
end

local function stop(key, pid)
  local s = servers[key]
  if not s or (pid and s.proc.pid ~= pid) then error("Server has stopped. Refresh the list", 0) end
  s.proc:kill()
  servers[key] = nil
end

return {
  name = "python",
  title = "Python",
  cli = "python3",
  icon = "symbol:chevron.left.forwardslash.chevron.right",
  url = "https://www.python.org",
  summary = "Evaluate, run scripts, serve folders",
  actions = {
    { "version", "Version", returns = "python version", run = function() return u.exec { "python3", "--version" } end },
    {
      "eval",
      "Evaluate",
      params = { { "code", "string" } },
      returns = "printed result",
      run = function(p)
        local code = p.code:find("\n") and p.code or ("import math, json, re, datetime\nprint(" .. p.code .. ")")
        return u.exec({ "python3", "-c", code }, { timeout = 60 })
      end,
    },
    {
      "run",
      "Run Script",
      params = { { "file", "file" } },
      returns = "output",
      run = function(p)
        return u.exec({ "python3", "./" .. zwei.path.base(p.file) }, { cwd = zwei.path.dir(p.file), timeout = 600 })
      end,
    },
    {
      "serve",
      "Serve Folder",
      params = { { "dir", "file", "Folder", dir = true }, { "port", "number", default = 8000 } },
      returns = "local URL, served until stopped or Zwei reloads",
      run = serve,
    },
    {
      "stop",
      "Stop Local Server",
      params = { { "port", "number", default = 8000 } },
      run = function(p) stop(port(p.port)) end,
    },
  },
  sources = {
    {
      "servers",
      "Local Servers",
      returns = "{port, dir, url, pid}",
      run = function()
        local out = {}
        for _, s in pairs(servers) do
          out[#out + 1] = { port = s.port, dir = s.dir, url = s.url, pid = s.proc.pid }
        end
        table.sort(out, function(a, b) return tonumber(a.port) < tonumber(b.port) end)
        return out
      end,
      item = function(s)
        return {
          title = s.url,
          subtitle = zwei.path.short(s.dir),
          icon = "symbol:server.rack",
          url = s.url,
          run = function() zwei.open(s.url) end,
          actions = {
            {
              "Stop Server",
              icon = "symbol:stop.circle",
              run = function()
                stop(s.port, s.pid)
                zwei.refresh()
              end,
            },
          },
        }
      end,
    },
    {
      "packages",
      "Installed Packages",
      returns = "{name, version}",
      ttl = 300,
      run = function() return u.json({ "python3", "-m", "pip", "list", "--format", "json" }, { timeout = 30 }) end,
      item = function(x)
        return {
          title = x.name,
          subtitle = x.version,
          icon = "symbol:shippingbox",
          run = function() zwei.open("https://pypi.org/project/" .. x.name) end,
        }
      end,
    },
  },
}
