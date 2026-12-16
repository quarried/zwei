local M = {}

local function verification(p) return zwei.url._verification(p.url) or zwei.url._verification(p.text) end

local function password_action(url)
  if not zwei.pkg.enabled("passwords") then return end
  return {
    title = "Add Verification Code to Passwords",
    icon = "symbol:key",
    run = function() zwei.kit.run("passwords", "otp", { url = url }) end,
  }
end

local function kinds(p)
  local k = {}
  if p.files and #p.files > 0 then k.files = true end
  if p.text and p.text ~= "" then k.text = true end
  if p.url then k.url = true end
  if p.image then k.image = true end
  return k
end

function M.summary(p)
  if verification(p) then return "Verification Code" end
  if p.files and #p.files > 0 then return #p.files == 1 and zwei.path.base(p.files[1]) or (#p.files .. " files") end
  if p.url then return p.url end
  return zwei.str.truncate((p.text or ""):gsub("%s+", " "), 40)
end

local function normalize(p)
  p = zwei.tbl.copy(p or {})
  if p.file and (not p.files or #p.files == 0) then p.files = { p.file } end
  if not p.url and p.text then
    local text = zwei.str.trim(p.text)
    if zwei.url.is(text) then p.url = zwei.url.full(text) end
  end
  return p
end

local function accepts(a, p, have)
  for _, k in ipairs(a.accepts or {}) do
    if have[k] then
      if not a.when then return true end
      local ok, shown = pcall(a.when, p)
      return ok and shown
    end
  end
end

function M.actions(p)
  p = normalize(p)
  local private = verification(p)
  if private then return { password_action(private) } end
  local have = kinds(p)
  local out = {}
  local pkg = require("zwei.pkg")
  for _, a in ipairs(pkg.actions) do
    if accepts(a, p, have) then
      local title = a[1] or a.title
      local item = {
        title = title,
        icon = a.icon,
        subtitle = a.subtitle,
        id = "action." .. (a.pkg or "") .. "." .. title,
        run = function()
          if pkg._action_gate(a) then return a.run(p) end
          return false
        end,
      }
      local allowed, why, fix = pkg._action_gate(a)
      if not allowed then pkg._block(item, why or "Unavailable", fix) end
      out[#out + 1] = item
    end
  end
  return out
end

function M.open(payload)
  local p = normalize(payload)
  local title = M.summary(p)
  local icon = p.files and "symbol:doc.on.doc" or "symbol:wand.and.stars"
  if title == "" then title = p.image and "Image" or "Actions" end
  local hidden = not zwei.visible()
  zwei.push {
    title = title,
    placeholder = "Search actions",
    icon = icon,
    items = function() return M.actions(p) end,
    empty = { icon = "wand.and.stars", title = "No Actions", subtitle = "No actions are available for this item." },
  }
  if hidden then zwei.show() end
end

local request = 0
local function invalidate() request = request + 1 end
zwei.on("zwei.show", invalidate)
zwei.on("zwei.hide", invalidate)

function M.selection()
  if zwei.visible() then zwei.hide() end
  invalidate()
  local current = request
  local p, why = zwei.selection()
  if current ~= request or zwei.visible() then return end
  if p then
    M.open(p)
  else
    zwei.toast(why or "No text or files selected", { kind = "warn" })
  end
end

function M._result_action(p)
  p = normalize(p)
  local private = verification(p)
  if private then return password_action(private) end
  local have = kinds(p)
  for _, a in ipairs(require("zwei.pkg").actions) do
    if accepts(a, p, have) then
      return {
        "Universal Actions…",
        key = "cmd+shift+k",
        icon = "symbol:wand.and.stars",
        run = function() M.open(p) end,
      }
    end
  end
end

function M.drop(p)
  local was_visible = zwei.visible()
  M.open(p)
  if was_visible then zwei.show() end
end

return M
