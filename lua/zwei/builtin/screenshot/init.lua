local icon <const> = "symbol:camera.viewfinder"

local function take(mode, dest)
  local o = zwei.opt.screenshot
  dest = dest or o.destination
  if zwei.sys.perm("screen") == "denied" then
    zwei.host_op("perm.ask", { name = "screen" })
    zwei.fail("Allow Screen Recording for Zwei, then try again")
  end
  zwei.hide { instant = true }
  local result, err = zwei.screen.shot {
    mode = mode,
    backend = dest == "im" and "pst" or o.backend,
    cursor = o.cursor,
    dir = o.folder,
    clip = dest == "clipboard",
    im = dest == "im",
  }
  if err then zwei.fail(err) end
  if not result or dest == "im" then return end
  zwei.toast(dest == "clipboard" and "Copied screenshot" or "Saved " .. zwei.path.short(result), { icon = icon })
end

local function label(mode)
  local o = zwei.opt.screenshot
  local pst = o.backend == "pst" or o.destination == "im"
  local name = pst and "pst" or "macOS"
  if mode == "window" then name = name .. (pst and " · Focused window" or " · Pick a window") end
  if mode == "screen" then name = name .. (pst and " · All screens" or " · Main screen") end
  local dest = o.destination == "file" and zwei.path.short(o.folder) or o.destination == "im" and "im" or "Clipboard"
  return name .. " · " .. dest
end

local function command(mode, title, symbol, keyword)
  return {
    title,
    id = mode,
    icon = "symbol:" .. symbol,
    keywords = { "capture", "screen shot", "snapshot", "pst", keyword },
    state = function() return label(mode) end,
    run = function() take(mode) end,
    actions = {
      { "Copy to Clipboard", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() take(mode, "clipboard") end },
      { "Save to Folder", key = "cmd+s", icon = "symbol:folder", run = function() take(mode, "file") end },
      { "Open in im via pst", key = "cmd+i", icon = "symbol:photo", run = function() take(mode, "im") end },
      { "Screenshot Settings…", icon = "symbol:gearshape", run = function() zwei.settings.open("screenshot") end },
    },
  }
end

return {
  name = "screenshot",
  title = "Screenshot",
  icon = icon,
  order = 31,
  options = {
    { "backend", "native", choices = { { value = "native", title = "macOS" }, { value = "pst", title = "pst" } } },
    {
      "destination",
      "file",
      choices = {
        { value = "file", title = "Save to Folder" },
        { value = "clipboard", title = "Copy to Clipboard" },
        { value = "im", title = "Open in im via pst" },
      },
    },
    { "folder", "~/Desktop", title = "Save Folder" },
    { "cursor", false, title = "Include Pointer When Supported" },
  },
  commands = {
    command("region", "Screenshot Region", "viewfinder", "selection"),
    command("window", "Screenshot Window", "macwindow", "app"),
    command("screen", "Screenshot Full Screen", "display", "display"),
  },
}
