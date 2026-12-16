local u = require("zwei.kit").util

local DIR <const> = { "dir", "file", "Project", dir = true }

local function manager(dir)
  if zwei.fs.exists(zwei.path.join(dir, "pnpm-lock.yaml")) and zwei.proc.which("pnpm") then return "pnpm" end
  if zwei.fs.exists(zwei.path.join(dir, "yarn.lock")) and zwei.proc.which("yarn") then return "yarn" end
  if
    (zwei.fs.exists(zwei.path.join(dir, "bun.lock")) or zwei.fs.exists(zwei.path.join(dir, "bun.lockb")))
    and zwei.proc.which("bun")
  then
    return "bun"
  end
  return "npm"
end

local function scripts(dir)
  local raw = zwei.fs.read(zwei.path.join(dir, "package.json"))
  if not raw then error("no package.json in " .. zwei.path.short(dir), 0) end
  local meta = zwei.json.decode(raw)
  if type(meta) ~= "table" then error("Check the JSON in package.json", 0) end
  if meta.scripts == nil then return {} end
  if type(meta.scripts) ~= "table" then error("Expected a scripts object in package.json", 0) end
  local out = {}
  for name, cmd in pairs(meta.scripts) do
    if type(name) == "string" and type(cmd) == "string" then out[#out + 1] = { name = name, cmd = cmd, dir = dir } end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

return {
  name = "node",
  title = "Node.js",
  cli = "node",
  icon = "symbol:hexagon",
  url = "https://nodejs.org",
  summary = "Evaluate JavaScript and run package scripts",
  actions = {
    { "version", "Version", returns = "node version", run = function() return u.exec { "node", "--version" } end },
    {
      "eval",
      "Evaluate",
      params = { { "code", "string" } },
      returns = "printed result",
      run = function(p) return u.exec { "node", "-p", p.code } end,
    },
    {
      "run",
      "Run File",
      params = { { "file", "file" } },
      returns = "output",
      run = function(p)
        return u.exec({ "node", "./" .. zwei.path.base(p.file) }, { cwd = zwei.path.dir(p.file), timeout = 300 })
      end,
    },
    {
      "script",
      "Run Script",
      params = { DIR, { "name", "string" } },
      returns = "output",
      run = function(p) return u.exec({ manager(p.dir), "run", p.name }, { cwd = p.dir, timeout = 900 }) end,
    },
  },
  sources = {
    {
      "scripts",
      "Package Scripts",
      params = { DIR },
      returns = "{name, cmd, dir}",
      ttl = 30,
      run = function(p) return scripts(p.dir) end,
      item = function(s)
        return {
          title = s.name,
          subtitle = s.cmd,
          icon = "symbol:play",
          action = "Run in Terminal",
          run = function() u.term(manager(s.dir) .. " run " .. zwei.str.shell(s.name), s.dir) end,
        }
      end,
    },
  },
}
