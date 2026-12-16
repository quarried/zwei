local K <const> = require "zwei.kit"
local fd <const> = K.finder
local B <const> = require "zwei.builtin.files.browse"
local path <const> = zwei.path

local ICON <const> = "symbol:folder"

local function selection()
  local s = fd.selection()
  if #s == 0 then error("Nothing selected in Finder", 0) end
  return s
end

local function copy_paths(paths)
  zwei.clip.copy(
    table.concat(paths, "\n"),
    { toast = #paths == 1 and path.short(paths[1]) or zwei.str.plural(#paths, "path"), icon = ICON }
  )
end

local function copy_as(paths, format, label)
  local out = {}
  for i, p in ipairs(paths) do
    out[i] = format(p)
  end
  zwei.clip.copy(table.concat(out, "\n"), { toast = zwei.str.plural(#out, label), icon = ICON })
end

local function edit_selection(paths)
  for _, p in ipairs(paths) do
    zwei.edit(p)
  end
end

local function selection_actions(paths)
  return {
    {
      title = "Add Selection to File Buffer",
      icon = "symbol:tray.and.arrow.down",
      run = function() B.collect(paths) end,
    },
    { title = "Copy Selected Paths", icon = "symbol:doc.on.doc", run = function() copy_paths(paths) end },
    {
      title = "Copy Selected Names",
      icon = "symbol:textformat",
      run = function() copy_as(paths, path.base, "name") end,
    },
    {
      title = "Copy Selected File URLs",
      icon = "symbol:link",
      run = function() copy_as(paths, zwei.url.file, "file URL") end,
    },
    {
      title = "Copy Selected Files",
      icon = "symbol:doc.on.clipboard",
      run = function() zwei.clip.copy({ files = paths }, { toast = zwei.str.plural(#paths, "file"), icon = ICON }) end,
    },
    {
      title = "Open Selection in Editor",
      icon = "symbol:chevron.left.forwardslash.chevron.right",
      run = function() edit_selection(paths) end,
    },
  }
end

local function selection_view(title, make_items)
  zwei.push {
    title = title,
    icon = ICON,
    items = function()
      local paths = fd.selection()
      return #paths > 0 and make_items(paths) or {}
    end,
    empty = {
      icon = "cursorarrow.click",
      title = "Nothing Selected",
      subtitle = "Select files in Finder, then try again.",
    },
  }
end

local function selected_items(paths)
  local entries, err = zwei.worker("zwei.builtin.files.scan", { paths = paths })
  if not entries then error(err, 0) end
  local items = {}
  for i, entry in ipairs(entries) do
    if entry.missing then
      items[i] = {
        title = path.base(entry.path),
        icon = "symbol:exclamationmark.triangle",
        disabled = "File unavailable",
        subtitle = path.short(entry.path) .. " · Unavailable",
      }
    else
      items[i] = B.item(entry.path, entry.dir)
      items[i].subtitle = path.short(entry.path)
    end
  end
  return items
end

local function selection_options() selection_view("Finder Selection Actions", selection_actions) end

local function new_file(dir)
  local name = zwei.ask("File name", { default = "untitled.txt", icon = ICON })
  if not name or name == "" then return end
  if name == "." or name == ".." or name:find("[/%z]") then error("Enter a file name without folder components", 0) end
  local dest = path.join(dir or fd.dir(), name)
  require("zwei.builtin.files.stage").empty(dest)
  fd.reveal(dest)
end

local function folder_actions(dir)
  return {
    { title = "Browse Folder", icon = "symbol:folder", run = function() return B.open(dir) end },
    {
      title = "Search This Folder",
      icon = "symbol:doc.text.magnifyingglass",
      run = function() return B.search(nil, dir) end,
    },
    { title = "Copy Folder Path", icon = "symbol:doc.on.doc", run = function() copy_paths { dir } end },
    {
      title = "Copy Folder File URL",
      icon = "symbol:link",
      run = function() copy_as({ dir }, zwei.url.file, "file URL") end,
    },
    { title = "Reveal Folder in Finder", icon = "symbol:arrow.up.forward.app", run = function() fd.reveal(dir) end },
    {
      title = "Open Folder in Editor",
      icon = "symbol:chevron.left.forwardslash.chevron.right",
      run = function() zwei.edit(dir) end,
    },
    { title = "Open Folder in Terminal", icon = "symbol:terminal", run = function() zwei.term(nil, { dir = dir }) end },
    { title = "New Text File Here", icon = "symbol:doc.badge.plus", run = function() new_file(dir) end },
  }
end

local function folder_options()
  zwei.push { title = "Finder Folder Actions", icon = ICON, items = function() return folder_actions(fd.dir()) end }
end

return {
  name = "finder",
  title = "Finder",
  icon = ICON,
  order = 65,
  needs = "kit:finder",
  options = {
    { "editor", "auto", title = "Editor", group = "Open With", hidden = true },
    { "terminal", "auto", title = "Terminal", group = "Open With", hidden = true },
  },
  commands = {
    {
      "Finder: Add Selection to File Buffer",
      icon = "symbol:tray.and.arrow.down",
      needs = "pkg:files",
      run = function() B.collect(selection()) end,
      drill = selection_options,
      drill_title = "Selection Actions",
    },
    {
      "Finder: Copy Selected Paths",
      icon = "symbol:doc.on.doc",
      keywords = { "path" },
      run = function() copy_paths(selection()) end,
      drill = selection_options,
      drill_title = "Selection Actions",
    },
    {
      "Finder: Copy Front Folder Path",
      icon = "symbol:folder",
      run = function() copy_paths { fd.dir() } end,
      drill = folder_options,
      drill_title = "Folder Actions",
    },
    {
      "Finder: Open Selection in Editor",
      icon = "symbol:chevron.left.forwardslash.chevron.right",
      keywords = { "code" },
      run = function() edit_selection(selection()) end,
      drill = selection_options,
      drill_title = "Selection Actions",
    },
    {
      "Finder: Open Folder in Editor",
      icon = "symbol:chevron.left.forwardslash.chevron.right",
      keywords = { "code", "project" },
      run = function() zwei.edit(fd.dir()) end,
      drill = folder_options,
      drill_title = "Folder Actions",
    },
    {
      "Finder: Open Folder in Terminal",
      icon = "symbol:terminal",
      keywords = { "shell", "cd" },
      run = function() zwei.term(nil, { dir = fd.dir() }) end,
      drill = folder_options,
      drill_title = "Folder Actions",
    },
    {
      "Finder: Browse Front Folder",
      icon = ICON,
      keywords = { "files", "list" },
      keep_open = true,
      needs = "pkg:files",
      run = function() B.open(fd.dir()) end,
      drill = folder_options,
      drill_title = "Folder Actions",
    },
    {
      "Finder: Search Front Folder",
      icon = "symbol:doc.text.magnifyingglass",
      keywords = { "files", "find", "subfolders" },
      needs = "pkg:files",
      run = function() return B.search(nil, fd.dir()) end,
      drill = folder_options,
      drill_title = "Folder Actions",
    },
    {
      "Finder: Get Info",
      icon = "symbol:info.circle",
      run = function() fd.info(selection()[1]) end,
      drill = selection_options,
      drill_title = "Selection Actions",
    },
    {
      "Finder: Selection in Launcher",
      icon = "symbol:checklist",
      keywords = { "selected" },
      run = function() selection_view("Finder Selection", selected_items) end,
      drill = selection_options,
      drill_title = "Selection Actions",
    },
    {
      "Finder: New Text File Here",
      icon = "symbol:doc.badge.plus",
      keywords = { "create", "touch" },
      run = function() new_file() end,
      drill = folder_options,
      drill_title = "Folder Actions",
    },
  },
}
