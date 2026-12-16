local u = require("zwei.kit").util

local DIR <const> = { "dir", "file", "Crate", dir = true }

local function cargo(dir, args, timeout)
  table.insert(args, 1, "cargo")
  return u.exec(args, { cwd = dir, timeout = timeout or 1800, env = { CARGO_TERM_COLOR = "never" } })
end

return {
  name = "cargo",
  title = "Cargo",
  cli = "cargo",
  icon = "symbol:gearshape.2",
  url = "https://rustup.rs",
  summary = "Build, test and run Rust crates; search crates.io",
  actions = {
    {
      "build",
      "Build",
      params = { DIR, { "release", "bool", default = false } },
      returns = "cargo output",
      run = function(p) return cargo(p.dir, p.release and { "build", "--release" } or { "build" }) end,
    },
    {
      "check",
      "Check",
      params = { DIR },
      returns = "cargo output",
      run = function(p) return cargo(p.dir, { "check" }) end,
    },
    {
      "test",
      "Test",
      params = { DIR },
      returns = "cargo output",
      run = function(p) return cargo(p.dir, { "test" }) end,
    },
    {
      "run",
      "Run",
      params = { DIR },
      returns = "program output",
      run = function(p) return cargo(p.dir, { "run", "-q" }) end,
    },
    {
      "update",
      "Update Dependencies",
      params = { DIR },
      returns = "cargo output",
      run = function(p) return cargo(p.dir, { "update" }) end,
    },
    {
      "install",
      "Install Crate",
      params = { { "crate", "string" } },
      returns = "cargo output",
      run = function(p) return cargo(nil, { "install", p.crate }, 3600) end,
    },
  },
  sources = {
    {
      "search",
      "Search crates.io",
      params = { { "query", "string" } },
      returns = "{name, version, desc}",
      run = function(p)
        local out = {}
        for _, l in ipairs(u.lines(cargo(nil, { "search", p.query, "--limit", "30" }, 30))) do
          local name, ver, desc = l:match('^(%S+) = "([^"]+)"%s*#?%s*(.*)$')
          if name then out[#out + 1] = { name = name, version = ver, desc = desc } end
        end
        return out
      end,
      item = function(c)
        return {
          title = c.name,
          subtitle = c.version .. (c.desc ~= "" and (" · " .. c.desc) or ""),
          icon = "symbol:shippingbox",
          run = function() zwei.open("https://crates.io/crates/" .. c.name) end,
          actions = {
            {
              "Copy Dependency",
              key = "cmd+c",
              icon = "symbol:doc.on.doc",
              run = function() zwei.clip.set(c.name .. ' = "' .. c.version .. '"') end,
            },
          },
        }
      end,
    },
  },
}
