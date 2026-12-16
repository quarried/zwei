local F <const> = zwei.files
local path <const> = zwei.path
local WORKER <const> = "zwei.builtin.files.scan"
local Scan <const> = require(WORKER)
local history <const> = require "zwei.builtin.files.history"

local M = { sort = "name" }
local stack = {}
local menu
local rows <const> = setmetatable({}, { __mode = "k" })

local function mark_buffer()
  local members = {}
  for _, p in ipairs(F.buffer()) do
    members[p] = true
  end
  for row in pairs(rows) do
    row.badge = members[row.file] and "In Buffer" or nil
  end
  zwei.refresh("files:commands")
end

local short <const> = path.short

local current, generation = nil, 0

function M.invalidate(paths)
  if not current then return end
  for _, p in ipairs(paths) do
    if p == current or path.dir(p) == current then
      generation = generation + 1
      return
    end
  end
end

function M.list(dir, hidden, text, limit, offset, full, sort)
  if hidden == nil then hidden = zwei.opt.files.browse_hidden or text:sub(1, 1) == "." end
  current = dir
  local request = {
    dir = dir,
    hidden = hidden,
    text = text,
    sort = text == "" and (sort or M.sort) or "name",
    folders_first = zwei.opt.files.folders_first,
    limit = limit,
    offset = offset,
    full = full,
  }
  for _ = 1, 2 do
    request.token = generation
    local r, err = zwei.worker(WORKER, request)
    if not r then return {}, err end
    if r.error ~= "changed" and request.token == generation then return r.entries, r.error, r.offset, r.more end
  end
  return {}, "The folder changed. Try again."
end

local function store() return zwei.store("files") end

local function favorite(dir)
  local saved
  for _, d in ipairs(zwei.opt.files.locations) do
    if Scan.absolute(d) == dir then
      saved = d
      break
    end
  end
  return {
    saved and "Remove from Favorite Folders" or "Add to Favorite Folders",
    icon = saved and "symbol:star.slash" or "symbol:star",
    run = function()
      zwei.option.toggle("files.locations", saved or short(dir), not saved)
      zwei.refresh()
      return false
    end,
  }
end

