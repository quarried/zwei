local str, time, clip = zwei.str, zwei.time, zwei.clip
local HISTORY <const> = "clipboard.history"
local menu = require "zwei.builtin.clipboard.menu"
local history <const> = menu.history
local snippets <const> = require "zwei.builtin.clipboard.snippets"

local built, expiry
local paused = 0
local ids = setmetatable({}, { __mode = "k" })
local next_id = 0

local function changed(name)
  built = nil
  zwei.refresh(name or HISTORY)
end

local function trim(h)
  local o = zwei.opt.clipboard
  local limit, keep, bytes = o.limit, o.keep or 0, (o.max_size or 16) * 1024 * 1024
  local out = {}
  local now, next_at = os.time(), nil
  for _, e in ipairs(h.items) do
    local at = keep > 0 and e.at + keep or nil
    if #out < limit and (not at or at > now) and #e.text <= bytes then
      out[#out + 1], bytes = e, bytes - #e.text
      if at and (not next_at or at < next_at) then next_at = at end
    end
  end
  if #out ~= #h.items then
    h.items = out
    changed()
  end
  if expiry then expiry:stop() end
  expiry = next_at and zwei.timer.after(next_at - now, function() trim(history()) end) or nil
end

local function expire() trim(history()) end

local function id(e)
  if not ids[e] then
    next_id = next_id + 1
    ids[e] = tostring(next_id)
  end
  return ids[e]
end

local function same_files(a, b)
  if not a or not b or #a ~= #b then return false end
  for i, p in ipairs(a) do
    if p ~= b[i] then return false end
  end
  return true
end

local function forget(items, e)
  local files = menu.files_of(e)
  for i = #items, 1, -1 do
    local item = items[i]
    local previous = menu.files_of(item)
    if same_files(files, previous) or (not files and not previous and item.text == e.text) then
      table.remove(items, i)
    end
  end
end

local function remember(e)
  if os.time() < paused then return end
  local o = zwei.opt.clipboard
  if not e or not e.text or e.text == "" or #e.text > o.max_length then return end
  if zwei.url._verification(e.text) then return end
  local name, id = (e.app or ""):lower(), (e.app_id or ""):lower()
  for _, a in ipairs(o.ignore_apps) do
    if type(a) == "string" and a ~= "" and (name == a:lower() or id == a:lower()) then return end
  end
  if e.transient or (e.concealed and not o.concealed) or (e.kind == "file" and not o.files) then return end
  local h = history()
  local items = h.items
  forget(items, e)
  if e.concealed then
    for _, pin in ipairs(h.pinned) do
      if pin.text == e.text then pin.concealed = true end
    end
  end
  table.insert(items, 1, {
    text = e.text,
    at = os.time(),
    app = e.app,
    app_id = e.app_id,
    concealed = e.concealed,
    kind = e.kind or "text",
    file = e.file,
    files = e.files,
  })
  zwei.store.save(h)
  trim(h)
  changed()
end

local function entry(e, pinned, paste, at, term)
  local files = not e.concealed and menu.files_of(e)
  local label = e.concealed and "Concealed item" or str.oneline(e.text, 120)
  if at and at > 1 and not str._find(label, term) then label = str._excerpt(e.text, at) end
  if files and #files > 1 then label = str.plural(#files, "file") .. " · " .. label end
  local function actions()
    local out = {
      { "Copy", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() menu.send(e, false) end },
      {
        "Paste as Plain Text",
        key = "cmd+shift+enter",
        icon = "symbol:textformat",
        run = function() menu.send(e, true, true) end,
      },
      {
        pinned and "Unpin" or "Pin",
        key = "cmd+p",
        icon = "symbol:pin",
        keep_open = true,
        run = function()
          menu.checked(e)
          local h = history()
          forget(h.pinned, e)
          if not pinned then table.insert(h.pinned, 1, e) end
          zwei.store.save(h)
          changed()
        end,
      },
    }
    if not e.concealed then
      out[#out + 1] = {
        "Edit Before Paste…",
        key = "cmd+e",
        icon = "symbol:pencil",
        keep_open = true,
        run = function() snippets.editor(menu.checked(e, true), true) end,
      }
      out[#out + 1] = {
        "Save as Snippet…",
        key = "cmd+s",
        icon = "symbol:text.quote",
        keep_open = true,
        run = function() snippets.editor(menu.checked(e, true)) end,
      }
      if zwei.pkg.enabled("notes") then
        local function note(id)
          local ok, err = zwei.pkg.run("notes." .. id, { text = menu.checked(e, true) })
          if not ok then zwei.fail(err) end
        end
        out[#out + 1] =
          { "New Quick Note…", icon = "symbol:note.text", keep_open = true, run = function() note("new") end }
        out[#out + 1] =
          { "Append to Quick Note…", icon = "symbol:plus", keep_open = true, run = function() note("append") end }
      end
      out[#out + 1] = {
        "Large Type",
        key = "cmd+l",
        icon = "symbol:textformat.size",
        run = function() zwei.largetype(menu.checked(e, true)) end,
      }
    end
    if e.app_id and e.app_id ~= "" and not e.app_id:find("%s") then
      out[#out + 1] = {
        "More from " .. (e.app ~= "" and e.app or e.app_id),
        icon = "symbol:app",
        keep_open = true,
        run = function() zwei.query("from:" .. e.app_id .. " ") end,
      }
    end
    out[#out + 1] = "-"
    out[#out + 1] = {
      "Delete",
      key = "ctrl+delete",
      icon = "symbol:trash",
      keep_open = true,
      run = function()
        menu.checked(e)
        local h = history()
        forget(h.items, e)
        forget(h.pinned, e)
        zwei.store.save(h)
        changed()
      end,
    }
    return out
  end
  return {
    title = label,
    subtitle = (e.app or "") .. " · " .. time.ago(e.at),
    section = pinned and "Pinned" or "Recent",
    icon = e.concealed and "symbol:lock"
      or pinned and "symbol:pin.fill"
      or (files and "file:" .. files[1] or "symbol:doc.on.clipboard"),
    text = not e.concealed and not files and e.text or nil,
    drag = files and { files = files } or nil,
    id = id(e),
    action = paste and "Paste" or "Copy",
    preview = not e.concealed and { text = e.text, mono = e.text:find("\n", 1, true) ~= nil } or nil,
    run = function() menu.send(e, paste, paste and zwei.opt.clipboard.plain, true) end,
    actions = actions,
  }
end

local function index()
  if built then return built end
  local h, fresh, list = history(), menu.unique(), {}
  local function add(entries, pinned)
    for _, e in ipairs(entries) do
      if fresh(e) then
        local kind = e.concealed and "concealed"
          or menu.files_of(e) and "file"
          or e.text:find("^%a[%w+.-]*://") and "link"
          or "text"
        list[#list + 1] =
          { e = e, pinned = pinned, kind = kind, app = str.case((e.app or "") .. " " .. (e.app_id or "")) }
      end
    end
  end
  add(h.pinned, true)
  add(h.items, false)
  built = list
  return list
end

local function fuzzy(r, letters)
  if r.e.concealed then return false end
  if not r.title then
    local text = r.e.text
    local stop = #text > 120 and utf8.offset(text, 121)
    r.title = str.case(stop and text:sub(1, stop - 1) or text)
  end
  local pos = 0
  for _, ch in ipairs(letters) do
    pos = r.title:find(ch, pos + 1, true)
    if not pos then return false end
  end
  return true
end

local function items(text)
  local terms, kind, app, pinned = {}
  for word in str.case(text):gmatch("%S+") do
    if word == "is:pinned" then
      pinned = true
    elseif word:find("^type:.") then
      kind = word:sub(6)
    elseif word:find("^from:.") then
      app = word:sub(6)
    else
      terms[#terms + 1] = word
    end
  end
  if kind == "url" then
    kind = "link"
  elseif kind == "files" then
    kind = "file"
  end
  local out, list, paste = {}, index(), zwei.opt.clipboard.paste
  for _, r in ipairs(list) do
    if (not pinned or r.pinned) and (not kind or r.kind == kind) and (not app or r.app:find(app, 1, true)) then
      local matched, pos, hit = true
      for _, term in ipairs(terms) do
        if not r.app:find(term, 1, true) then
          if r.e.concealed or (r.miss and term:find(r.miss, 1, true)) then
            matched = false
            break
          end
          local at = str._find(r.e.text, term)
          if not at then
            r.miss = #term <= 80 and term or nil
            matched = false
            break
          end
          pos, hit = at, term
        end
      end
      if matched then
        out[#out + 1] = entry(r.e, r.pinned, paste, pos, hit)
        if #out == 120 then break end
      end
    end
  end
  if #out == 0 and not (kind or app or pinned) and #terms > 0 and #text <= 120 then
    local letters = {}
    for ch in table.concat(terms):gmatch(utf8.charpattern) do
      letters[#letters + 1] = ch
    end
    for _, r in ipairs(list) do
      if fuzzy(r, letters) then
        out[#out + 1] = entry(r.e, r.pinned, paste)
        if #out == 120 then break end
      end
    end
  end
  return out
end

local function pause()
  local choices = {
    { title = "Pause for 5 Minutes", seconds = 300 },
    { title = "Pause for 15 Minutes", seconds = 900 },
    { title = "Pause for 1 Hour", seconds = 3600 },
  }
  local active = os.time() < paused
  if active then table.insert(choices, 1, { title = "Resume Now", seconds = 0 }) end
  local it = zwei.pick(choices, {
    title = active and os.date("Paused until %H:%M", paused) or "Pause Clipboard History",
    placeholder = "Pause capture for this session",
  })
  if not it then return end
  paused = os.time() + it.seconds
  zwei.toast(it.seconds == 0 and "Clipboard history resumed" or os.date("Clipboard history paused until %H:%M", paused))
end

local function combine()
  local options = {}
  local list = index()
  for _, r in ipairs(list) do
    if not r.e.concealed then
      options[#options + 1] = { title = str.oneline(r.e.text, 62), text = r.e.text }
      if #options == 30 then break end
    end
  end
  if #options == 0 then zwei.fail("Copy some text or files first") end
  local picked = zwei.pick(options, { title = "Combine Clipboard Items", multi = true, ok = "Review" })
  if not picked then return end
  if #picked == 0 then zwei.fail("Choose at least one item") end
  if list ~= built then zwei.fail("Clipboard history changed. Choose the items again.") end
  local parts, bytes = {}, 0
  for i, item in ipairs(picked) do
    bytes = bytes + #item.text + 1
    if bytes > 8 << 20 then zwei.fail("Choose fewer items to stay under 8 MiB") end
    parts[i] = item.text
  end
  snippets.editor(table.concat(parts, "\n"), true)
end

local function clear(recent)
  local prompt = recent and "Clear recent clipboard history and keep your pins?"
    or "Clear pinned and recent clipboard history?"
  if not zwei.confirm(prompt, { ok = "Clear", danger = true }) then return end
  local keep = recent and { items = {}, pinned = history().pinned } or nil
  local ok, err = zwei.store._erase("clipboard", keep)
  if not ok then zwei.fail("Could not clear clipboard history. " .. err) end
  expire()
  changed("clipboard")
  zwei.toast(recent and "Recent clipboard history cleared" or "Clipboard history cleared")
end

local function current()
  local change = clip.count()
  if clip.protected() then zwei.fail("Clipboard content is protected") end
  local files = clip.files()
  local text = files and #files > 0 and table.concat(files, "\n") or clip.get()
  if change ~= clip.count() then zwei.fail("Clipboard changed. Try again.") end
  if text and text ~= "" then
    zwei.largetype(text)
  else
    zwei.toast("No text or files on the clipboard")
  end
end

return {
  name = "clipboard",
  title = "Clipboard",
  icon = "symbol:doc.on.clipboard",
  order = 20,
  needs = { "host" },
  options = {
    { "limit", 200, min = 10, max = 5000, title = "History Size", group = "History" },
    { "keep", "7d", type = "duration", title = "Keep For", group = "History" },
    {
      "max_size",
      16,
      type = "int",
      min = 2,
      max = 256,
      unit = "MiB",
      title = "Recent History Storage",
      group = "History",
    },
    {
      "ignore_apps",
      { "1Password", "Bitwarden", "Keychain Access", "Passwords" },
      type = "list",
      provider = "apps",
      title = "Ignored Apps",
      group = "Capture",
    },
    { "files", true, title = "Keep Copied Files", group = "Capture" },
    { "concealed", false, title = "Keep Concealed Items", group = "Capture" },
    {
      "max_length",
      200000,
      min = 100,
      max = 2000000,
      step = 1000,
      unit = "bytes",
      title = "Longest Item",
      group = "Capture",
    },
    { "paste", true, title = "Paste on Select", group = "Paste" },
    { "plain", false, title = "Always Paste as Plain Text", group = "Paste" },
    { "snippets", { ["Today"] = "{date}" }, type = "map", title = "Snippets", group = "Snippets" },
    table.unpack(menu.options),
  },
  hotkeys = {
    {
      "history",
      "",
      title = "Clipboard History",
      run = function()
        zwei.show()
        zwei.pkg.open("clipboard.clipboard_history")
      end,
    },
  },
  sources = { { name = HISTORY, title = "Clipboard History", root = false, frecency = false, query = items } },
  actions = {
    {
      "Save as Snippet…",
      accepts = { "text" },
      icon = "symbol:text.quote",
      run = function(p) snippets.editor(p.text) end,
    },
  },
  commands = {
    {
      "Clipboard History",
      icon = "symbol:doc.on.clipboard",
      keywords = { "paste", "copy" },
      run = function()
        zwei.push {
          title = "Clipboard",
          placeholder = os.time() < paused and os.date("Capture paused until %H:%M", paused)
            or "Search clipboard · from:Safari  type:link  is:pinned",
          source = HISTORY,
          empty = {
            icon = "doc.on.clipboard",
            title = "No Clipboard History",
            subtitle = "Text, links and files you copy appear here.",
          },
        }
      end,
    },
    {
      "Snippets",
      icon = "symbol:text.quote",
      keywords = { "text", "expand" },
      run = function()
        zwei.push {
          title = "Snippets",
          placeholder = "Search snippets",
          items = snippets.items,
          empty = {
            icon = "text.quote",
            title = "No Snippets",
            subtitle = "Save text you type often and paste it from here.",
            action = { "Add Snippet…", run = function() snippets.editor() end },
          },
        }
      end,
    },
    {
      "New Snippet…",
      icon = "symbol:text.quote",
      keep_open = true,
      run = function(_, args) snippets.editor(type(args) == "table" and args.text or nil) end,
    },
    {
      "Combine Clipboard Items…",
      icon = "symbol:doc.on.doc",
      keywords = { "merge", "paste" },
      keep_open = true,
      run = combine,
    },
    {
      "Pause Clipboard History…",
      icon = "symbol:pause.circle",
      keywords = { "resume", "private" },
      run = pause,
      state = function()
        if os.time() < paused then return os.date("Paused until %H:%M", paused) end
      end,
    },
    {
      "Clear Recent Clipboard History",
      icon = "symbol:trash",
      subtitle = "Keep pinned items",
      run = function() clear(true) end,
    },
    {
      "Clear Clipboard History",
      icon = "symbol:trash",
      subtitle = "Remove recent and pinned items",
      run = function() clear(false) end,
    },
    { "Current Copied Content", icon = "symbol:doc.on.clipboard", run = current },
  },
  bar = not zwei.headless and require("zwei.pkg").feature_enabled("clipmenu") and menu.bar or nil,
  setup = function()
    built = nil
    if expiry then expiry:stop() end
    menu.on_load(function(h)
      for _, list in ipairs { h.items, h.pinned } do
        for _, e in ipairs(list) do
          if zwei.url._verification(e.text) then e.concealed = true end
        end
      end
      trim(h)
    end)
    expiry = zwei.opt.clipboard.keep > 0 and zwei.timer.after(3, history) or nil
    for _, key in ipairs { "limit", "keep", "max_size" } do
      zwei.option.watch("clipboard." .. key, expire)
    end
  end,
  events = { ["clip.change"] = remember, ["sys.wake"] = expire, ["sys.clock"] = expire },
}
