local WORKER <const> = "zwei.builtin.notes.files"
local files <const> = require(WORKER)
local ui <const> = require "zwei.ui"
local fs <const> = zwei.fs
local path <const> = zwei.path
local str <const> = zwei.str
local ICON <const> = "symbol:note.text"
local SOURCE <const> = "notes.search"
local cache, pending
local drafts <const> = {}

local function pins() return zwei.store("notes", { pinned = {} }).pinned end

local function cancel_scan()
  local scan = pending
  pending = nil
  if scan then scan.task:cancel() end
end

local function refresh()
  cache = nil
  cancel_scan()
  zwei.refresh(SOURCE)
end

local function set_pin(p, value)
  local state = zwei.store("notes", { pinned = {} })
  state.pinned[p] = value
  zwei.store.save(state)
end

local function notify(text) zwei.toast(text, { icon = ICON }) end

local function checked(p)
  if not files.stat(p) then zwei.fail("This note is no longer a regular file") end
  return p
end

local function open_folder()
  local dir = files.folder()
  local ok, err = fs.mkdir(dir)
  if not ok then zwei.fail(err) end
  zwei.open(dir)
end

local function compose(d)
  local baseline = d.initial or ""
  local status, conflict
  local function close()
    d.finished = true
    zwei.pop()
  end
  local function dirty()
    if not d.path then return d.title ~= "" or d.body ~= "" end
    return d.body ~= (d.append and "" or baseline)
  end
  local function cancel()
    if not dirty() or zwei.confirm("Discard this draft?", { ok = "Discard", danger = true }) then close() end
  end
  local function save(self, copy)
    local title = str.trim(d.title)
    if title == "" then title = files.title(d.body) end
    local result, err
    local newline = baseline:find("\r\n", 1, true) and "\r\n" or "\n"
    local sep = baseline == "" and "" or (baseline:sub(-1) == "\n" and newline or newline .. newline)
    local text = d.append and (baseline .. sep .. d.body) or d.body
    if d.append and str.trim(d.body) == "" then
      status = "Enter text to append."
      self:redraw()
      return
    end
    if copy or not d.path then
      if title == "" then
        status = "Enter a title or write a note."
        self:redraw()
        return
      end
      result, err = files.create(d.dir, title .. (copy and " (edited copy)" or ""), text)
    else
      result, err, conflict = files.save(d.path, baseline, text)
    end
    if not result then
      status = err
      self:redraw()
      return
    end
    close()
    refresh()
    notify(copy and "Saved edited copy" or d.append and "Appended to note" or "Saved note")
  end

  zwei.push {
    title = d.append and "Append to Quick Note" or d.path and "Edit Quick Note" or "New Quick Note",
    icon = ICON,
    size = { 620, 430 },
    shortcuts = { "cmd+s", "shift+cmd+s" },
    keypressed = function(self, key)
      if key == "shift+cmd+s" and d.path then
        save(self, true)
      elseif key == "cmd+s" then
        save(self, conflict)
      else
        return false
      end
    end,
    ui = function(self)
      local header = d.path and ui.text { d.title, style = "headline", lines = 1 }
        or ui.field { bind = { d, "title" }, placeholder = "Title", size = "regular", focus = true }
      local save_label = d.append and "Append" or "Save"
      local buttons = {
        gap = 8,
        align = "center",
        ui.text {
          status or (dirty() and "Unsaved · Esc keeps a draft this session" or "Markdown"),
          color = "dim",
          lines = 2,
        },
        ui.spacer { grow = true },
        ui.button { "Cancel", on = cancel },
      }
      if conflict then
        buttons[#buttons + 1] = ui.button { "Save a Copy", style = "primary", on = function() save(self, true) end }
      else
        buttons[#buttons + 1] = ui.button { save_label, style = "primary", on = function() save(self) end }
      end
      return ui.col {
        gap = 12,
        pad = 20,
        align = "fill",
        header,
        ui.card {
          grow = true,
          align = "fill",
          pad = 4,
          ui.editor { bind = { d, "body" }, grow = true, focus = d.path ~= nil },
        },
        ui.row(buttons),
      }
    end,
    close = function()
      if not d.finished and dirty() then table.insert(drafts, 1, d) end
    end,
  }
  if not zwei.visible() then zwei.show() end
end

local function new(text)
  text = text or ""
  local ok, err = files.validate(text)
  if not ok then zwei.fail(err) end
  compose { dir = files.folder(), title = files.title(text), initial = text, body = text }
end

local function edit(e, append)
  local text, err = files.full(e.path)
  if not text then zwei.fail(err) end
  compose {
    dir = path.dir(e.path),
    path = e.path,
    title = e.title,
    initial = text,
    body = append or text,
    append = append ~= nil,
  }
end

local function capture(selection)
  local text
  if selection then
    zwei.hide()
    local selected, err = zwei.selection()
    if err then zwei.fail(err) end
    text = selected and selected.text
    if selected and selected.files then text = table.concat(selected.files, "\n") end
  else
    text = zwei.clip.safe_text()
  end
  if type(text) ~= "string" or str.trim(text) == "" then
    zwei.fail(
      selection and "Select text or files in the front app first" or "Copy unprotected text to the clipboard first"
    )
  end
  if zwei.url._verification(text) then zwei.fail("Use Add Verification Code to Passwords for this link") end
  return text
end

local function body(e)
  local text, err = files.full(e.path)
  if not text then zwei.fail(err) end
  return text
end

local function copy(e, paste)
  local text = body(e)
  if text == "" then zwei.fail("This note is empty") end
  if not zwei.clip.copy(text, { toast = "note", paste = paste }) then
    zwei.fail(paste and "Could not paste this note. Check Accessibility or use Copy." or "Could not copy the note")
  end
end

local function rename(e)
  local title = zwei.ask("Rename Quick Note", { default = e.title, icon = ICON })
  if not title or str.trim(title) == "" then return end
  local p = files.target(path.dir(e.path), title, path.ext(e.path))
  if p == e.path then return end
  local ok, err, occupied = fs.move(checked(e.path), p, { exclusive = true })
  if not ok then zwei.fail(occupied and "A note with that name already exists" or err) end
  if pins()[e.path] then
    set_pin(e.path, nil)
    set_pin(p, true)
  end
  refresh()
  notify("Renamed note")
end

local function preview(e)
  if e.context then return { text = e.context, title = e.title } end
  local text, err, cropped = files.read(e.path, files.sample)
  if not text then return { text = err, title = e.title } end
  if cropped then text = text .. "\n\n*Preview truncated*" end
  return { markdown = text, title = e.title }
end

local function row(e, pinned, append)
  if append then
    return {
      id = e.path,
      title = e.title,
      subtitle = os.date("%Y-%m-%d", e.mtime),
      icon = pinned and "symbol:pin.fill" or ICON,
      action = "Review",
      keep_open = true,
      preview = function() return preview(e) end,
      run = function() edit(e, append) end,
    }
  end
  return {
    id = e.path,
    title = e.title,
    subtitle = e.excerpt or os.date("%Y-%m-%d", e.mtime),
    icon = pinned and "symbol:pin.fill" or ICON,
    section = pinned and "Pinned" or "Notes",
    drag = { files = { e.path } },
    action = "Edit",
    keep_open = true,
    run = function() edit(e) end,
    preview = function() return preview(e) end,
    actions = {
      { "Open in Default App", icon = "symbol:arrow.up.right.square", run = function() zwei.open(checked(e.path)) end },
      {
        "Open in Editor",
        icon = "symbol:chevron.left.forwardslash.chevron.right",
        run = function() zwei.edit(checked(e.path)) end,
      },
      { "Append…", key = "cmd+shift+a", icon = "symbol:plus", keep_open = true, run = function() edit(e, "") end },
      { "Copy Note", key = "cmd+c", icon = "symbol:doc.on.doc", keep_open = true, run = function() copy(e) end },
      { "Paste Note", key = "cmd+enter", icon = "symbol:doc.on.clipboard", run = function() copy(e, true) end },
      {
        "Copy Path",
        icon = "symbol:link",
        keep_open = true,
        run = function()
          if not zwei.clip.copy(checked(e.path), { toast = "note path" }) then zwei.fail("Could not copy the path") end
        end,
      },
      {
        "Reveal in Finder",
        key = "cmd+r",
        icon = "symbol:folder",
        run = function() zwei.open(checked(e.path), { reveal = true }) end,
      },
      "-",
      {
        pinned and "Unpin" or "Pin",
        key = "cmd+p",
        icon = "symbol:pin",
        keep_open = true,
        run = function()
          checked(e.path)
          set_pin(e.path, not pins()[e.path] or nil)
          refresh()
        end,
      },
      { "Rename…", key = "cmd+shift+r", icon = "symbol:pencil", keep_open = true, run = function() rename(e) end },
      { "Refresh Notes", icon = "symbol:arrow.clockwise", keep_open = true, run = refresh },
      zwei.pkg.enabled("clipboard") and {
        "Save as Snippet…",
        icon = "symbol:text.quote",
        keep_open = true,
        run = function()
          local ok, err = zwei.pkg.run("clipboard.new_snippet", { text = body(e) })
          if not ok then zwei.fail(err) end
        end,
      } or nil,
    },
  }
end

local function filtered(idx, text, append)
  if idx.err then
    return {
      {
        title = "Could Not Read Quick Notes",
        subtitle = idx.err,
        icon = "symbol:exclamationmark.circle",
        disabled = idx.err,
      },
    }
  end
  local terms, only_pinned = {}, false
  for word in files.lower(text):gmatch("%S+") do
    if word == "is:pinned" then
      only_pinned = true
    else
      terms[#terms + 1] = word
    end
  end
  local pinned, out = pins(), {}
  local groups = { {}, {}, {}, {} }
  for _, e in ipairs(idx.notes) do
    local pin = pinned[e.path] == true
    if pin or not only_pinned then
      local matched, title_match = true, true
      for _, term in ipairs(terms) do
        if not e.match:find(term, 1, true) then
          title_match = false
          if not e.content or not e.content:find(term, 1, true) then
            matched = false
            break
          end
        end
      end
      if matched then
        local group = groups[(pin and 0 or 2) + (title_match and 1 or 2)]
        if #group < 120 then group[#group + 1] = e end
      end
    end
  end
  for _, group in ipairs(groups) do
    for _, e in ipairs(group) do
      out[#out + 1] = row(e, pinned[e.path] == true, append)
      if #out == 120 then return out end
    end
  end
  return out
end

local function query(text, ctx, append)
  local dir = files.folder()
  local limit = zwei.opt.notes.content_limit
  local function same(e) return e and e.dir == dir and e.limit == limit end
  if same(cache) then
    local age = os.difftime(os.time(), cache.at)
    if age >= 0 and age < 12 then return filtered(cache, text, append) end
    if ctx then ctx.set(filtered(cache, text, append)) end
  end
  local scan = pending
  if not same(scan) then
    cancel_scan()
    scan = { dir = dir, limit = limit }
    pending = scan
    scan.task = zwei.go(function()
      local idx, err = zwei.worker(WORKER, { dir = dir, limit = limit })
      idx = idx or { err = err or "Could not scan the notes folder" }
      idx.dir, idx.limit, idx.at = dir, limit, os.time()
      if pending == scan then
        cache, pending = idx, nil
        return idx
      end
    end)
  end
  local idx = scan.task:join()
  return idx and filtered(idx, text, append) or {}
end

local function append(text)
  local ok, err = files.validate(text)
  if not ok then zwei.fail(err) end
  zwei.push {
    title = "Append to Quick Note",
    icon = ICON,
    placeholder = "Choose a note to review before appending",
    query = function(q, ctx) return query(q, ctx, text) end,
    empty = {
      icon = "note.text",
      title = "No Matching Notes",
      action = { "New Quick Note…", run = function() new(text) end },
    },
  }
  if not zwei.visible() then zwei.show() end
end

local function contents()
  zwei.push {
    title = "Search Quick Note Contents",
    icon = ICON,
    placeholder = "Find words in any note · is:pinned",
    empty = {
      icon = "text.magnifyingglass",
      title = "Search Inside Notes",
      subtitle = "Search the first 1 MiB of every Markdown note.",
    },
    query = function(text)
      local terms, pinned = {}, false
      for word in files.lower(text):gmatch("%S+") do
        if word == "is:pinned" then
          pinned = true
        else
          terms[#terms + 1] = word
        end
      end
      if #terms == 0 then return {} end
      zwei.wait(0.14)
      local pinned_paths = pins()
      local idx, err =
        zwei.worker(WORKER, { dir = files.folder(), terms = terms, pins = pinned_paths, pinned = pinned })
      if not idx or idx.err then
        local why = err or idx and idx.err or "Check access to the notes folder"
        return { { title = "Could Not Search Notes", subtitle = why, disabled = why } }
      end
      local out = {}
      for i, e in ipairs(idx.notes) do
        out[i] = row(e, pinned_paths[e.path])
      end
      if #out == 0 then return { { title = "No Matching Notes", disabled = "Try a different search" } } end
      return out
    end,
  }
end

local function resume()
  local d = drafts[1]
  if not d then zwei.fail("No unsaved Quick Note draft") end
  if #drafts > 1 then
    local list = {}
    for i, draft in ipairs(drafts) do
      list[i] = {
        title = draft.title ~= "" and draft.title or "Untitled",
        subtitle = str.oneline(draft.body, 80),
        icon = ICON,
        id = tostring(i),
        value = draft,
        action = "Resume",
      }
    end
    local item = zwei.pick(list, { title = "Resume Quick Note Draft" })
    if not item then return end
    d = item.value
  end
  for i, draft in ipairs(drafts) do
    if draft == d then
      table.remove(drafts, i)
      compose(d)
      return
    end
  end
end

local function browse()
  zwei.push {
    title = "Quick Notes",
    icon = ICON,
    placeholder = "Search notes or type is:pinned",
    source = SOURCE,
    empty = {
      icon = "note.text",
      title = "No Matching Notes",
      action = { "New Quick Note…", run = function() new() end },
    },
  }
  if not zwei.visible() then zwei.show() end
end

return {
  name = "notes",
  title = "Quick Notes",
  icon = ICON,
  needs = "host",
  options = {
    { "directory", "", title = "Notes Folder", group = "Storage" },
    { "content_limit", 300, min = 0, max = 500, title = "Recent Notes to Search by Content", group = "Search" },
  },
  hotkeys = {
    { "search", "", title = "Search Quick Notes", run = browse },
    { "new", "", title = "New Quick Note", run = function() new() end },
    { "selection", "", title = "New Quick Note from Selection", run = function() new(capture(true)) end },
    { "clipboard", "", title = "New Quick Note from Clipboard", run = function() new(capture(false)) end },
  },
  sources = { { name = SOURCE, title = "Quick Notes", root = false, frecency = false, min_query = 0, query = query } },
  actions = {
    { "New Quick Note…", accepts = { "text" }, icon = ICON, run = function(p) new(p.text) end },
    { "Append to Quick Note…", accepts = { "text" }, icon = "symbol:plus", run = function(p) append(p.text) end },
  },
  commands = {
    { "Search Quick Notes", id = "search", keywords = { "markdown", "scratchpad" }, keep_open = true, run = browse },
    {
      "Search Quick Note Contents",
      id = "contents",
      icon = "symbol:text.magnifyingglass",
      keep_open = true,
      keywords = { "body", "full text", "markdown" },
      run = contents,
    },
    {
      "New Quick Note…",
      id = "new",
      icon = "symbol:square.and.pencil",
      keep_open = true,
      run = function(_, args) new(type(args) == "table" and args.text or nil) end,
    },
    {
      "New Quick Note from Selection",
      id = "selection",
      icon = "symbol:text.viewfinder",
      keep_open = true,
      run = function() new(capture(true)) end,
    },
    {
      "New Quick Note from Clipboard",
      id = "clipboard",
      icon = "symbol:doc.on.clipboard",
      keep_open = true,
      run = function() new(capture(false)) end,
    },
    {
      "Append to Quick Note…",
      id = "append",
      icon = "symbol:plus",
      keep_open = true,
      run = function(_, args) append(type(args) == "table" and args.text or capture(false)) end,
      subtitle = "Review clipboard text before appending",
    },
    {
      "Append Selection to Quick Note…",
      id = "append_selection",
      icon = "symbol:text.viewfinder",
      keep_open = true,
      run = function() append(capture(true)) end,
    },
    {
      "Resume Quick Note Draft",
      id = "resume",
      icon = "symbol:clock.arrow.circlepath",
      keep_open = true,
      run = resume,
    },
    { "Open Quick Notes Folder", id = "folder", icon = "symbol:folder", run = open_folder },
  },
}
