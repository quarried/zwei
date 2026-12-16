local E = require("zwei.kit.editor")
local B = require("zwei.kit.browser")

local ID <const> = "dev.zed.Zed"

local open, file = E.cli(ID, "Contents/MacOS/cli", "zed")

local function recent()
  local dbs = zwei.fs.glob(zwei.path.expand("~/Library/Application Support/Zed/db/0-*/db.sqlite"))
  if not dbs[1] then return {} end
  local out, seen = {}, {}
  for _, row in ipairs(B.sql(dbs[1], "SELECT * FROM workspaces ORDER BY timestamp DESC LIMIT 60")) do
    local raw = tostring(row.paths or row.local_paths or "")
    for path in raw:gmatch('(/[^%z\n"]+)') do
      if not seen[path] then
        seen[path] = true
        out[#out + 1] = { path = path, dir = true }
      end
    end
  end
  return out
end

return E.simple({ name = "zed", title = "Zed", id = ID, cli = "zed", url = "https://zed.dev" }, open, file, recent)
