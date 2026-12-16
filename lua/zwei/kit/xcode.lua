local u = require("zwei.kit").util
local E = require("zwei.kit.editor")

local ID <const> = "com.apple.dt.Xcode"

local function boot(udid, state)
  if state ~= "Booted" then u.sh { "xcrun", "simctl", "boot", udid } end
  u.sh { "open", "-a", "Simulator" }
end

local spec = E.simple(
  { name = "xcode", title = "Xcode", id = ID, summary = "Open projects, files at a line, simulators" },
  function(path) u.open(ID, path) end,
  function(path, line) u.sh { "xed", "-l", tostring(line), path } end,
  nil,
  {
    {
      "build",
      "Build",
      params = { { "dir", "file", "Project Folder", dir = true }, { "scheme", "string", opt = true } },
      returns = "last lines of the build log",
      run = function(p)
        local argv = { "xcodebuild", "build" }
        if p.scheme then
          argv[3], argv[4] = "-scheme", p.scheme
        end
        local r = zwei.proc.run(argv, { cwd = p.dir, timeout = 900 })
        local lines = u.lines(r.stdout .. "\n" .. r.stderr)
        local tail = table.concat(lines, "\n", math.max(1, #lines - 14))
        if not r.ok then error(tail, 0) end
        return tail
      end,
    },
    { "boot", "Boot Simulator", params = { { "udid", "string", "Device" } }, run = function(p) boot(p.udid) end },
  }
)

spec.sources = {
  {
    "simulators",
    "Simulators",
    returns = "{name, udid, runtime, state}",
    ttl = 60,
    run = function()
      local data = u.json { "xcrun", "simctl", "list", "devices", "available", "-j" }
      local out = {}
      for runtime, devs in pairs(data.devices or {}) do
        local rt = runtime:match("SimRuntime%.(.+)$") or runtime
        for _, d in ipairs(devs) do
          out[#out + 1] =
            { name = d.name, udid = d.udid, state = d.state, runtime = rt:gsub("%-", " ", 1):gsub("%-", ".") }
        end
      end
      table.sort(out, function(a, b) return a.name < b.name or (a.name == b.name and a.runtime < b.runtime) end)
      return out
    end,
    item = function(d)
      return {
        title = d.name,
        subtitle = d.runtime,
        badge = d.state == "Booted" and "booted" or nil,
        icon = "symbol:iphone",
        run = function() boot(d.udid, d.state) end,
      }
    end,
  },
}

return spec
