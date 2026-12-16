local N <const> = _zwei_native
local open_source <const> = require "zwei.builtin.develop.source"
local DIR <const> = "zwei/examples/packages/"
local ICON <const> = "symbol:shippingbox"

local examples <const> = {
  {
    "estimate_panel",
    "Estimate Panel",
    "Calculate a quote in a small native panel",
    "calculator",
    "mini app form settings",
  },
  {
    "file_fingerprints",
    "File Fingerprints",
    "Copy SHA-256 checksums from the file actions menu",
    "number.square",
    "universal action file async",
  },
  {
    "normalize_tags",
    "Normalize Tags",
    "Clean up a tag list from a command or a reusable workflow block",
    "tag",
    "custom workflow node",
  },
  {
    "project_folders",
    "Project Folders",
    "Find pinned folders and reveal or copy their paths",
    "folder",
    "static source action group",
  },
  {
    "reading_queue",
    "Reading Queue",
    "Save links from Universal Actions and browse them later",
    "bookmark",
    "store url universal action drill",
  },
  {
    "session_counter",
    "Session Counter",
    "Count completed sessions from a command or the menu bar",
    "plus.forwardslash.minus",
    "menu bar store options",
  },
  {
    "snippet_shelf",
    "Snippet Shelf",
    "Search and paste reusable text configured in Settings",
    "text.quote",
    "static source clipboard preview",
  },
  {
    "text_inspector",
    "Text Inspector",
    "Count words and characters as you type",
    "text.magnifyingglass",
    "dynamic query source prefix",
  },
}

local function list()
  local out = {}
  for i, e in ipairs(examples) do
    out[i] = {
      id = e[1],
      name = e[2],
      summary = e[3],
      icon = "symbol:" .. e[4],
      keywords = e[5],
      source = DIR .. e[1] .. ".lua",
    }
  end
  return out
end

local function create(name, src)
  local result, err = N.pkg_new(name, src)
  if not result then
    zwei.toast("Could not create package: " .. err, { kind = "error" })
    return false
  end
  local dir = result.path
  zwei.toast("Created " .. zwei.path.short(dir))
  open_source(dir)
  zwei.reload()
end

local function items()
  local out = {}
  for _, e in ipairs(list()) do
    local src = N.runtime_read(e.source)
    if src then
      local name = "example_" .. e.id
      local dir = zwei.path.join(zwei.paths.plugins, name)
      local function copy() zwei.clip.set(src) end
      local actions = {}
      local existing = zwei.fs.exists(dir .. "/init.lua")
      if existing then
        actions[1] =
          { "Open Local Source", key = "cmd+enter", icon = "symbol:doc.text", run = function() open_source(dir) end }
        actions[2] = { "Open Local Package Folder", icon = "symbol:folder", run = function() zwei.open(dir) end }
      else
        actions[1] = {
          "Create Local Package",
          key = "cmd+enter",
          icon = "symbol:plus.square.dashed",
          run = function() return create(name, src) end,
        }
      end
      out[#out + 1] = {
        id = e.id,
        title = e.name,
        subtitle = e.summary,
        icon = e.icon,
        keywords = { e.keywords },
        badge = existing and "Local copy" or nil,
        preview = zwei.preview.text(src, "lua", { title = "init.lua" }),
        action = "Copy Lua Source",
        run = copy,
        actions = actions,
      }
    end
  end
  return out
end

zwei._rpc["pkg.examples"] = list

return {
  icon = ICON,
  browse = function()
    zwei.push { title = "Package Examples", icon = ICON, placeholder = "Search package examples", items = items }
  end,
}
