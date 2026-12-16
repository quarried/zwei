local u = require("zwei.kit").util

local DIR <const> = { "dir", "file", "Module", dir = true }

local function go(dir, args, timeout)
  table.insert(args, 1, "go")
  return u.exec(args, { cwd = dir, timeout = timeout or 900 })
end

return {
  name = "go",
  title = "Go",
  cli = "go",
  icon = "symbol:hare",
  url = "https://go.dev/dl/",
  summary = "Build, test, run and tidy Go modules",
  actions = {
    { "version", "Version", returns = "go version", run = function() return go(nil, { "version" }, 10) end },
    {
      "build",
      "Build",
      params = { DIR },
      returns = "go output",
      run = function(p) return go(p.dir, { "build", "./..." }) end,
    },
    {
      "test",
      "Test",
      params = { DIR },
      returns = "go output",
      run = function(p) return go(p.dir, { "test", "./..." }) end,
    },
    {
      "run",
      "Run",
      params = { DIR },
      returns = "program output",
      run = function(p) return go(p.dir, { "run", "." }) end,
    },
    {
      "tidy",
      "Tidy Modules",
      params = { DIR },
      returns = "go output",
      run = function(p) return go(p.dir, { "mod", "tidy" }) end,
    },
    {
      "env",
      "Environment Value",
      params = { { "key", "string", hint = "GOPATH" } },
      returns = "value",
      run = function(p) return go(nil, { "env", p.key }, 10) end,
    },
  },
}
