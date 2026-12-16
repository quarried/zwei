local str, time, clip = zwei.str, zwei.time, zwei.clip

local prepare
local function history()
  local h = zwei.store("clipboard", { items = {}, pinned = {} })
  if prepare then
    local fn = prepare
    prepare = nil
    fn(h)
  end
  return h
end

local function short(text) return str.oneline(text, 42) end

local function files_of(e)
  if e.kind ~= "file" then return nil end
  if e.files and #e.files > 0 then return e.files end
  if e.file then return { e.file } end
end

local function checked(e, ordinary)
  if ordinary and e.concealed then zwei.fail("Clipboard content is protected") end
  local h = history()
  for _, list in ipairs { h.pinned, h.items } do
    for _, item in ipairs(list) do
      if e == item then return e.text end
    end
  end
  zwei.fail("This item is no longer in clipboard history")
end

local function unique()
  local text, files = {}, {}
  return function(e)
    local paths = files_of(e)
    local seen, value = paths and files or text, paths and table.concat(paths, "\0") or e.text
    if seen[value] then return false end
    seen[value] = true
    return true
  end
end

local function send(e, paste, plain, quiet)
  checked(e)
  local files = not plain and files_of(e)
  local value = files and { files = files } or (plain and { text = e.text, plain = true } or e.text)
  local opts = { paste = paste, toast = files and "files" or nil }
  if e.concealed then
    opts.concealed, opts.toast = true, "concealed item"
    opts.clear = zwei.option.get("passwords.clear_after", 30)
    if paste then
      zwei.hide()
      opts._target = zwei.clip._target()
      if not opts._target then zwei.fail("Focus the destination field or use Copy") end
      value = e.text
    end
  end
  if quiet then opts.toast = false end
  if not clip.copy(value, opts) then
    zwei.fail(
      paste and "Could not paste. Check Accessibility and the focused app, or use Copy." or "Could not copy this item"
    )
  end
end

local function entry(e, i)
  local files = not e.concealed and files_of(e)
  return {
    e.concealed and "Concealed item" or short(e.text),
    key = i and i <= 9 and ("cmd+" .. i) or nil,
    detail = (e.app or "") .. " · " .. time.ago(e.at),
    icon = files and ("file:" .. files[1]) or nil,
    run = function() send(e, false) end,
  }
end

return {
  files_of = files_of,
  unique = unique,
  send = send,
  checked = checked,
  history = history,
  on_load = function(fn) prepare = fn end,
  options = {
    { "count", 12, key = "clipmenu.count", min = 3, max = 40, title = "Items in Menu" },
    { "clipmenu", false, key = "bar.clipmenu", title = "Clipboard Menu", type = "bool", group = "Items", order = 50 },
  },
  bar = {
    id = "clipmenu",
    name = "Clipboard Menu",
    order = 50,
    default = false,
    icon = "symbol:list.clipboard",
    tooltip = "Clipboard History",
    opts = { "clipmenu" },
    menu = function()
      local h = history()
      local out, fresh, n = {}, unique(), 0
      if #h.pinned > 0 then
        out[#out + 1] = { header = "Pinned" }
        for _, e in ipairs(h.pinned) do
          if fresh(e) then out[#out + 1] = entry(e) end
        end
      end
      for _, e in ipairs(h.items) do
        if fresh(e) then
          if n == 0 then out[#out + 1] = { header = "Recent" } end
          n = n + 1
          out[#out + 1] = entry(e, n)
          if n == zwei.opt.clipmenu.count then break end
        end
      end
      if #out == 0 then out[1] = { "No clipboard history", disabled = "History is empty" } end
      out[#out + 1] = "-"
      out[#out + 1] = {
        "Current Copied Content",
        icon = "symbol:doc.on.clipboard",
        run = function() zwei.pkg.run("clipboard.current_copied_content") end,
      }
      out[#out + 1] = {
        "Open Clipboard History",
        icon = "symbol:magnifyingglass",
        key = "cmd+f",
        run = function() zwei.pkg.run("Clipboard History") end,
      }
      out[#out + 1] = {
        "Pause or Resume…",
        icon = "symbol:pause.circle",
        run = function() zwei.pkg.run("clipboard.pause_clipboard_history") end,
      }
      if n > 0 and #h.pinned > 0 then
        out[#out + 1] = {
          "Clear Recent, Keep Pins…",
          icon = "symbol:pin",
          run = function() zwei.pkg.run("clipboard.clear_recent_clipboard_history") end,
        }
      end
      out[#out + 1] =
        { "Clear History…", icon = "symbol:trash", run = function() zwei.pkg.run("Clear Clipboard History") end }
      return out
    end,
  },
}