local function crumbs(dir)
  local parts = {}
  for part in short(dir):gmatch("[^/]+") do
    parts[#parts + 1] = part
  end
  if dir == "/" then return "Macintosh HD" end
  if #parts > 3 then parts = { "…", parts[#parts - 1], parts[#parts] } end
  local s = table.concat(parts, " › ")
  return short(dir):sub(1, 1) == "/" and ("/ › " .. s) or s
end

function M.search(text, dir)
  if dir then text = short(dir):gsub("/+$", "") .. "/" end
  zwei.push {
    title = dir and crumbs(dir) or "Files",
    icon = dir and "folder:" .. dir or "symbol:doc",
    placeholder = "Search by name, ext:pdf or kind:folder",
    text = text,
    source = "files",
    limit = zwei.opt.files.limit,
    empty = {
      icon = "doc.text.magnifyingglass",
      title = dir and "Search This Folder" or "No Files to Show",
      subtitle = dir and "Type a file name after the slash to search indexed subfolders." or "Search by file name.",
    },
  }
  return false
end

local open

local function parent(dir) return path.dir(dir) end

local function up(dir)
  local p = parent(dir)
  if #stack >= 2 and stack[#stack - 1] == p then
    zwei.pop()
  else
    open(p)
  end
  return false
end

M.orders = {
  { value = "relevance", title = "Relevance" },
  { value = "name", title = "Name" },
  { value = "date", title = "Date Modified" },
  { value = "size", title = "Size" },
}
M.browse_orders = { { value = "last", title = "Last Used" }, table.unpack(M.orders, 2) }

local function order()
  local sort = zwei.opt.files.browse_sort
  if sort == "last" then sort = store().sort end
  M.sort = (sort == "date" or sort == "size") and sort or "name"
end

local function sorts(search, order)
  local out = {}
  local active = search and zwei.opt.files.search_sort or order and order.value or M.sort
  for i = search and 1 or 2, #M.orders do
    local choice = M.orders[i]
    out[#out + 1] = {
      choice.title,
      checked = active == choice.value,
      icon = "symbol:arrow.up.arrow.down",
      keep_open = true,
      run = function()
        if search then
          zwei.option.set("files.search_sort", choice.value)
        elseif order then
          order.value = choice.value
          zwei.refresh()
        elseif zwei.opt.files.browse_sort == "last" then
          M.sort = choice.value
          store().sort = choice.value
          zwei.refresh()
        else
          zwei.option.set("files.browse_sort", choice.value)
        end
        return false
      end,
    }
  end
  return out
end

function M.collect(paths)
  local files, seen = F.buffer(), {}
  for _, p in ipairs(files) do
    seen[p] = true
  end
  for _, p in ipairs(paths) do
    if not seen[p] then
      files[#files + 1], seen[p] = p, true
    end
  end
  mark_buffer()
  zwei.toast(zwei.str.plural(#files, "file") .. " in Buffer", { icon = "symbol:tray.full" })
end

local function adjust(p, delta)
  local files = F.buffer()
  for i, f in ipairs(files) do
    if f == p then
      if delta == 0 then
        table.remove(files, i)
      elseif files[i + delta] then
        files[i], files[i + delta] = files[i + delta], f
      end
      break
    end
  end
  zwei.refresh()
  return false
end

local function buffer_items()
  local files = zwei.tbl.copy(F.buffer())
  if #files == 0 then return {} end
  local function validate()
    local entries, err = zwei.worker(WORKER, { paths = files })
    if not entries then error(err, 0) end
    for _, e in ipairs(entries) do
      if e.missing then return entries, path.base(e.path) .. " is unavailable. Remove it from the buffer." end
    end
    return entries
  end
  local entries, problem = validate()
  local items = problem and {} or require("zwei.drag").actions { files = files, buffer = true }
  for _, it in ipairs(items) do
    local run = it.run
    it.section = "Actions"
    if run then
      it.run = function()
        local _, why = validate()
        if why then
          zwei.refresh()
          error(why, 0)
        end
        local current = F.buffer()
        if #current ~= #files then error("File buffer changed. Try again.", 0) end
        for i, p in ipairs(files) do
          if p ~= current[i] then error("File buffer changed. Try again.", 0) end
        end
        return run()
      end
    end
  end
  if problem then
    items[1] = {
      title = "Remove Unavailable Files",
      subtitle = problem,
      section = "Actions",
      icon = "symbol:tray.and.arrow.up",
      run = function()
        local checked = validate()
        local missing = {}
        for _, e in ipairs(checked) do
          if e.missing then missing[e.path] = true end
        end
        local active = F.buffer()
        for i = #active, 1, -1 do
          if missing[active[i]] then table.remove(active, i) end
        end
        zwei.refresh()
        return false
      end,
    }
  end
  items[#items + 1] = {
    title = "Clear Buffer",
    section = "Actions",
    icon = "symbol:xmark.circle",
    run = function()
      F.buffer_clear()
      zwei.refresh()
      return false
    end,
  }
  for i, e in ipairs(entries) do
    local p = e.path
    local it = e.missing
        and {
          title = path.base(p),
          badge = "Unavailable",
          icon = "symbol:exclamationmark.triangle",
          action = "Remove",
          run = function() return adjust(p, 0) end,
        }
      or M.item(p, e.dir, { buffer = true })
    it.section, it.subtitle = "Buffer", i .. " · " .. short(path.dir(p))
    local actions = it.actions
    it.actions = function()
      local list = {
        {
          "Remove from Buffer",
          key = "alt+delete",
          icon = "symbol:tray.and.arrow.up",
          run = function() return adjust(p, 0) end,
        },
      }
      if i > 1 then
        list[#list + 1] = { "Move Earlier", icon = "symbol:arrow.up", run = function() return adjust(p, -1) end }
      end
      if i < #files then
        list[#list + 1] = { "Move Later", icon = "symbol:arrow.down", run = function() return adjust(p, 1) end }
      end
      if actions then
        list[#list + 1] = "-"
        for _, a in ipairs(actions()) do
          list[#list + 1] = a
        end
      end
      return list
    end
    items[#items + 1] = it
  end
  return items
end

local function buffer()
  zwei.push {
    title = "File Buffer",
    icon = "symbol:tray.full",
    placeholder = "Search actions and collected files",
    items = buffer_items,
    empty = { icon = "tray", title = "Empty Buffer", subtitle = "Press ⌥↑ on a file to add it." },
  }
  return false
end
M.buffer = buffer

local function toggle_hidden()
  zwei.option.set("files.browse_hidden", not zwei.opt.files.browse_hidden)
  zwei.refresh()
  return false
end

local function hidden_action()
  return {
    zwei.opt.files.browse_hidden and "Hide Hidden Files" or "Show Hidden Files",
    key = "cmd+shift+.",
    icon = "symbol:eye",
    run = toggle_hidden,
  }
end

function M.nav(p, isdir, ctx)
  ctx = ctx or {}
  local here = ctx.dir or path.dir(p)
  local goup = ctx.up or function() return open(here == "" and "/" or here) end
  local into = ctx.into and function() return ctx.into(p) end or function()
    open(p)
    return false
  end
  local out, go = {}, {}
  if isdir then
    out[#out + 1] = { "Open in Zwei", key = "tab", icon = "symbol:arrow.right", run = into }
    out[#out + 1] = favorite(p)
  end
  if ctx.dir then out[#out + 1] = hidden_action() end
  local inside = isdir and not F.types(p, true).bundle
  out[#out + 1] = {
    inside and "Search This Folder" or "Search Enclosing Folder",
    key = "cmd+f",
    icon = "symbol:doc.text.magnifyingglass",
    run = function() return M.search(nil, inside and p or path.dir(p)) end,
  }
  if not ctx.recent and #history.list("recent") > 0 then go[#go + 1] = history.clear("recent") end
  out[#out + 1] = { "Enclosing Folder", key = "cmd+up", icon = "symbol:arrow.up", run = goup }
  if ctx.dir and ctx.text == "" then
    go[#go + 1] = { "Enclosing Folder", key = "left", icon = "symbol:arrow.left", run = goup }
  end
  go[#go + 1] = {
    "Recent Folders and Locations",
    key = "cmd+shift+o",
    icon = "symbol:clock",
    run = function() return M.locations_view() end,
  }
  out[#out + 1] = { "Navigate", icon = "symbol:arrow.left.arrow.right", items = go }
  if ctx.dir or ctx.matches then
    out[#out + 1] =
      { "Sort By", icon = "symbol:arrow.up.arrow.down", items = function() return sorts(ctx.matches, ctx.order) end }
  end
  local function add()
    local before = #F.buffer()
    local count = F.buffer_add(p)
    zwei.toast(
      path.base(p) .. (count == before and " already added · " or " added · ") .. count .. " in Buffer",
      { icon = "symbol:tray.and.arrow.down" }
    )
    if count ~= before then mark_buffer() end
    return false
  end
  out[#out + 1] = {
    "Buffer",
    icon = "symbol:tray",
    items = {
      { "Add to Buffer", key = "alt+up", icon = "symbol:tray.and.arrow.down", keep_open = true, run = add },
      {
        "Add to Buffer and Advance",
        key = "alt+down",
        _advance = true,
        icon = "symbol:tray.and.arrow.down",
        keep_open = true,
        run = add,
      },
      {
        "Remove Last",
        key = "alt+left",
        icon = "symbol:tray.and.arrow.up",
        keep_open = true,
        run = function()
          zwei.toast(F.buffer_pop() .. " in Buffer")
          if ctx.buffer then
            zwei.refresh()
          else
            mark_buffer()
          end
          return false
        end,
      },
      { "Act on Buffer…", key = "alt+right", icon = "symbol:tray.full", run = buffer },
      {
        "Clear Buffer",
        icon = "symbol:xmark.circle",
        keep_open = true,
        run = function()
          F.buffer_clear()
          if ctx.buffer then
            zwei.refresh()
          else
            mark_buffer()
          end
          zwei.toast("Buffer cleared")
          return false
        end,
      },
    },
  }
  return out
end

function M.item(p, isdir, ctx)
  menu = menu or require("zwei.builtin.files.actions").menu
  local e = ctx and ctx.entry
  local size = e and e.size
  local detail = isdir and "Folder" or size and size >= 0 and zwei.str.bytes(size) or nil
  local sub = short(path.dir(p))
  if e then
    local date = e.mtime and e.mtime > 0 and zwei.time.ago(e.mtime) or nil
    sub = detail and date and (detail .. " · " .. date) or detail or date or ""
  end
  local badge
  for _, f in ipairs(F.buffer()) do
    if f == p then
      badge = "In Buffer"
      break
    end
  end
  local drill = isdir and function() return open(p) end or nil
  local row = {
    title = path.base(p),
    subtitle = sub,
    badge = badge,
    icon = (isdir and "folder:" or "file:") .. p,
    file = p,
    id = p,
    drill = drill,
    drill_title = drill and "Open Folder" or nil,
    run = function()
      if drill and zwei.opt.files.enter_folder and not F.types(p, true).bundle then return drill() end
      if not zwei.open(p) then error("Could not open " .. path.base(p), 0) end
      if not isdir and ctx and ctx.indexed then history.remember("opened", p) end
    end,
    actions = function()
      local list = {}
      for _, a in ipairs(menu(p, isdir)) do
        list[#list + 1] = a
      end
      list[#list + 1] = "-"
      for _, a in ipairs(M.nav(p, isdir, ctx)) do
        list[#list + 1] = a
      end
      return list
    end,
    preview = function() return zwei.preview.file(p) end,
  }
  rows[row] = true
  return row
end

function open(dir, initial_sort)
  local order = initial_sort and { value = initial_sort }
  dir = dir:gsub("/+$", "")
  if dir == "" then dir = "/" end
  history.remember("recent", dir)
  stack[#stack + 1] = dir
  local function goup() return up(dir) end
  local back = { { "Enclosing Folder", key = "cmd+up", run = goup }, { "Enclosing Folder", key = "left", run = goup } }
  local offset, last_sort, last_cap = 0
  zwei.push {
    title = crumbs(dir),
    icon = "folder:" .. dir,
    placeholder = "Filter " .. (dir == "/" and "Macintosh HD" or path.base(dir)),
    empty = { title = "Loading Folder…", icon = "folder" },
    query = function(t, ctx)
      local text = t or ""
      local cap = math.min(400, math.floor(zwei.opt.launcher.max_results))
      local sort = order and order.value or M.sort
      if text ~= "" or last_sort ~= sort or last_cap ~= cap then offset = 0 end
      last_sort, last_cap = sort, cap
      local size = cap - 2
      local entries, err, first, more
      if text == "" then
        entries, err, first, more = M.list(dir, nil, text, size, offset, cap, sort)
      else
        entries, err = M.list(dir, nil, text, 400)
      end
      local out = {}
      for _, e in ipairs(entries) do
        out[#out + 1] = M.item(e.path, e.dir, { dir = dir, entry = e, up = goup, text = text, order = order })
      end
      if first then
        offset = first
        local function move(to)
          return function()
            offset = to
            zwei.refresh(ctx.source)
            return false
          end
        end
        if first > 0 then
          out[#out + 1] =
            { title = "Previous Page", icon = "symbol:chevron.up", actions = back, run = move(first - size) }
        end
        if more then
          out[#out + 1] =
            { title = "Next Page", icon = "symbol:chevron.down", actions = back, run = move(first + size) }
        end
      end
      if #out == 0 then
        local title = err and "Could Not Open Folder" or text == "" and "Empty Folder" or "No Matches"
        out[1] = {
          title = title,
          subtitle = err and err:match("[^\r\n]+") or short(dir),
          icon = "symbol:folder",
          actions = { back[1], back[2], hidden_action(), favorite(dir) },
          run = function() return false end,
        }
      end
      return out
    end,
    close = function()
      for i = #stack, 1, -1 do
        if stack[i] == dir then
          table.remove(stack, i)
          break
        end
      end
    end,
  }
  return false
end
M.open = open

local function location_items()
  local o = zwei.opt.files
  local entries, err = zwei.worker(
    WORKER,
    { recent = history.list("recent"), limit = math.floor(o.recent), locations = o.locations, volumes = o.volumes }
  )
  if not entries then error(err, 0) end
  local items = {}
  for _, entry in ipairs(entries) do
    local d = entry.path
    local recent = entry.section == "Recent"
    local it = M.item(d, true, { recent = recent })
    if recent then history.actions(it, "recent") end
    if d == "/" then it.title = "Macintosh HD" end
    it.section, it.subtitle = entry.section, short(d)
    it.run = function() return open(d) end
    items[#items + 1] = it
  end
  if #F.buffer() > 0 then
    items[#items + 1] = {
      title = "Buffer",
      subtitle = zwei.str.plural(#F.buffer(), "file"),
      icon = "symbol:tray.full",
      section = "Locations",
      run = buffer,
    }
  end
  return items
end

function M.locations_view()
  zwei.push {
    title = "Folders",
    icon = "symbol:folder",
    placeholder = "Recent folders and locations",
    items = location_items,
    empty = { icon = "folder", title = "No Locations", subtitle = "Add favorite folders in Files settings." },
  }
  return false
end

M.parent = parent

function M.setup()
  order()
  zwei.option.watch("files.browse_sort", order)
end

return M
