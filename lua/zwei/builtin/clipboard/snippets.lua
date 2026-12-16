local str, clip = zwei.str, zwei.clip
local ICON <const> = "symbol:text.quote"
local M = {}

local function send(text, paste, label)
  if text == "" then zwei.fail("Enter some text first") end
  if zwei.url._verification(text) then zwei.fail("Use Add Verification Code to Passwords for this link") end
  if not clip.copy(text, { paste = paste, toast = label or "text" }) then
    zwei.fail(paste and "Could not paste. Check Accessibility or use Copy." or "Could not copy the text")
  end
end

local function expand(name, text, verb)
  local fields, seen, values, parts = {}, {}, {}, {}
  local now, pos = os.time(), 1
  for start, left, token, right, after in text:gmatch("()({{?)([^{}]*)(}}?)()") do
    parts[#parts + 1] = text:sub(pos, start - 1)
    pos = after
    if left == "{{" and right == "}}" then
      parts[#parts + 1] = "{" .. token .. "}"
    elseif #left ~= 1 or #right ~= 1 then
      parts[#parts + 1] = text:sub(start, after - 1)
    elseif token == "clip" or token == "selection" or token == "time" or token == "date" then
      if not values[token] then
        if token == "clip" then
          values.clip = clip.safe_text()
          if not values.clip or values.clip == "" then zwei.fail("Copy unprotected text for this snippet") end
        elseif token == "selection" then
          zwei.hide()
          local selected, err = zwei.selection()
          if not selected or not selected.text or selected.text == "" then
            zwei.fail(err or "Select text for this snippet")
          end
          if zwei.url._verification(selected.text) then zwei.fail("Verification links cannot be used in snippets") end
          values.selection = selected.text
        else
          values[token] = zwei.time.stamp(now, token)
        end
      end
      parts[#parts + 1] = values[token]
    else
      local kind, label, rest = token:match("^(%a+):([^|]+)(.*)$")
      if label and (kind == "ask" or (kind == "choice" and #rest > 1)) then
        if not seen[label] then
          local field = { label }
          if kind == "choice" then
            field.choices = str.split(rest:sub(2), "|")
          else
            field[2] = rest:sub(2)
          end
          seen[label] = field
          fields[#fields + 1] = field
        end
        parts[#parts + 1] = seen[label]
      else
        parts[#parts + 1] = text:sub(start, after - 1)
      end
    end
  end
  parts[#parts + 1] = text:sub(pos)
  local answers
  if #fields > 0 then
    answers = zwei.form(fields, { title = name, icon = ICON, ok = verb })
    if not answers then return end
  end
  local bytes = 0
  for i, part in ipairs(parts) do
    if type(part) == "table" then parts[i] = answers[part[1]] end
    bytes = bytes + #parts[i]
    if bytes > 8 << 20 then zwei.fail("Expanded snippet exceeds 8 MiB") end
  end
  return table.concat(parts)
end

local function save(old, before, name, text)
  local all = zwei.opt.clipboard.snippets
  if old and all[old] ~= before then zwei.fail("Snippet changed. Reopen it to edit.") end
  if name and all[name] and name ~= old then zwei.fail("Choose an unused snippet name") end
  if old then all[old] = nil end
  if name then all[name] = text end
  zwei.option.set("clipboard.snippets", all)
end

local function refresh()
  local parent = _zwei_native.view_id()
  if parent then zwei.refresh("view:" .. parent) end
end

function M.editor(text, paste, old, suggestion)
  if zwei.url._verification(text) then zwei.fail("Use Add Verification Code to Passwords for this link") end
  local ui = zwei.ui
  local draft = { name = old or suggestion or "", text = text or "" }
  local shortcut = paste and "cmd+enter" or "cmd+s"
  local function finish()
    if paste then return send(draft.text, true) end
    local name = str.trim(draft.name)
    if name == "" or name:find("%c") or draft.text == "" then zwei.fail("Enter a name and some text") end
    if zwei.url._verification(draft.text) then zwei.fail("Verification links cannot be saved as snippets") end
    save(old, text, name, draft.text)
    zwei.pop()
    refresh()
    zwei.toast("Saved snippet")
  end
  zwei.push {
    title = paste and "Edit Before Paste" or old and "Edit Snippet" or "Save as Snippet",
    icon = ICON,
    size = { 580, 380 },
    shortcuts = { shortcut },
    keypressed = function(_, key)
      if key ~= shortcut then return false end
      zwei._task.act(finish)
    end,
    ui = function()
      local buttons = {
        gap = 8,
        align = "center",
        ui.text {
          paste and "Plain text · ⌘Return to paste" or "{date}  {time}  {clip}  {selection}  {ask:Name}",
          color = "dim",
        },
        ui.spacer { grow = true },
        ui.button { "Cancel", on = function() zwei.pop() end },
      }
      if paste then
        buttons[#buttons + 1] = ui.button {
          "Copy",
          on = function()
            send(draft.text, false)
            zwei.pop()
          end,
        }
      end
      buttons[#buttons + 1] = ui.button { paste and "Paste" or "Save", style = "primary", on = finish }
      return ui.col {
        gap = 12,
        pad = 18,
        align = "fill",
        not paste
          and ui.field { bind = { draft, "name" }, placeholder = "Snippet name", size = "regular", focus = not old },
        ui.card {
          grow = true,
          align = "fill",
          pad = 4,
          ui.editor { bind = { draft, "text" }, grow = true, focus = paste or old ~= nil },
        },
        ui.row(buttons),
      }
    end,
  }
  if not zwei.visible() then zwei.show() end
end

function M.items()
  local out = {}
  for name, text in pairs(zwei.opt.clipboard.snippets) do
    local hidden = zwei.url._verification(text)
    local function use(verb)
      if hidden then
        if zwei.confirm("Add this verification code to Apple Passwords?", { ok = "Open Passwords" }) then
          require("zwei.kit").run("passwords", "otp", { url = hidden })
        end
        return
      end
      local value = expand(name, text, verb)
      if not value then return end
      if zwei.url._verification(value) then zwei.fail("Verification links cannot be used in snippets") end
      if verb == "Review" then return M.editor(value, true) end
      if verb == "New Note" then
        local ok, err = zwei.pkg.run("notes.new", { text = value })
        if not ok then zwei.fail(err) end
        return
      end
      send(value, verb == "Paste", "snippet")
    end
    local delete = {
      "Delete Snippet…",
      key = "cmd+delete",
      icon = "symbol:trash",
      keep_open = true,
      run = function()
        if zwei.confirm("Delete “" .. name .. "”?", { ok = "Delete", danger = true }) then
          save(name, text)
          refresh()
          zwei.toast("Deleted snippet")
        end
      end,
    }
    out[#out + 1] = {
      title = name,
      subtitle = hidden and "Verification link · hidden" or str.oneline(text, 80),
      icon = ICON,
      action = hidden and "Add to Passwords" or "Paste",
      run = function() use("Paste") end,
      preview = not hidden and { text = text } or nil,
      actions = hidden and { delete }
        or {
          { "Copy Expanded Snippet", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() use("Copy") end },
          {
            "Review Before Pasting…",
            key = "cmd+enter",
            icon = "symbol:eye",
            keep_open = true,
            run = function() use("Review") end,
          },
          { "Copy Template", icon = ICON, run = function() send(text, false, "snippet") end },
          {
            "Edit Snippet…",
            key = "cmd+e",
            icon = "symbol:pencil",
            keep_open = true,
            run = function() M.editor(text, false, name) end,
          },
          {
            "Duplicate Snippet…",
            key = "cmd+d",
            icon = "symbol:plus.square.on.square",
            keep_open = true,
            run = function() M.editor(text, false, nil, name .. " copy") end,
          },
          delete,
          { "Edit Snippets…", icon = "symbol:gearshape", run = function() zwei.settings.open("clipboard") end },
          zwei.pkg.enabled("notes") and {
            "Use in Quick Note…",
            icon = "symbol:note.text",
            keep_open = true,
            run = function() use("New Note") end,
          } or nil,
        },
    }
  end
  table.sort(out, function(a, b) return a.title < b.title end)
  return out
end

return M
