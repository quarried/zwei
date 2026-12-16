local u = require("zwei.kit").util

local ID <const> = "org.gnu.EmacsClient"

local function ec(args)
  table.insert(args, 1, "emacsclient")
  return u.sh(args, { timeout = 15 })
end

return {
  name = "emacs",
  title = "Emacs",
  app = { ID, "org.gnu.Emacs" },
  cli = "emacsclient",
  url = "https://www.gnu.org/software/emacs/",
  summary = "emacsclient: open files, eval, org capture",
  needs = "cli:emacsclient",
  actions = {
    { "open", "Open", params = { { "path", "file" } }, run = function(p) ec { "-n", p.path } end },
    {
      "file",
      "Open File at Line",
      params = { { "path", "file" }, { "line", "number", default = 1 } },
      run = function(p) ec { "-n", "+" .. math.floor(p.line), p.path } end,
    },
    { "frame", "New Frame", run = function() ec { "-c", "-n" } end },
    {
      "eval",
      "Evaluate Lisp",
      params = { { "expr", "string", "Expression" } },
      returns = "printed result",
      run = function(p) return ec { "-e", p.expr } end,
    },
    {
      "capture",
      "Org Capture",
      params = { { "text", "string" }, { "template", "string", default = "t" } },
      run = function(p) ec { "-n", zwei.url.build("org-protocol://capture", { template = p.template, body = p.text }) } end,
    },
    {
      "running",
      "Server Running",
      returns = "true when an Emacs server answers",
      run = function() return zwei.sh { "emacsclient", "-e", "t" } == "t" end,
    },
  },
}
