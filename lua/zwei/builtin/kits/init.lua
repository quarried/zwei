local K = require "zwei.kit"
local C = K.command

local links <const> = require "zwei.kit.links"

local function projects(errors)
  local jobs, titles = {}, {}
  for _, name in ipairs(K.members("Editors")) do
    local editor = K._source(name, "recent")
    if editor and zwei.has("kit:" .. name) then
      titles[#titles + 1] = editor.title
      jobs[#jobs + 1] = function() return K.items(name, "recent") end
    end
  end
  local out, seen = {}, {}
  local rows, failures = zwei.all(jobs)
  for i, title in ipairs(titles) do
    local items = rows[i]
    if not items and errors and failures and failures[i] then items = { zwei._task.error_row(failures[i], title) } end
    for _, it in ipairs(items or {}) do
      local key = (it.file or it.title) .. "\0" .. title
      if (errors or not it.disabled) and not seen[key] then
        seen[key] = true
        it.badge = it.badge or title
        out[#out + 1] = it
      end
    end
  end
  return out
end

local function info(name, action, fmt, params)
  return function() zwei.toast(fmt(K.run(name, action, params and params())), { icon = K.meta(name).icon }) end
end

local function weather() return { place = zwei.opt.kits.place, units = zwei.opt.kits.units } end

return {
  name = "kits",
  title = "App Actions",
  icon = "symbol:square.stack.3d.up",
  order = 35,
  summary = "Automations for the apps and tools on this Mac",
  options = {
    {
      "place",
      "",
      title = "City",
      group = "Weather",
      description = "Sent to wttr.in when you run a weather command. Blank uses your IP.",
    },
    { "units", "metric", title = "Units", group = "Weather", choices = { "metric", "us" } },
  },
  sources = {
    {
      name = "kits.projects",
      title = "Recent Projects",
      icon = "symbol:folder",
      ttl = 120,
      weight = 0.8,
      items = projects,
    },
    K.source("settings", "panes", { name = "kits.settings", title = "Settings Panes", ttl = 3600, weight = 0.9 }),
    K.source("shortcuts", "list", { name = "kits.shortcuts", title = "Shortcuts", ttl = 120, weight = 0.9 }),
  },
  commands = {
    {
      "App Actions",
      icon = "symbol:square.stack.3d.up",
      keywords = { "kit", "automation", "integrations" },
      view = function()
        return K._view { filter = function(_, _, builtin) return builtin ~= "Browsers" end }
      end,
    },
    {
      "Recent Projects",
      icon = "symbol:folder.badge.gearshape",
      keywords = { "editor", "ide", "code" },
      view = function()
        return {
          title = "Recent Projects",
          placeholder = "Search projects",
          items = function() return projects(true) end,
        }
      end,
    },

    C("shortcuts", "list", { icon = "symbol:square.2.layers.3d", title = "Run Shortcut", keywords = { "automation" } }),
    C("shortcuts", "folders", { icon = "symbol:folder", title = "Shortcut Folders", keywords = { "automation" } }),
    C("shortcuts", "create", { icon = "symbol:square.2.layers.3d", title = "New Shortcut" }),
    C("settings", "open", { icon = "symbol:gearshape", title = "Open Settings Pane", keywords = { "preferences" } }),
    C(
      "settings",
      "privacy",
      { icon = "symbol:gearshape", title = "Open Privacy Settings", keywords = { "permissions", "security" } }
    ),

    C("notes", "search", { icon = "symbol:note.text", title = "Search Notes" }),
    C("notes", "add", { icon = "symbol:note.text", title = "New Note", ask = { "body" }, done = "Note created" }),
    C(
      "reminders",
      "add",
      { icon = "symbol:checklist", title = "New Reminder", ask = { "due" }, done = "Reminder added" }
    ),
    C(
      "reminders",
      "today",
      { icon = "symbol:checklist", title = "Reminders Due Today", keywords = { "todo", "tasks" } }
    ),
    C(
      "calendar",
      "events",
      { icon = "symbol:calendar", title = "Today's Events", keywords = { "agenda", "schedule" }, params = { days = 1 } }
    ),
    C("calendar", "events", {
      icon = "symbol:calendar",
      title = "This Week's Events",
      keywords = { "agenda" },
      params = {
        start = function() return zwei.nl.period("this week").from end,
        days = 7,
        hide_finished = false,
      },
    }),
    C(
      "contacts",
      "search",
      { icon = "symbol:person.crop.rectangle", title = "Search Contacts", keywords = { "people", "phone", "email" } }
    ),
    C("mail", "inbox", { icon = "symbol:envelope", title = "Mail Inbox", keywords = { "email" } }),
    C("mail", "compose", { icon = "symbol:envelope", title = "New Email", ask = { "subject" } }),
    C("music", "playlists", { icon = "symbol:music.note", title = "Play Playlist", keywords = { "music" } }),
    C(
      "music",
      "search",
      { icon = "symbol:music.note", title = "Search Music Library", keywords = { "song", "track" } }
    ),
    C("weather", "forecast", {
      icon = "symbol:cloud.sun",
      title = "Weather Forecast",
      params = {
        place = function() return zwei.opt.kits.place end,
        units = function() return zwei.opt.kits.units end,
      },
    }),
    {
      "Current Weather",
      icon = "symbol:cloud.sun",
      needs = "kit:weather",
      subtitle = "From wttr.in",
      keywords = { "temperature" },
      run = info(
        "weather",
        "now",
        function(w)
          return zwei.str.join(
            " · ",
            w.place,
            w.temp .. "°" .. w.unit,
            w.desc,
            w.feels and ("Feels like " .. w.feels .. "°")
          )
        end,
        weather
      ),
    },

    C("zoom", "join", {
      icon = "symbol:video",
      title = "Join Zoom Meeting",
      defaults = { meeting = function() return links.default("zoom") end },
    }),
    C(
      "teams",
      "join",
      { title = "Join Teams Meeting", defaults = { url = function() return links.default("teams") end } }
    ),
    C("things", "add", { title = "New Things To-Do", ask = { "when" } }),
    C("things", "todos", { title = "Things Today", params = { list = "today" } }),
    C("obsidian", "daily", { title = "Obsidian Daily Note" }),
    C("obsidian", "notes", { title = "Search Obsidian Notes" }),
    C("spotify", "search", { title = "Search Spotify" }),

    C(
      "system",
      "nightshift",
      { title = "Toggle Night Shift", params = { state = "toggle" }, done = "Night Shift toggled" }
    ),
    C(
      "system",
      "focus",
      { title = "Toggle Focus", params = { state = "toggle" }, keywords = { "do not disturb", "dnd" } }
    ),
    {
      "Storage",
      icon = "symbol:internaldrive",
      needs = "kit:system",
      keywords = { "disk", "space" },
      run = info("system", "storage", function(s) return s.text end),
    },
    {
      "Battery Status",
      icon = "symbol:battery.75",
      needs = { "kit:system", "hw:battery" },
      run = info("system", "battery", function(b)
        if not b then return "No battery" end
        return string.format(
          "%d%%%s%s",
          b.percent,
          b.charging and " · charging" or "",
          b.minutes and string.format(" · %d:%02d left", b.minutes // 60, b.minutes % 60) or ""
        )
      end),
    },
    {
      "Copy Local IP Address",
      icon = "symbol:network",
      needs = "kit:system",
      keywords = { "my ip", "ipv4", "lan" },
      action = "Copy",
      run = function()
        local network = K.run("system", "network")
        if not network.ip or network.ip == "" then zwei.fail("No local IPv4 address on the default connection") end
        zwei.clip.copy(network.ip, { toast = "Copied " .. network.ip })
      end,
    },
    {
      "Network Info",
      icon = "symbol:network",
      needs = "kit:system",
      keywords = { "ip", "wifi" },
      run = info(
        "system",
        "network",
        function(n)
          return zwei.str.join(" · ", n.ssid or n.interface or "offline", n.ip, n.gateway and ("via " .. n.gateway))
        end
      ),
    },

    C(
      "python",
      "serve",
      { title = "Serve Folder Locally", ask = { "port" }, keywords = { "localhost", "web", "http" } }
    ),
    C("python", "servers", { title = "Local Python Servers", keywords = { "localhost", "stop", "http" } }),
    C("docker", "containers", { title = "Docker Containers" }),
    C("docker", "images", { title = "Docker Images" }),
    C("gh", "prs", { title = "GitHub Pull Requests" }),
    C("gh", "reviews", { title = "GitHub Review Requests" }),
    C("gh", "issues", { title = "GitHub Issues" }),
    C("gh", "notifications", { title = "GitHub Notifications" }),
    C("tailscale", "peers", { title = "Tailscale Peers", keywords = { "vpn" } }),
    {
      "Tailscale Status",
      icon = "symbol:network",
      needs = "kit:tailscale",
      keywords = { "vpn" },
      run = info(
        "tailscale",
        "status",
        function(s)
          return zwei.str.join(" · ", s.state, s.tailnet, s.self and s.self.ip, s.exit and ("exit " .. s.exit))
        end
      ),
    },
    C("brew", "outdated", { title = "Homebrew Outdated", keywords = { "upgrade", "update" } }),
    C("brew", "search", { title = "Homebrew Search" }),
    C("brew", "services", { title = "Homebrew Services" }),
    C("git", "repos", { title = "Git Repositories" }),
    C("git", "changes", { title = "Git Changes", keywords = { "git status", "staged", "working tree" } }),
    C("docker", "up", { title = "Start Docker Compose Project", keywords = { "services", "containers" } }),
  },
}
