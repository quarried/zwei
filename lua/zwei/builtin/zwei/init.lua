local N <const> = _zwei_native
local search <const> = require "zwei.builtin.zwei.search"

local INTERVAL <const> = 6 * 3600

local checking, installing, feed_error

local function updates() return zwei.store("zwei.updates") end

local function update_state()
  if checking then return "Checking…" end
  if installing then return "Installing " .. installing end
  if zwei.headless then return end
  local seen = updates()
  if seen.error then return "Update failed" end
  if seen.latest and seen.latest ~= zwei.version then return seen.latest .. " available" end
  return zwei.version
end

local function failure(why)
  local msg = zwei.str.trim(tostring(why))
  updates().error = msg
  zwei.toast(zwei.str.truncate(msg, 160), { kind = "warn" })
  zwei.notify { title = "Zwei could not update", body = msg }
end

local function report()
  local note = zwei.paths.data .. "/update-error"
  if not zwei.fs.exists(note) then return false end
  local meta = zwei.fs.stat(note)
  if not meta or not meta.file or meta.link then return false end
  local why = zwei.fs.read(note, { max = 8192 })
  if not why then return false end
  failure(why)
  os.remove(note)
  return true
end

local check

local function update_details()
  local seen = updates()
  local rows = {}
  local issue, notes = seen.error or seen.blocked, seen.notes
  if issue then
    rows[#rows + 1] = {
      title = seen.error and "Last Update Error" or "Update Unavailable",
      icon = "symbol:exclamationmark.triangle",
      subtitle = issue,
      preview = { text = issue },
      action = "Copy",
      run = function() zwei.clip.set(issue) end,
    }
  end
  if notes and seen.release then
    rows[#rows + 1] = {
      title = "Zwei " .. seen.release .. " Release Notes",
      icon = "symbol:doc.text",
      preview = { text = notes },
      action = "Copy",
      run = function() zwei.clip.set(notes) end,
    }
  end
  rows[#rows + 1] = {
    title = "Check for Updates",
    subtitle = "Installed · " .. zwei.version,
    icon = "symbol:arrow.clockwise",
    keep_open = true,
    run = function() check(true) end,
  }
  zwei.push { title = "Zwei Updates", items = rows }
end

check = function(manual, install)
  if checking or installing then
    if manual then zwei.toast(update_state()) end
    return
  end
  local seen = updates()
  local elapsed = os.time() - (tonumber(seen.checked) or 0)
  if not manual and elapsed >= 0 and elapsed < INTERVAL - 600 then return end
  if feed_error then return failure(feed_error) end
  local bin = zwei.sys.cli()
  if not bin then return failure("Updates need the zwei command") end
  local feed = zwei.opt.updates.feed
  local view = manual and not install and N.view_id()
  checking = true
  local _ <close> = setmetatable({}, { __close = function() checking = false end })
  if manual then zwei.toast("Checking for updates…") end
  local ok, info, err = pcall(zwei.proc.json, { bin, "update", "--check", "--json" }, { timeout = 45 })
  checking = false
  if feed ~= zwei.opt.updates.feed then return zwei.toast("Update feed changed. Check again.") end
  if not ok or type(info) ~= "table" or type(info.available) ~= "boolean" or type(info.latest) ~= "string" then
    local why = not ok and info or err or "Invalid response"
    if manual then return failure("Could not check for updates. " .. tostring(why)) end
    seen.error = tostring(why)
    return
  end
  seen.checked, seen.error, seen.release, seen.blocked = os.time(), nil, info.latest, nil
  seen.notes = type(info.notes) == "string" and info.notes ~= "" and zwei.str.truncate(info.notes, 16000) or nil
  seen.latest = info.available and info.latest or nil
  if not info.available then
    seen.notified = nil
    if manual then zwei.toast("Zwei " .. zwei.version .. " is up to date") end
    return
  end
  local why = type(info.unavailable) == "string" and info.unavailable ~= "" and info.unavailable
  if info.brew == true then why = "Run brew upgrade --cask zwei to update." end
  seen.blocked = why or nil
  local built = type(info.source_url) == "string" and info.source_url ~= ""
  local function update()
    if checking or installing then return zwei.toast(update_state()) end
    if seen.latest ~= info.latest or seen.blocked or feed ~= zwei.opt.updates.feed then
      return zwei.toast("Check for updates again.")
    end
    installing = info.latest
    local started, reason = pcall(zwei.proc.spawn, { bin, "update", "--report", "--expect", info.latest }, {
      detach = true,
      on_exit = function(code)
        installing = nil
        if code ~= 0 and not report() then failure("Run zwei update in Terminal to see why.") end
      end,
    })
    if not started then
      installing = nil
      return failure(reason)
    end
    zwei.toast("Updating Zwei to " .. info.latest .. (built and " · Building takes a few minutes" or ""))
  end
  if not why and (install or not manual and zwei.opt.updates.check and zwei.opt.updates.auto) then return update() end
  local title = "Zwei " .. info.latest .. " is available"
  if manual then
    if why then return zwei.toast(why, { kind = "warn" }) end
    if view ~= N.view_id() or not zwei.visible() then return zwei.toast(title .. " · Run Update Zwei") end
    zwei.push {
      title = title,
      items = {
        {
          title = "Install Zwei " .. info.latest,
          subtitle = built and "Build from source and restart" or "Download and restart",
          icon = "symbol:arrow.down.circle",
          preview = seen.notes and { text = seen.notes },
          action = "Install",
          run = update,
        },
        { title = "Update Details", icon = "symbol:doc.text", run = update_details },
      },
    }
  elseif seen.notified ~= info.latest then
    zwei.toast(why or (title .. " · Run Update Zwei"))
    if zwei.opt.notify.enabled then
      local notice = { title = title, body = why or "Click to update" }
      if not why then notice.click = update end
      zwei.notify(notice)
    end
    seen.notified = info.latest
  end
