local u = require("zwei.kit").util

local ID <const> = "com.mitchellh.ghostty"

return {
  name = "ghostty",
  title = "Ghostty",
  app = ID,
  url = "https://ghostty.org",
  summary = "New windows and commands",
  actions = {
    {
      "open",
      "New Window Here",
      params = { { "dir", "file", "Folder", dir = true, default = "~" } },
      run = function(p) u.sh { "open", "-n", "-b", ID, "--args", "--working-directory=" .. p.dir } end,
    },
    {
      "run",
      "Run Command",
      params = { { "cmd", "string", "Command" }, { "dir", "file", "Folder", dir = true, default = "~" } },
      run = function(p)
        local shell = zwei.str.shell(os.getenv("SHELL") or "/bin/zsh")
        local script = p.cmd ~= "" and (p.cmd .. "; exec " .. shell) or ("exec " .. shell)
        u.sh { "open", "-n", "-b", ID, "--args", "--working-directory=" .. p.dir, "-e", "/bin/sh", "-lc", script }
      end,
    },
  },
}
