local u = require("zwei.kit").util
local E = require("zwei.kit.editor")

local ID <const> = "com.panic.Nova"

return E.simple({ name = "nova", title = "Nova", id = ID, cli = "nova", url = "https://nova.app" }, function(path)
  if zwei.proc.which("nova") then
    u.sh { "nova", "open", path }
  else
    u.open(ID, path)
  end
end, function(path, line)
  if zwei.proc.which("nova") then
    u.sh { "nova", "open", path, "-l", tostring(line) }
  else
    u.open(ID, path)
  end
end)
