local NAME <const> = "example_project_folders"
local ICON <const> = "symbol:folder"

local function folders()
  local out = {}
  for _, value in ipairs(zwei.opt[NAME].folders) do
    local dir = zwei.path.expand(value)
    local stat = zwei.fs.stat(dir)
    out[#out + 1] = {
      id = dir,
      title = zwei.path.base(dir),
      subtitle = zwei.path.short(dir),
      icon = ICON,
      file = stat and stat.dir and dir or nil,
      action = "Open Folder",
      disabled = (not stat or not stat.dir) and "Choose an existing folder in Settings" or nil,
      run = function() zwei.open(dir) end,
      actions = {
        {
          "Folder Actions",
          icon = ICON,
          items = {
            {
              "Reveal in Finder",
              icon = "symbol:magnifyingglass",
              run = function() zwei.open(dir, { reveal = true }) end,
            },
            {
              "Copy Absolute Path",
              icon = "symbol:doc.on.doc",
              key = "cmd+c",
              run = function() zwei.clip.set(dir) end,
            },
            { "Copy Folder Name", icon = "symbol:textformat", run = function() zwei.clip.set(zwei.path.base(dir)) end },
          },
        },
      },
    }
  end
  return out
end

---@type zwei.Package
return {
  name = NAME,
  title = "Project Folders",
  icon = ICON,
  options = { { "folders", { "~", "~/Documents", "~/Downloads" }, type = "list", title = "Pinned Folders" } },
  commands = {
    {
      "Browse Project Folders",
      icon = ICON,
      view = { title = "Project Folders", placeholder = "Search folders", source = NAME .. ".folders" },
    },
  },
  sources = {
    { name = NAME .. ".folders", title = "Project Folders", icon = ICON, root = false, ttl = 2, items = folders },
  },
}
