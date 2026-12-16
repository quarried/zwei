local values <const> = require "zwei.flow.values"

return function(register)
  register("open", {
    title = "Open",
    icon = "arrow.up.forward.square",
    group = "Apps",
    keywords = "launch url file browser with",
    summary = "Opens files, URLs or apps, optionally with a specific app",
    fields = { { "target", "{input}" }, { "with", "", key = "with", type = "app", suggest = "apps" } },
    presets = {
      {
        title = "Open URL in Browser",
        icon = "safari",
        group = "Web",
        args = { "{input}", { key = "with", value = "Safari" } },
        keywords = "chrome safari browser link",
      },
      {
        title = "Search the Web",
        icon = "magnifyingglass",
        group = "Web",
        args = { "https://www.google.com/search?q={input|url}" },
        keywords = "google query",
      },
      {
        title = "Open With App",
        icon = "arrow.up.forward.app",
        group = "Files",
        args = { "{input}", { key = "with", value = "TextEdit" } },
      },
    },
    run = function(input, cfg, ctx)
      local list_ = cfg[1] and ctx.value(cfg[1]) or input
      for _, v in ipairs(values.list(list_)) do
        local s = tostring(v)
        if not s:find("^%a[%w+.-]*:") then s = zwei.path.expand(s) end
        zwei.open(s, { with = (cfg.with or "") ~= "" and cfg.with or nil })
      end
      return input, "out"
    end,
  })
  register("launch", {
    title = "Open App",
    icon = "app",
    group = "Apps",
    keywords = "launch start application run",
    summary = "Opens an app, passing input files to it",
    fields = {
      { "app", "Safari", type = "app", suggest = "apps" },
      { "hide", false, key = "hide" },
    },
    run = function(input, cfg)
      assert(zwei.app.open(cfg[1], { files = type(input) == "table" and input or nil, hide = cfg.hide }))
      return input, "out"
    end,
  })

  local function app(name)
    if name == nil or name == "" then return zwei.app.front() end
    return zwei.app.find(name)
  end

  register("quit", {
    title = "Quit App",
    icon = "xmark.app",
    group = "Apps",
    keywords = "close exit terminate kill application",
    summary = "Quits an app (the front app when empty)",
    fields = { { "app", "", type = "app", suggest = "apps" } },
    run = values.pass(function(_, cfg)
      local a = app(cfg[1])
      if a and a.pid then a:quit() end
    end),
  })
  register("hide", {
    title = "Hide App",
    icon = "eye.slash",
    group = "Apps",
    keywords = "conceal minimize application",
    summary = "Hides an app (the front app when empty)",
    fields = { { "app", "", type = "app", suggest = "apps" } },
    run = values.pass(function(_, cfg)
      local a = app(cfg[1])
      if a and a.pid then a:hide() end
    end),
  })
  register("activate", {
    title = "Activate App",
    icon = "macwindow.on.rectangle",
    group = "Apps",
    keywords = "focus bring front switch to",
    summary = "Brings an app to the front, opening it if needed",
    fields = { { "app", "Finder", type = "app", suggest = "apps" } },
    run = values.pass(function(_, cfg)
      local a = zwei.app.find(cfg[1])
      if a and a.pid then
        a:focus()
      else
        assert(zwei.app.open(cfg[1]))
      end
    end),
  })
  register("apps", {
    title = "Running Apps",
    icon = "square.grid.3x3",
    group = "Apps",
    keywords = "list open processes applications",
    summary = "Names of the running apps",
    run = function()
      return zwei.tbl.map(zwei.app.running(), function(a) return a.name end)
    end,
  })
  register("frontapp", {
    title = "Front App",
    icon = "app.badge.checkmark",
    group = "Apps",
    keywords = "frontmost active current application",
    summary = "The name of the app in front",
    run = function()
      local a = zwei.app.front()
      return a and a.name
    end,
  })

  local SPOTS <const> = zwei.win.positions

  register("window", {
    title = "Move Window",
    icon = "macwindow",
    group = "Apps",
    keywords = "resize snap tile layout half third maximize",
    summary = "Moves the front window (or an app's) to a position",
    fields = { { "position", "left", choices = SPOTS }, { "app", "", key = "app", type = "app", suggest = "apps" } },
    presets = {
      { title = "Maximize Window", icon = "macwindow.badge.plus", args = { "max" }, keywords = "fill full" },
      { title = "Window to Next Screen", icon = "display.2", args = { "next-screen" }, keywords = "monitor display" },
    },
    run = values.pass(function(_, cfg)
      local name, w = cfg.app or "", nil
      for _ = 1, name ~= "" and 30 or 1 do
        if name ~= "" then
          local a = zwei.app.find(name)
          w = a and a.pid and a:windows()[1]
        else
          w = zwei.win.front()
        end
        if w then break end
        zwei.wait(0.1)
      end
      if not w then
        error(name ~= "" and ("No window for " .. name .. ". Open the app first.") or "No window to move", 0)
      end
      if not w:move(cfg[1] or "left", { gap = zwei.option.get("windows.gap", 0) }) then
        error("Couldn’t move this window. Check Accessibility access and try again.", 0)
      end
    end),
  })
  register("windows", {
    title = "Window List",
    icon = "rectangle.stack",
    group = "Apps",
    keywords = "titles open windows",
    summary = "Titles of open windows (of one app when set)",
    fields = { { "app", "", type = "app", suggest = "apps" } },
    run = function(_, cfg)
      local ws
      if (cfg[1] or "") ~= "" then
        local a = zwei.app.find(cfg[1])
        ws = a and a.pid and a:windows() or {}
      else
        ws = zwei.win.list()
      end
      return zwei.tbl.map(ws, function(w) return w.title end)
    end,
  })
  register("menuitem", {
    title = "Click Menu Item",
    icon = "filemenu.and.selection",
    group = "Apps",
    keywords = "menu bar command click",
    summary = "Clicks a menu item such as File > New Window",
    fields = {
      { "path", "File > New Window" },
      { "app", "", key = "app", type = "app", suggest = "apps" },
    },
    run = values.pass(function(_, cfg, ctx)
      local a = app(cfg.app)
      if not a then error("app not running", 0) end
      a:click(zwei.str.split(ctx.text(cfg[1]), "%s*>%s*"))
    end),
  })
  register("space", {
    title = "Switch Space",
    icon = "rectangle.split.3x1",
    group = "Apps",
    keywords = "desktop mission control spaces",
    summary = "Switches Spaces with Mission Control's ⌃← ⌃→ and ⌃1–9 shortcuts",
    fields = { { "to", "next", choices = { "next", "prev", "1", "2", "3", "4", "5", "6", "7", "8", "9" } } },
    run = values.pass(function(_, cfg)
      local to = tostring(cfg[1] or "next")
      zwei.key.tap(to == "next" and "ctrl+right" or to == "prev" and "ctrl+left" or ("ctrl+" .. to))
    end),
  })

  local function argv(cfg, ctx)
    local out = {}
    for i, v in ipairs(cfg.args or {}) do
      out[i] = values.show(ctx.value(v))
    end
    return out
  end

  register("applescript", {
    title = "AppleScript",
    icon = "applescript",
    group = "Apps",
    keywords = "osascript automation tell application",
    summary = "Runs AppleScript; Args reach `on run argv`",
    fields = {
      { "script", "on run argv\n  return item 1 of argv\nend run", type = "text" },
      { "args", { "{input}" }, key = "args", type = "list" },
    },
    run = function(_, cfg, ctx)
      return assert(zwei.auto.osa(cfg[1] or "", { args = argv(cfg, ctx), fill = ctx.fill(cfg[1]) }))
    end,
  })
  register("jxa", {
    title = "JavaScript for Automation",
    icon = "curlybraces",
    group = "Apps",
    keywords = "jxa osascript javascript js",
    summary = "Runs JXA; `argv` holds Args and the returned value comes back as data",
    fields = { { "script", "return argv[0]", type = "text" }, { "args", { "{input}" }, key = "args", type = "list" } },
    run = function(_, cfg, ctx)
      local v, err = zwei.auto.jxa(cfg[1] or "", { args = argv(cfg, ctx), fill = ctx.fill(cfg[1]) })
      if err then error(err, 0) end
      return v
    end,
  })
  register("shortcut", {
    title = "Run Shortcut",
    icon = "square.2.layers.3d",
    group = "Apps",
    keywords = "shortcuts siri automation",
    summary = "Runs a Shortcut with the input and continues with its output",
    fields = { { "name", "", suggest = "shortcuts" }, { "input", "{input}", key = "input" } },
    run = function(input, cfg, ctx)
      local i = ctx.value(values.fallback(cfg.input, "{input}"))
      local out, err = zwei.auto.shortcut(ctx.text(cfg[1]), i ~= nil and i ~= "" and values.show(i) or nil)
      if not out then error(err, 0) end
      return out
    end,
  })
  register("keys", {
    title = "Press Keys",
    icon = "command",
    group = "Apps",
    keywords = "keyboard shortcut chord tap",
    summary = "Presses a key combination",
    fields = { { "chord", "cmd+v", type = "hotkey" } },
    run = values.pass(function(_, cfg) zwei.key.tap(cfg[1]) end),
  })
  register("type", {
    title = "Type Text",
    icon = "keyboard",
    group = "Apps",
    keywords = "keystrokes input typing",
    summary = "Types text into the front app",
    fields = { { "text", "{input}" } },
    run = values.pass(function(_, cfg, ctx) zwei.key.type(ctx.text(cfg[1])) end),
  })
  register("paste", {
    title = "Paste",
    icon = "doc.on.clipboard",
    group = "Apps",
    keywords = "insert clipboard front app",
    summary = "Pastes text into the front app",
    fields = { { "text", "{input}" } },
    run = values.pass(
      function(_, cfg, ctx)
        assert(zwei.clip.paste(ctx.text(cfg[1] or "{input}"), ctx:_clip_options()), "Could not paste")
      end
    ),
  })

  register("run", {
    title = "Run Command",
    icon = "return",
    group = "Apps",
    keywords = "zwei command launcher",
    summary = "Runs a Zwei command by name",
    fields = { { "command", "" } },
    run = values.pass(function(_, cfg, ctx) assert(require("zwei.pkg")._run_wait(cfg[1], nil, ctx)) end),
  })

  register("action", {
    title = "App Action",
    icon = "square.stack.3d.up",
    group = "Apps",
    dynamic = "action",
    keywords = "app kit automate integration",
    summary = "An action from an app kit, such as zwei.kit.music.play",
    fields = { { "action", "", type = "action" } },
    run = function(input, cfg, ctx)
      local fn = cfg[1]
      if type(fn) ~= "function" then error("choose an app action", 0) end
      local p = {}
      for k, v in pairs(cfg) do
        if type(k) == "string" then p[k] = ctx.value(v) end
      end
      local info = zwei.kit._action(fn)
      local first = info and info.params[1]
      if first and p[first.name] == nil and input ~= nil and type(input) ~= "table" then p[first.name] = input end
      local r = fn(p)
      if r == nil then return input, "out" end
      return r
    end,
  })
end
