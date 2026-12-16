local N <const> = _zwei_native

local M = {}

function M.get(kind)
  if zwei.headless then
    if kind and kind ~= "text" and kind ~= "url" then return nil end
    local r <const> = N.proc_run_sync({ "pbpaste" }, {})
    if r.ok and (kind ~= "url" or r.stdout:match("^%a[%w+.-]*:")) then return r.stdout end
    return nil
  end
  return N.host("clip.get", { kind = kind or "text" })
end

function M.protected()
  return zwei.headless or N.host("clip.protected", { ignore = zwei.option.get("clipboard.ignore_apps") }) ~= false
end

local function read(otp)
  if zwei.headless then return nil end
  return N.host("clip.read", { ignore = zwei.option.get("clipboard.ignore_apps"), otp = otp })
end

function M.safe_text() return read(false) end
function M._otp() return read(true) end

function M._target()
  if not zwei.headless then return zwei.win._host("clip.target", {}) end
end

function M.set(value, o)
  local clear = o and tonumber(o.clear)
  if value == nil or o and o.clear ~= nil and not (clear and clear >= 0 and clear < math.huge) then return false end
  if zwei.headless then
    if o and (o.concealed or o.transient or (clear and clear > 0)) then return false end
    if type(value) == "table" and value.image then
      local s = "set the clipboard to (read (POSIX file "
        .. zwei.str.applescript(N.expand(value.image))
        .. ") as «class PNGf»)"
      return N.proc_run_sync({ "osascript", "-e", s }, {}).ok
    end
    if type(value) == "table" and type(value.text) ~= "string" then return false end
    return N.proc_run_sync({ "pbcopy" }, { stdin = tostring(type(value) == "table" and value.text or value) }).ok
  end
  local a = type(value) == "table" and zwei.tbl.copy(value) or { text = tostring(value) }
  a.transient = o and o.transient or false
  a.concealed = o and o.concealed or false
  a.clear = clear
  return N.host("clip.set", a)
end

function M.paste(value, o)
  if zwei.headless then return false end
  if value ~= nil and not M.set(value, o) then return false end
  return zwei.win._host("clip.paste", { change = M.count() }) == true
end

function M.copy(value, o)
  o = o or {}
  if o.paste and zwei.headless then return false end
  if o.paste and o._target then
    return zwei.win._host(
      "clip.secret",
      { target = o._target, text = value, transient = true, concealed = true, clear = o.clear }
    ) == true
  end
  local ok = M.set(value, { concealed = o.concealed, transient = o.concealed, clear = o.clear })
  if not ok then return false end
  if o.paste then
    local change <const> = M.count()
    zwei.hide()
    return zwei.win._host("clip.paste", { change = change }) == true
  end
  if o.toast ~= false then
    local what = o.toast
      or zwei.str.oneline(type(value) == "table" and (value.text or value.file or "") or tostring(value), 60)
    if o.concealed and not o.toast then what = "password" end
    zwei.toast(
      "Copied " .. what .. (o.clear and o.clear > 0 and (" · clears in " .. zwei.time.fmt(o.clear, "hm")) or ""),
      { icon = o.icon or "symbol:doc.on.doc" }
    )
  end
  return ok
end

function M.files() return N.host("clip.get", { kind = "files" }) end
function M.image()
  if not zwei.headless then return zwei.win._host("clip.get", { kind = "image" }) end
end
function M.types() return N.host("clip.types", {}) or {} end
function M.count() return N.host("clip.count", {}) or 0 end

return M
