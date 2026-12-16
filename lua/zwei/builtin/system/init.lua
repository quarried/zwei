local sys = zwei.sys

local function confirm(name, fn)
  return function()
    local list = zwei.opt.system.confirm
    for _, n in ipairs(list) do
      if n == name and not zwei.confirm(name .. "?", { ok = name, danger = true, default = "cancel" }) then return end
    end
    zwei.hide()
    local r, err = fn()
    if type(r) == "table" and not r.ok then zwei.fail(r.stderr) end
    if r == nil and err then zwei.fail(err) end
  end
end

local function toggle(fn, name)
  return function()
    local current, err = fn()
    if type(current) == "table" then current = current.on end
    if current == nil then zwei.fail(err or name .. " unavailable") end
    local value, why = fn(not current)
    if type(value) == "table" then value = value.on end
    if value ~= not current then zwei.fail(why or "Could not change " .. name) end
    zwei.toast(name .. (value and " on" or " off"))
  end
end

local function background() return zwei.opt.system.background or zwei.option.get("system.terminal") == "background" end

local function terminal_name()
  local name, app = zwei.kit.choose "terminal"
  return name and zwei.kit.meta(name).title or app or "terminal"
end

local function output(cmd)
  local r = zwei.proc.run(cmd, { timeout = 60 })
  local out = zwei.str.trim(((r.stdout or "") .. (r.stderr or "")))
  if out == "" then out = r.ok and "Done, no output." or ("Exited with code " .. tostring(r.code)) end
  zwei.push {
    title = cmd,
    items = {
      {
        title = r.ok and "Finished" or ("Exited with code " .. tostring(r.code)),
        subtitle = cmd,
        icon = r.ok and "symbol:checkmark.circle" or "symbol:exclamationmark.triangle",
        text = out,
        action = "Copy Output",
        run = function() zwei.clip.set(out) end,
        preview = { text = out, mono = true },
        actions = { { "Run Again", key = "cmd+r", icon = "symbol:arrow.clockwise", run = function() output(cmd) end } },
      },
    },
  }
  return false
end

local function run(cmd)
  if background() then return output(cmd) end
  zwei.term(cmd)
end

local function actions(cmd)
  return {
    {
      "Run and Show Output",
      key = "cmd+enter",
      icon = "symbol:text.alignleft",
      run = function() return output(cmd) end,
    },
    { "Run in Terminal", key = "cmd+t", icon = "symbol:terminal", run = function() zwei.term(cmd) end },
    { "Copy Command", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.copy(cmd) end },
  }
end

