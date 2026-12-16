local u = require("zwei.kit").util

local ID <const> = "com.microsoft.OneDrive"

local function folders()
  local out = {}
  for _, p in ipairs(zwei.fs.glob(zwei.path.expand("~/Library/CloudStorage/OneDrive*"))) do
    local info = zwei.fs.stat(p)
    if info and info.dir then out[#out + 1] = { path = p, title = zwei.path.base(p) } end
  end
  table.sort(out, function(a, b) return a.path < b.path end)
  return out
end

local function folder()
  local first = folders()[1]
  return first and first.path
end

local function reveal(path) u.need(zwei.open(path), "Could not open this OneDrive folder") end

return {
  name = "onedrive",
  title = "OneDrive",
  app = ID,
  url = "https://www.microsoft.com/microsoft-365/onedrive/download",
  summary = "Find and reveal the OneDrive folder",
  actions = {
    { "open", "Open OneDrive", run = function() u.open(ID) end },
    { "folder", "Folder Path", returns = "path of the OneDrive folder or nil", run = folder },
    {
      "reveal",
      "Show Folder",
      run = function()
        local all = folders()
        if not all[1] then error("No OneDrive folder in ~/Library/CloudStorage", 0) end
        if all[2] and not zwei.headless then
          local selected = zwei.pick(all, { title = "Show OneDrive Folder" })
          if selected then reveal(selected.path) end
        else
          reveal(all[1].path)
        end
      end,
    },
  },
  sources = {
    {
      "folders",
      "Synced Folders",
      returns = "{title, path}",
      ttl = 300,
      run = folders,
      item = function(f)
        return { title = f.title, file = f.path, icon = "symbol:cloud", run = function() reveal(f.path) end }
      end,
    },
  },
}
