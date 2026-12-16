local u = require("zwei.kit").util

local ID <const> = "dev.warp.Warp-Stable"

local function configs()
  local out = {}
  for _, f in ipairs(zwei.fs.glob(zwei.path.expand("~/.warp/launch_configurations/*.yaml"))) do
    local raw = zwei.fs.read(f) or ""
    out[#out + 1] = {
      name = raw:match("\nname:%s*['\"]?([^\n'\"]+)") or raw:match("^name:%s*['\"]?([^\n'\"]+)") or zwei.path.stem(f),
      path = f,
    }
  end
  return out
end

return {
  name = "warp",
  title = "Warp",
  app = ID,
  url = "https://www.warp.dev",
  summary = "New windows, tabs and launch configs",
  actions = {
    {
      "open",
      "New Window Here",
      params = { { "dir", "file", "Folder", dir = true, default = "~" } },
      run = function(p) u.open(ID, zwei.url.build("warp://action/new_window", { path = p.dir })) end,
    },
    {
      "tab",
      "New Tab Here",
      params = { { "dir", "file", "Folder", dir = true, default = "~" } },
      run = function(p) u.open(ID, zwei.url.build("warp://action/new_tab", { path = p.dir })) end,
    },
    {
      "launch",
      "Open Launch Configuration",
      params = { { "name", "string" } },
      run = function(p) u.open(ID, "warp://launch/" .. zwei.url.encode(p.name)) end,
    },
  },
  sources = {
    {
      "configs",
      "Launch Configurations",
      returns = "{name, path}",
      ttl = 60,
      run = configs,
      item = function(c)
        return {
          title = c.name,
          subtitle = zwei.path.short(c.path),
          icon = "symbol:play.rectangle",
          run = function() u.open(ID, "warp://launch/" .. zwei.url.encode(c.name)) end,
        }
      end,
    },
  },
}
