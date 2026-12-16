local M = {}
local win <const> = zwei.win
local icon <const> = "symbol:macwindow.on.rectangle"
local history = {}
local busy

local function layouts() return zwei.store("windows.layouts") end
local function windows() return win.list { layout = true } end

local function lock()
  if busy then zwei.fail("A window change is already running") end
  busy = true
  return setmetatable({}, { __close = function() busy = nil end })
end

local function same_window(a, b)
  return a.id and a.pid and a._started and a.id == b.id and a.pid == b.pid and a._started == b._started
end

local function app_key(w)
  if w.app_id and w.app_id ~= "" then return "id:" .. w.app_id end
  if w.path and w.path ~= "" then return "path:" .. w.path end
end

local function frame(f) return f and f.w > 0 and f.h > 0 end

local function alike(a, b) return a and b and a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h end

local function display(f, screens)
  local best, area = nil, 0
  for _, s in ipairs(screens) do
    local v = s.frame
    local x = math.min(f.x + f.w, v.x + v.w) - math.max(f.x, v.x)
    local y = math.min(f.y + f.h, v.y + v.h) - math.max(f.y, v.y)
    if x > 0 and y > 0 and x * y > area then
      best, area = s, x * y
    end
  end
  return best
end

local function usable(w)
  return w.id and not w.minimized and w.fullscreen ~= true and w.onscreen ~= false and frame(w.frame) and app_key(w)
end

local function snapshot()
  local screens = zwei.screen.list()
  local rows = {}
  for _, w in ipairs(windows()) do
    local f = w.frame
    local s = usable(w) and display(f, screens)
    if s and frame(s.visible) then
      local v = s.visible
      rows[#rows + 1] = {
        app = w.app,
        key = app_key(w),
        path = w.path,
        title = w.title,
        id = w.id,
        pid = w.pid,
        _started = w._started,
        display = { id = s.id, name = s.name, frame = s.frame },
        frame = { x = (f.x - v.x) / v.w, y = (f.y - v.y) / v.h, w = f.w / v.w, h = f.h / v.h },
      }
    end
  end
  if #rows == 0 then zwei.fail("Open a visible window before saving a layout") end
  return rows
end

local function unique(list, test)
  local found
  for _, e in ipairs(list) do
    if test(e) then
      if found then return nil end
      found = e
    end
  end
  return found
end

local function target(row, screens, missing)
  local old = row.display
  local screen = old.id and unique(screens, function(s) return old.id == s.id end)
  if not old.id then
    screen = unique(screens, function(s) return old.name == s.name and alike(old.frame, s.frame) end)
      or unique(screens, function(s) return old.name == s.name end)
  end
  if not screen and missing == "primary" then screen = screens[1] end
  if not screen or not frame(screen.visible) then return nil end
  local v, f = screen.visible, row.frame
  local w, h = math.min(v.w, math.max(1, v.w * f.w)), math.min(v.h, math.max(1, v.h * f.h))
  local x = math.max(0, math.min(v.w - w, v.w * f.x))
  local y = math.max(0, math.min(v.h - h, v.h * f.y))
  return { v.x + x, v.y + y, w, h }, screen.name
end