end

local function packages()
  local out = {}
  for _, p in ipairs(require("zwei.pkg").list()) do
    if p.name ~= "user" and p.name ~= "zwei" then
      local name = p.install_name or p.name
      local state = p.load_error and p.reason or (not p.enabled and "Off" or p.reason)
      out[#out + 1] = {
        title = p.title,
        subtitle = state or p.summary,
        icon = p.icon,
        id = "pkg." .. name,
        badge = p.plugin and "Installed" or nil,
        mark = p.enabled and not p.reason and "on" or nil,
        action = p.enabled and "Disable" or "Enable",
        keep_open = true,
        run = function() zwei.call(p.enabled and "packages.disable" or "packages.enable", { name = name }) end,
        actions = {
          {
            "Settings",
            key = "cmd+,",
            icon = "symbol:gearshape",
            disabled = p.load_error and p.reason,
            keep_open = true,
            run = function() zwei.settings.open(p.name) end,
          },
          {
            "Uninstall",
            icon = "symbol:trash",
            disabled = not p.plugin and "Builtin package",
            run = function()
              if zwei.confirm("Uninstall " .. p.title .. "?", { ok = "Uninstall", danger = true }) then
                zwei.pkg.remove(name)
              end
            end,
          },
        },
      }
    end
  end
  return out
end

local function compile(text) return load("return " .. text, "=console", "t") or load(text, "=console", "t") end

local function shown(ok, v)
  local s = ok and zwei.inspect(v, 3) or tostring(v)
  return s, zwei.str.truncate((s:gsub("%s+", " ")), 160)
end

local function keyword(text)
  local word, rest = text:match("^(%S+)%s+(.-)%s*$")
  local to = word and rest ~= "" and zwei.opt.launcher.keywords[word:lower()]
  if type(to) ~= "string" or to == "" then return {} end
  local tight = utf8.len(to) == 1 and not to:find("^%w$")
  local q = tight and (to .. rest) or (to:gsub("%s+$", "") .. " " .. rest)
  local title = require("zwei.pkg").prefix_title(to)
  return {
    {
      title = title and ("Search " .. title .. " for “" .. rest .. "”") or ("Search “" .. q .. "”"),
      subtitle = q,
      icon = "symbol:magnifyingglass",
      id = "keyword:" .. q,
      action = "Search",
      run = function()
        zwei.query(q)
        return false
      end,
    },
  }