local function tool_actions(cmd, path, name)
  local a = actions(cmd)
  table.insert(a, 1, {
    "Open Manual",
    key = "cmd+m",
    icon = "symbol:book",
    run = function() zwei.open("x-man-page://" .. zwei.url.encode(name)) end,
  })
  a[#a + 1] = { "Reveal in Finder", icon = "symbol:folder", run = function() zwei.open(path, { reveal = true }) end }
  return a
end

local function scan()
  local cmd = {
    "/bin/sh",
    "-c",
    [[
    for dir do
      for file in "$dir"/*; do
        [ -x "$file" ] && [ -f "$file" ] && printf '%s\0' "$file"
      done
    done
    exit 0]],
    "zwei",
  }
  local tools, seen = {}, {}
  for dir in zwei.proc.path():gmatch("[^:]+") do
    if not seen[dir] then
      seen[dir], cmd[#cmd + 1] = true, dir
    end
  end
  local result, err = zwei.sh(cmd, { timeout = 6 })
  if not result then return nil, err end
  seen = {}
  for path in result:gmatch("[^\0]+") do
    local dir, name = path:match("^(.*)/([^/]+)$")
    if name and not seen[name] then
      seen[name] = true
      tools[#tools + 1] = { name = name, path = path, dir = dir }
    end
  end
  table.sort(tools, function(a, b) return #a.name < #b.name or #a.name == #b.name and a.name < b.name end)
  return tools
end

local function tools()
  return zwei.store.cache("system.tools", 60, scan, {
    mem = true,
    stale = true,
    on_refresh = function(value)
      if value then zwei.refresh("shell") end
    end,
  }) or {}
end

local function shell(text, ctx)
  if text == "" then return {} end
  local bg = background()
  local out = {
    {
      title = "Run “" .. text .. "”",
      subtitle = bg and "Show output" or ("In " .. terminal_name()),
      icon = "symbol:terminal",
      score = 50,
      keep_open = bg,
      run = function() return run(text) end,
      actions = actions(text),
    },
  }
  if text:find("%s") then return out end
  if ctx then ctx.set(out) end
  for _, tool in ipairs(tools()) do
    if #out > 25 then break end
    if tool.name ~= text and tool.name:sub(1, #text) == text then
      local cmd = tool.name:match("^[%w_+%.%-]+$") or zwei.str.shell(tool.name)
      out[#out + 1] = {
        title = tool.name,
        subtitle = tool.dir,
        icon = "symbol:apple.terminal",
        id = "tool." .. cmd,
        action = "Complete",
        keep_open = true,
        run = function()
          zwei.query("> " .. cmd .. " ")
          return false
        end,
        actions = tool_actions(cmd, tool.path, tool.name),
      }
    end
  end
  return out
end

return {
  name = "system",
  title = "System",
  icon = "symbol:gearshape.2",
  order = 30,
  options = {
    {
      "confirm",
      { "Restart", "Shut Down", "Log Out", "Empty Trash" },
      type = "multiselect",
      choices = { "Sleep", "Restart", "Shut Down", "Log Out", "Empty Trash" },
      title = "Confirm Before",
      group = "General",
    },
    {
      "terminal",
      "Terminal",
      choices = { "Terminal", "iTerm", "Ghostty", "background" },
      title = "Shell Commands Run In",
      group = "General",
      hidden = true,
    },
    { "background", false, title = "Run Shell Commands in Background", group = "General" },
    {
      "eject_exclude",
      {},
      type = "list",
      title = "Never Eject",
      group = "Finder",
      description = "Disk names or full mount paths.",
    },
  },
  sources = {
    { name = "shell", title = "Shell", prefix = ">", root = true, query = shell, frecency = false },
  },
  commands = {
    {
      "Shell Command",
      icon = "symbol:terminal",
      keywords = { "run", "command line" },
      keep_open = true,
      run = function()
        zwei.query("> ")
        return false
      end,
    },
    {
      "Lock Screen",
      icon = "symbol:lock",
      run = function()
        zwei.hide()
        sys.lock()
      end,
    },
    { "Sleep", icon = "symbol:moon", run = confirm("Sleep", sys.sleep) },
    {
      "Sleep Displays",
      icon = "symbol:display",
      run = function()
        zwei.hide()
        sys.displaysleep()
      end,
    },
    { "Restart", icon = "symbol:arrow.clockwise", run = confirm("Restart", sys.restart) },
    { "Shut Down", icon = "symbol:power", run = confirm("Shut Down", sys.shutdown) },
    { "Log Out", icon = "symbol:rectangle.portrait.and.arrow.right", run = confirm("Log Out", sys.logout) },
    { "Empty Trash", icon = "symbol:trash", run = confirm("Empty Trash", sys.emptytrash) },
    {
      "Screen Saver",
      icon = "symbol:sparkles.tv",
      run = function()
        zwei.hide()
        sys.screensaver()
      end,
    },
    {
      "Toggle Dark Mode",
      icon = "symbol:circle.lefthalf.filled",
      keywords = { "appearance", "light", "theme" },
      run = toggle(sys.dark, "Dark Mode"),
    },
    {
      "Toggle Wi-Fi",
      icon = "symbol:wifi",
      keywords = { "network", "wireless" },
      run = toggle(sys.wifi, "Wi-Fi"),
    },
    {
      "Toggle Bluetooth",
      icon = "symbol:dot.radiowaves.left.and.right",
      needs = { "cli:blueutil" },
      run = toggle(sys.bluetooth, "Bluetooth"),
    },
    {
      "Toggle Hidden Files",
      icon = "symbol:eye",
      keywords = { "finder", "dotfiles" },
      run = function()
        local raw, err = zwei.sh { "/usr/bin/defaults", "read", "com.apple.finder", "AppleShowAllFiles" }
        if not raw and not (err or ""):find("does not exist", 1, true) then zwei.fail(err) end
        local on = raw == "1" or (raw or ""):lower() == "true" or (raw or ""):lower() == "yes"
        zwei.kit.run("finder", "hidden", { on = not on })
        zwei.toast(on and "Finder hides hidden files" or "Finder shows hidden files")
      end,
    },
    {
      "Eject Disk",
      icon = "symbol:eject",
      keywords = { "drives", "usb", "volumes" },
      run = function() return zwei.kit.browse("finder", "disks") end,
    },
    {
      "Eject All Disks",
      icon = "symbol:eject",
      run = function()
        local n = zwei.kit.run("finder", "eject")
        if not n then return end
        zwei.toast(n == 0 and "No disks to eject" or ("Ejected " .. zwei.str.plural(n, "disk")))
      end,
    },
    {
      "Quit Process",
      icon = "symbol:xmark.octagon",
      keywords = { "kill", "activity" },
      run = function() require("zwei.builtin.system.processes").open() end,
    },
    {
      "System Information",
      icon = "symbol:info.circle",
      keywords = { "about", "mac" },
      run = function()
        local i = sys.info()
        zwei.push {
          title = "This Mac",
          items = {
            { title = i.host, subtitle = "Name", icon = "symbol:laptopcomputer", text = i.host },
            { title = "macOS " .. i.os, subtitle = i.build, icon = "symbol:apple.logo", text = i.os },
            { title = i.chip, subtitle = "Chip", icon = "symbol:cpu", text = i.chip },
            {
              title = string.format("%d GB", (i.memory or 0) // 1073741824),
              subtitle = "Memory",
              icon = "symbol:memorychip",
            },
            { title = i.model, subtitle = "Model", icon = "symbol:desktopcomputer", text = i.model },
          },
        }
      end,
    },
  },
}