local function plan(rows, windows, screens, opts, choices)
  local out, used, groups, saved = {}, {}, {}, {}
  for _, w in ipairs(windows) do
    local key = app_key(w)
    if key then
      local g = groups[key] or { all = {}, eligible = {} }
      groups[key] = g
      g.all[#g.all + 1] = w
      if usable(w) then g.eligible[#g.eligible + 1] = w end
    end
  end
  for i, row in ipairs(rows) do
    saved[row.key] = saved[row.key] or {}
    table.insert(saved[row.key], row)
    local dest, name = target(row, screens, opts.missing_display)
    local g = groups[row.key]
    out[#out + 1] = { row = row, frame = dest, display = name, candidates = g and g.eligible or {} }
    if dest and g then
      local e = out[#out]
      local selected = row
      if choices then selected = choices[i] end
      if selected then
        e.original = unique(g.all, function(w) return same_window(selected, w) end)
        if e.original and usable(e.original) and not used[e.original] then
          e.window, used[e.original] = e.original, true
        end
      end
    end
  end
  if choices then return out, used end
  for _, e in ipairs(out) do
    local row = e.row
    if e.frame and not e.original and #e.candidates > 0 then
      local all = groups[row.key].all
      local w
      if row.title and row.title ~= "" and unique(saved[row.key], function(r) return r.title == row.title end) then
        w = unique(all, function(c) return c.title == row.title end)
      end
      if not w and opts.match_single and #saved[row.key] == 1 and #all == 1 then w = all[1] end
      if w and usable(w) and not used[w] then
        e.window, used[w] = w, true
      end
    end
  end
  return out, used
end

local function remember(changes)
  if #changes == 0 or zwei.opt.windows.saved.undo == false then return end
  history[#history + 1] = changes
  if #history > 10 then table.remove(history, 1) end
end

local function move(w, position, changes, gap)
  local track = w._started and zwei.opt.windows.saved.undo ~= false
  local ok, before = w:move(position, { animate = gap ~= nil and zwei.opt.windows.animate, gap = gap, _track = track })
  if before then changes[#changes + 1] = { window = w, frame = before } end
  return ok
end

local function single(w, position, gap)
  local changes = {}
  local ok = move(w, position, changes, gap)
  remember(changes)
  if not ok then zwei.fail("Couldn’t move this window") end
end

local function cycle(w, side, gap)
  if not zwei.opt.windows.cycle or side ~= "left" and side ~= "right" or not frame(w.frame) then return side end
  local screen = display(w.frame, zwei.screen.list())
  if not screen then return side end
  local v, f = screen.visible, w.frame
  local function near(a, b) return math.abs(a - b) <= 1 end
  local edge = side == "left" and near(f.x, v.x + gap / 2) or side == "right" and near(f.x + f.w, v.x + v.w - gap / 2)
  if edge and near(f.y, v.y + gap / 2) and near(f.h, v.h - gap) then
    if near(f.w, v.w / 2 - gap) then return side .. "-two-thirds" end
    if near(f.w, 2 * v.w / 3 - gap) then return side .. "-third" end
  end
  return side
end

function M.move(position)
  local _ <close> = lock()
  if not zwei.has("perm:accessibility") then zwei.fail("Allow Accessibility access to move windows") end
  local w = win.front()
  if not w then zwei.fail("Focus a window to move it") end
  local gap = zwei.opt.windows.gap or 0
  single(w, cycle(w, position, gap), gap)
end

local function window_icon(w) return w.path and ("app:" .. w.path) or "symbol:macwindow" end

function M.resize(selected)
  if not selected then zwei.hide() end
  local w = selected or win.front()
  if not w or not usable(w) or not w._started then zwei.fail("Choose a visible window to resize") end
  local size = zwei.form({
    { "Width (pt)", w.frame.w, key = "w", type = "number" },
    { "Height (pt)", w.frame.h, key = "h", type = "number" },
  }, { title = "Resize Window", prompt = w.app, icon = window_icon(w), ok = "Resize" })
  if not size then return end
  local _ <close> = lock()
  local open = win.list { pid = w.pid, layout = true }
  local current = unique(open, function(c) return same_window(w, c) end)
  local screen = current and usable(current) and display(current.frame, zwei.screen.list())
  if not screen or not frame(screen.visible) then zwei.fail("This window is no longer available") end
  local v, f = screen.visible, current.frame
  if not (size.w >= 1 and size.h >= 1 and size.w <= v.w and size.h <= v.h) then
    zwei.fail(("Enter a size from 1 × 1 to %g × %g points"):format(v.w, v.h))
  end
  local x = math.max(v.x, math.min(f.x, v.x + v.w - size.w))
  local y = math.max(v.y, math.min(f.y, v.y + v.h - size.h))
  zwei.hide()
  single(current, { x, y, size.w, size.h }, 0)
end

function M.undo()
  local _ <close> = lock()
  local changes = history[#history]
  if not changes then zwei.fail("No recent window move to undo") end
  local open, screens, failed = windows(), zwei.screen.list(), {}
  local count = 0
  for _, e in ipairs(changes) do
    local w = unique(open, function(w) return same_window(e.window, w) end)
    if w then
      local x, y, a, b = table.unpack(e.frame)
      if usable(w) and display({ x = x, y = y, w = a, h = b }, screens) and w:move(e.frame) then
        count = count + 1
      else
        failed[#failed + 1] = e
      end
    end
  end
  history[#history] = #failed > 0 and failed or nil
  if count == 0 then zwei.fail(#failed > 0 and "Couldn’t undo this move" or "These windows are closed") end
  local msg = "Restored " .. zwei.str.plural(count, "window")
  if count < #changes then msg = msg .. " · " .. (#changes - count) .. " skipped or failed" end
  zwei.toast(msg)
end

local function restore(rows, choices)
  local _ <close> = lock()
  local pending = plan(rows, windows(), zwei.screen.list(), zwei.opt.windows.saved, choices)
  local changes, moved, skipped, failed = {}, 0, 0, 0
  for _, e in ipairs(pending) do
    local w = e.window
    if not e.frame or not w then
      skipped = skipped + 1
    elseif alike(w.frame, { x = e.frame[1], y = e.frame[2], w = e.frame[3], h = e.frame[4] }) then
      moved = moved + 1
    else
      if move(w, e.frame, changes) then
        moved = moved + 1
      else
        failed = failed + 1
      end
    end
  end
  remember(changes)
  local msg = "Restored " .. zwei.str.plural(moved, "window")
  if skipped > 0 then msg = msg .. " · " .. skipped .. " skipped" end
  if failed > 0 then msg = msg .. " · " .. failed .. " failed" end
  zwei.toast(msg, { kind = moved == 0 and "error" or nil })
end

local function label(w) return w.title and w.title ~= "" and w.title or w.app end

local function geometry(w)
  local f = w.frame
  return ("%d × %d at %d, %d"):format(math.floor(f.w), math.floor(f.h), math.floor(f.x), math.floor(f.y))
end

local function review(name, rows)
  local pending, used = plan(rows, windows(), zwei.screen.list(), zwei.opt.windows.saved)
  local choices = {}
  for i, e in ipairs(pending) do
    choices[i] = e.window
  end
  local function items()
    local out = {
      {
        title = "Restore Layout",
        icon = icon,
        run = function()
          zwei.hide()
          restore(rows, choices)
        end,
      },
    }
    for i, e in ipairs(pending) do
      local w = choices[i]
      local subtitle = e.row.app .. " · " .. (e.display or "Display unavailable")
      local entry = { title = label(e.row), subtitle = subtitle, icon = window_icon(e.row), keep_open = true }
      if w then
        entry.badge = e.window == w and "Ready" or "Selected"
        entry.subtitle = subtitle .. " · " .. label(w) .. " · " .. geometry(w)
      elseif choices[i] == false then
        entry.badge = "Skipped"
      elseif #e.candidates == 0 then
        entry.badge = "Window unavailable"
      end
      if e.frame and #e.candidates > 0 then
        entry.run = function()
          local candidates = { { title = "Skip Window", icon = "symbol:minus" } }
          for _, c in ipairs(e.candidates) do
            if not used[c] or choices[i] == c then
              candidates[#candidates + 1] =
                { title = label(c), subtitle = geometry(c), icon = window_icon(c), window = c }
            end
          end
          local picked = zwei.pick(candidates, { title = label(e.row), placeholder = "Choose an open window" })
          if picked then
            if choices[i] then used[choices[i]] = nil end
            if picked.window then used[picked.window] = true end
            choices[i] = picked.window or false
            zwei.refresh()
          end
        end
        entry.action = "Choose Window"
      end
      out[#out + 1] = entry
    end
    return out
  end
  zwei.push { title = name, placeholder = "Find windows", icon = icon, items = items }
end

local function ask_name(prompt, opts)
  local name = zwei.ask(prompt, opts)
  if name == nil then return nil end
  name = name:match("^%s*(.-)%s*$")
  if name == "" or #name > 160 or name:find("%c") then zwei.fail("Enter a short layout name") end
  return name
end

function M.save()
  local name = ask_name("Layout name", { title = "Save Window Layout", ok = "Save", icon = icon })
  if not name then return end
  local st = layouts()
  local old = st[name]
  if old and not zwei.confirm("Replace “" .. name .. "”?", { ok = "Replace", default = "cancel" }) then return end
  local _ <close> = lock()
  if st[name] ~= old then zwei.fail("This layout changed. Try again") end
  st[name] = snapshot()
  zwei.toast("Saved “" .. name .. "”")
  zwei.refresh()
end

function M.open()
  local function items()
    local st, out = layouts(), {}
    for name, rows in pairs(st) do
      out[#out + 1] = {
        id = "windows.layout." .. name,
        title = name,
        subtitle = zwei.str.plural(#rows, "window"),
        icon = icon,
        action = "Restore",
        run = function()
          zwei.hide()
          restore(rows)
        end,
        drill_title = "Review",
        drill = function() review(name, rows) end,
        actions = {
          { "Review Windows", icon = "symbol:list.bullet", keep_open = true, run = function() review(name, rows) end },
          {
            "Update from Open Windows",
            icon = "symbol:arrow.clockwise",
            keep_open = true,
            run = function()
              if not zwei.confirm("Update “" .. name .. "”?", { ok = "Update", default = "cancel" }) then return end
              local _ <close> = lock()
              if st[name] ~= rows then zwei.fail("This layout changed. Try again") end
              st[name] = snapshot()
              zwei.toast("Updated “" .. name .. "”")
              zwei.refresh()
            end,
          },
          {
            "Rename",
            icon = "symbol:pencil",
            keep_open = true,
            run = function()
              local to = ask_name("New name", { default = name, ok = "Rename" })
              if not to or to == name then return end
              if st[name] ~= rows then zwei.fail("This layout changed. Try again") end
              if st[to] then zwei.fail("A layout with this name already exists") end
              st[to], st[name] = rows, nil
              zwei.refresh()
            end,
          },
          {
            "Delete",
            icon = "symbol:trash",
            keep_open = true,
            run = function()
              if zwei.confirm("Delete “" .. name .. "”?", { ok = "Delete", danger = true, default = "cancel" }) then
                if st[name] ~= rows then zwei.fail("This layout changed. Try again") end
                st[name] = nil
                zwei.refresh()
              end
            end,
          },
        },
      }
    end
    table.sort(out, function(a, b)
      local x, y = a.title:lower(), b.title:lower()
      if x == y then return a.title < b.title end
      return x < y
    end)
    table.insert(out, 1, { title = "Save Window Layout", icon = "symbol:plus", keep_open = true, run = M.save })
    return out
  end
  zwei.push { title = "Window Layouts", placeholder = "Find a layout", icon = icon, items = items }
end

return M