end

local function console(text)
  if text == "" then return {} end
  if not compile(text) then
    return { { title = "Incomplete expression", icon = "symbol:ellipsis", subtitle = text } }
  end
  local ok, v = N.console_preview(text)
  local preview = ok and select(2, shown(ok, v)) or nil
  return {
    {
      title = preview or ("Run “" .. zwei.str.truncate(text, 120) .. "”"),
      subtitle = preview and (type(v) .. " · Return runs it") or "Return runs it",
      icon = "symbol:chevron.left.forwardslash.chevron.right",
      action = "Run",
      keep_open = true,
      run = function()
        local rok, rv = pcall(compile(text))
        local full, line = shown(rok, rv)
        zwei.push {
          title = "Lua",
          items = {
            {
              title = line,
              subtitle = rok and type(rv) or "error",
              text = full,
              icon = rok and "symbol:checkmark.circle" or "symbol:exclamationmark.triangle",
              preview = { text = full, mono = true },
              action = "Copy",
              run = function() zwei.clip.set(full) end,
            },
          },
        }
        return false
      end,
    },
  }
end

local Problems = { title = "Problems", icon = "symbol:exclamationmark.triangle", size = { w = 660 } }

local function current_problems(load)
  local list = zwei.dev.problems()
  for _, collision in ipairs(N.alias_conflicts(load)) do
    list[#list + 1] = "Alias conflict: “"
      .. collision.alias
      .. "” belongs to "
      .. table.concat(collision.owners, ", ")
  end
  return list
end

function Problems:ui()
  local ui = zwei.ui
  local list = current_problems()
  local body = { gap = 8 }
  if #list == 0 then
    return ui.row {
      align = "center",
      gap = 12,
      pad = 6,
      ui.icon { "symbol:checkmark.seal", size = 26, color = "green" },
      ui.col {
        gap = 3,
        ui.text { "No Problems", style = "headline" },
        ui.text { "Your config, packages and workflows loaded cleanly.", color = "dim" },
      },
    }
  end
  for _, e in ipairs(list) do
    local origin, msg = e:match("^([^:]+): (.*)$")
    msg = msg or e
    local head, rest = msg:match("^([^\n]*)\n?(.*)$")
    local file, line = (" " .. msg):match('[%s@"](/[^\n]-%.lua):(%d+):')
    if not file then
      file, line = msg:match("([^%s:]+%.lua):(%d+):")
    end
    body[#body + 1] = ui.card {
      gap = 6,
      pad = 12,
      align = "fill",
      ui.row {
        gap = 10,
        align = "center",
        ui.icon { "symbol:exclamationmark.triangle.fill", size = 18, color = "orange" },
        ui.text { origin or "Error", style = "headline" },
        ui.spacer { grow = true },
        ui.button { "Copy", icon = "symbol:doc.on.doc", style = "plain", on = function() zwei.clip.set(e) end },
        file and ui.button {
          "Open",
          icon = "symbol:arrow.up.forward.square",
          style = "plain",
          on = function() zwei.edit(file, tonumber(line)) end,
        } or nil,
      },
      ui.text { head, lines = 0, selectable = true },
      rest ~= "" and ui.text { rest, style = "mono", color = "dim", lines = 0, selectable = true } or nil,
    }
  end
  return ui.scroll(body)
end

return {
  name = "zwei",
  title = "Zwei",
  icon = "symbol:command.square",
  order = 0,
  sources = {
    {
      name = "search.saved",
      _targets = "search:",
      title = "Saved Searches",
      icon = "symbol:bookmark",
      items = search.saved_items,
    },
    {
      name = "search.history",
      title = "Recent Searches",
      root = false,
      frecency = false,
      items = search.history_items,
    },
    { name = "files.pinned", title = "Favorite Files", icon = "symbol:star", items = search.pinned, ttl = 30 },
    { name = "console", title = "Lua", prefix = "=", root = true, query = console, frecency = false },
    {
      name = "keyword",
      title = "Keywords",
      icon = "symbol:magnifyingglass",
      root = true,
      min_query = 3,
      query = keyword,
      weight = 0.6,
      frecency = false,
    },
  },
  hotkeys = {
    { "selection", "", key = "zwei.hotkey.selection", title = "Selection Actions", run = zwei.drag.selection },
  },
  commands = {
    {
      "Recent Searches",
      icon = "symbol:clock.arrow.circlepath",
      keywords = { "history", "queries", "recall" },
      run = search.history,
    },
    { "Saved Searches", icon = "symbol:bookmark", keywords = { "bookmarks", "queries" }, run = search.saved },
    {
      "Selection Actions",
      icon = "symbol:wand.and.stars",
      keywords = { "universal", "selected text", "selected files" },
      needs = "host",
      keep_open = true,
      run = zwei.drag.selection,
    },
    {
      "Clipboard Actions",
      icon = "symbol:wand.and.stars",
      keywords = { "universal", "pasteboard" },
      needs = "host",
      keep_open = true,
      run = function()
        local change = zwei.clip.count()
        if zwei.clip.protected() then zwei.fail("The clipboard contains protected content") end
        local text, files, url = zwei.clip.get(), zwei.clip.files(), zwei.clip.get("url")
        local image
        if (not text or text == "") and (not files or #files == 0) and not url then
          image = zwei.clip.image()
          if not image then
            zwei.toast("The clipboard is empty")
            return
          end
        end
        if change ~= zwei.clip.count() then zwei.fail("The clipboard changed. Try again.") end
        zwei.drag.open { text = text, files = files, url = url, image = image }
      end,
    },
    {
      "Settings",
      icon = "symbol:gearshape",
      keywords = { "preferences", "config" },
      keep_open = true,
      run = function() zwei.settings.open() end,
    },
    {
      "Permissions",
      icon = "symbol:hand.raised",
      keywords = { "privacy", "accessibility", "screen recording", "onboarding" },
      needs = "host",
      keep_open = true,
      run = function() N.host("permissions.open", {}) end,
    },
    {
      "Hotkeys",
      icon = "symbol:keyboard",
      keywords = { "show hotkeys", "keyboard shortcuts", "bindings" },
      keep_open = true,
      run = function() zwei.settings.open("search", "launcher.shortcuts") end,
    },
    {
      "Aliases",
      icon = "symbol:tag",
      keywords = { "abbreviations", "keywords" },
      keep_open = true,
      run = function() zwei.settings.open("search", "launcher.aliases") end,
    },
    {
      "Favorites",
      icon = "symbol:star",
      keywords = { "favourites", "pins", "reorder" },
      keep_open = true,
      run = function() zwei.settings.open("search", "launcher.favorites") end,
    },
    {
      "Edit Config",
      icon = "symbol:doc.text",
      keywords = { "init.lua", "config", "lua" },
      run = function() zwei.edit(zwei.paths.init) end,
    },
    {
      "Reset Learned Ranking",
      icon = "symbol:arrow.counterclockwise",
      keywords = { "clear search history", "usage", "suggestions", "frecency" },
      keep_open = true,
      run = function()
        if not zwei.confirm("Clear learned ranking and recent usage?", { ok = "Reset Ranking", danger = true }) then
          return
        end
        N.frecency_reset()
        zwei.toast("Learned ranking cleared")
      end,
    },
    {
      "Reload Config",
      icon = "symbol:arrow.clockwise",
      keywords = { "refresh", "restart" },
      run = function() zwei.reload() end,
    },
    {
      "Packages",
      icon = "symbol:shippingbox",
      keywords = { "plugins", "extensions" },
      run = function()
        zwei.push {
          title = "Packages",
          placeholder = "Search packages",
          items = packages,
          empty = { icon = "shippingbox", title = "No Packages" },
        }
      end,
    },
    {
      "Install Package",
      icon = "symbol:arrow.down.circle",
      keywords = { "plugin", "add" },
      run = function()
        local src = zwei.ask("Package", { placeholder = "user/repo, git URL or folder" })
        if src and src ~= "" then
          zwei.toast("Installing " .. src)
          zwei.pkg.install(src)
        end
      end,
    },
    {
      "Themes",
      icon = "symbol:paintpalette",
      keywords = { "appearance", "look" },
      run = function() require("zwei.builtin.zwei.appearance").choose("appearance.theme") end,
    },
    {
      "Customize Launcher",
      icon = "symbol:slider.horizontal.3",
      keywords = { "appearance", "personalize", "layout", "font", "density", "size", "style", "colors", "preview" },
      run = function() require("zwei.builtin.zwei.appearance").show() end,
    },
    {
      "Problems",
      icon = "symbol:exclamationmark.triangle",
      keywords = { "errors", "log" },
      state = function()
        local n = #current_problems(false)
        return n > 0 and (n .. " problem" .. (n == 1 and "" or "s")) or nil
      end,
      run = function() zwei.push(Problems) end,
    },
    { "Open Log", icon = "symbol:list.bullet.rectangle", run = function() zwei.edit(zwei.paths.log) end },
    {
      "Check for Updates",
      icon = "symbol:arrow.down.circle",
      keywords = { "upgrade", "version" },
      state = update_state,
      keep_open = true,
      run = function() check(true) end,
      actions = { { "Update Details", icon = "symbol:doc.text", run = update_details } },
    },
    {
      "Update Details",
      icon = "symbol:doc.text",
      keywords = { "release notes", "changelog", "update error" },
      state = update_state,
      run = update_details,
    },
    {
      "Update Zwei",
      icon = "symbol:arrow.triangle.2.circlepath",
      keywords = { "upgrade" },
      state = update_state,
      run = function() check(true, true) end,
    },
    {
      "Menu Bar Items",
      icon = "symbol:menubar.rectangle",
      keywords = { "status", "show", "hide", "battery", "cpu" },
      needs = "host",
      view = function()
        return {
          title = "Menu Bar Items",
          placeholder = "Search status items",
          items = function()
            local out = {}
            for _, b in ipairs(zwei.bar.list()) do
              if b.key then
                local on = zwei.option.get(b.key) ~= false
                out[#out + 1] = {
                  title = b.name,
                  icon = "symbol:menubar.rectangle",
                  mark = on and "on" or nil,
                  action = on and "Hide" or "Show",
                  keep_open = true,
                  run = function()
                    zwei.option.set(b.key, not on)
                    zwei.refresh()
                    return false
                  end,
                }
              end
            end
            return out
          end,
        }
      end,
    },
    { "Quit Zwei", icon = "symbol:power", run = function() N.host("app.terminate", {}) end },
  },
  options = {
    { "check", true, key = "updates.check", title = "Check for Updates Automatically", group = "Updates" },
    { "auto", false, key = "updates.auto", title = "Install Updates Automatically", group = "Updates" },
    { "feed", "", key = "updates.feed", title = "Update Feed", group = "Source" },
  },
  setup = function()
    search.setup()
    if zwei.headless then return end
    local file = zwei.paths.data .. "/update-url"
    local function sync()
      local url = zwei.str.trim(zwei.opt.updates.feed or "")
      local meta = zwei.fs.exists(file) and zwei.fs.stat(file)
      feed_error = nil
      if meta and (meta.link or not meta.file) then
        feed_error = "Move the invalid update-url file aside."
        return
      end
      if url ~= "" then
        if #url > 8191 or not url:match("^https://%S+$") then
          feed_error = "Use an HTTPS update feed."
          return
        end
        if zwei.fs.read(file) ~= url .. "\n" then
          local ok, err = zwei.fs.write(file, url .. "\n")
          if not ok then feed_error = err end
        end
      elseif zwei.fs.exists(file) then
        local ok, err = os.remove(file)
        if not ok then feed_error = err end
      end
    end
    sync()
    zwei.option.watch("updates.feed", sync)
    local seen = updates()
    if seen.latest == zwei.version then
      seen.latest, seen.error, seen.blocked = nil, nil, nil
    end
    report()
    local function auto()
      if zwei.opt.updates.check then check(false) end
    end
    zwei.timer.every(INTERVAL, auto)
    zwei.timer.after(30, auto)
  end,
}
