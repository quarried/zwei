local schedule <const> = require "zwei.flow.schedule"

return function(register)
  register("start", {
    title = "Run Manually",
    icon = "play",
    group = "Triggers",
    trigger = true,
    keywords = "manual button test",
    summary = "Starts when you press Run",
    fields = {},
  })
  register("hotkey", {
    title = "Hotkey",
    icon = "keyboard",
    group = "Triggers",
    trigger = true,
    keywords = "shortcut key chord",
    summary = "Starts on a keyboard shortcut, globally or in one app",
    fields = {
      { "chord", "", type = "hotkey" },
      { "app", "", key = "app", type = "app", hint = "any app", suggest = "apps" },
      { "except", false, key = "except", title = "Except this app" },
      { "input", "none", key = "input", choices = { "none", "app name", "bundle id" } },
    },
    start = function(...) return require("zwei.flow.hotkey")(...) end,
  })
  register("command", {
    title = "Command",
    icon = "command",
    group = "Triggers",
    trigger = true,
    keywords = "launcher search keyword",
    summary = "Run by name or alias. Type text after it, or press Right Arrow to enter input.",
    fields = {
      { "title", "", type = "string" },
      { "icon", "", key = "icon", type = "symbol" },
      { "alias", "", key = "alias", type = "string" },
    },
    start = require("zwei.flow.commands").start,
  })
  register("schedule", {
    title = "Every",
    icon = "clock",
    group = "Triggers",
    trigger = true,
    keywords = "schedule interval repeat timer cron",
    summary = "Starts again and again on an interval",
    fields = { { "every", "1h", key = "every", type = "duration" } },
    start = function(cfg, emit)
      local t = zwei.timer.every(schedule.interval(cfg), function() emit(os.time()) end)
      return function() t:stop() end
    end,
  })

  register("at", {
    title = "Time of Day",
    icon = "alarm",
    group = "Triggers",
    trigger = true,
    keywords = "schedule daily morning clock alarm weekday",
    summary = "Starts at a time every day",
    fields = {
      { "time", "09:00", hint = "HH:MM" },
      { "days", "every", key = "days", choices = { "every", "weekdays", "weekends" } },
    },
    start = function(cfg, emit)
      local t
      local function arm()
        t = zwei.timer.at(schedule.next_at(cfg), function()
          arm()
          emit(os.time())
        end)
      end
      arm()
      return function() t:stop() end
    end,
  })
  register("event", {
    title = "Event",
    icon = "bolt",
    group = "Triggers",
    trigger = true,
    keywords = "system notification signal",
    summary = "Starts when Zwei or macOS sends an event",
    fields = { { "event", "sys.wake", suggest = "events" } },
    presets = {
      { title = "Wake from Sleep", icon = "sun.max", args = { "sys.wake" }, keywords = "wake resume" },
      { title = "Going to Sleep", icon = "moon.zzz", args = { "sys.sleep" }, keywords = "sleep" },
      { title = "Screen Locked", icon = "lock", args = { "sys.lock" }, keywords = "lock" },
      { title = "Screen Unlocked", icon = "lock.open", args = { "sys.unlock" }, keywords = "unlock login" },
      {
        title = "Appearance Changed",
        icon = "circle.lefthalf.filled",
        args = { "sys.dark" },
        keywords = "dark light mode",
      },
      { title = "Display Changed", icon = "display.2", args = { "screen.change" }, keywords = "monitor screen" },
      {
        title = "Space Changed",
        icon = "square.split.2x1",
        args = { "space.change" },
        keywords = "desktop mission control",
      },
    },
    start = function(cfg, emit)
      return zwei.on(cfg[1], function(v) emit(v) end)
    end,
  })
  register("appevent", {
    title = "App Event",
    icon = "app.badge",
    group = "Triggers",
    trigger = true,
    keywords = "application launched quit activated focus switch",
    summary = "Starts when an app launches, quits or comes to the front",
    fields = {
      { "when", "launch", choices = { "launch", "quit", "focus" } },
      { "app", "", key = "app", type = "app", hint = "any app", suggest = "apps" },
    },
    start = function(cfg, emit)
      local want = (cfg.app or ""):lower()
      return zwei.on("app." .. (cfg[1] or "launch"), function(a)
        a = a or {}
        if want == "" or (a.name or ""):lower() == want or a.id == cfg.app then emit(a.name) end
      end)
    end,
  })
  register("copied", {
    title = "Clipboard Changed",
    icon = "doc.on.clipboard",
    group = "Triggers",
    trigger = true,
    keywords = "copy pasteboard",
    summary = "Starts with the text whenever you copy",
    fields = {},
    start = function(_, emit)
      return zwei.on("clip.change", function(e) emit(e and e.text) end)
    end,
  })
  register("watch", {
    title = "Folder Changed",
    icon = "folder.badge.gearshape",
    group = "Triggers",
    trigger = true,
    keywords = "files added downloads monitor",
    summary = "Starts with the changed paths in a folder",
    fields = { { "path", "~/Downloads", type = "folder" } },
    start = function(cfg, emit)
      local w = zwei.fs.watch(cfg[1], function(p) emit(p) end)
      return function() w:stop() end
    end,
  })
  register("link", {
    title = "Link",
    icon = "link",
    group = "Triggers",
    trigger = true,
    keywords = "url scheme zwei:// deep link",
    summary = "Starts from a zwei://route?input=… link",
    fields = { { "route", "my-flow" } },
    start = function(cfg, emit)
      return zwei.url.handle(cfg[1], function(q) emit(q.input or q.q) end)
    end,
  })
end
