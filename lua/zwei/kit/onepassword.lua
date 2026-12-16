local u = require("zwei.kit").util

local ID <const> = "com.1password.1password"
local ICONS <const> = {
  LOGIN = "symbol:key",
  PASSWORD = "symbol:key",
  CREDIT_CARD = "symbol:creditcard",
  SECURE_NOTE = "symbol:note.text",
  IDENTITY = "symbol:person.text.rectangle",
  API_CREDENTIAL = "symbol:curlybraces",
  SSH_KEY = "symbol:terminal",
  SERVER = "symbol:server.rack",
  DATABASE = "symbol:cylinder",
  WIRELESS_ROUTER = "symbol:wifi",
}
local accounts <const> = setmetatable({}, { __mode = "k" })

local function op(args)
  table.insert(args, 1, "op")
  local ok, r = pcall(zwei.proc.run, args, { timeout = 30 })
  if not ok or not r then zwei.fail("Check that the 1Password CLI is installed") end
  if not r.ok then
    local message = (r.stderr or ""):lower()
    if message:find("cancel") or message:find("denied") then zwei.fail("1Password request cancelled") end
    if r.timed_out or message:find("timed out") or message:find("timeout") then
      zwei.fail("1Password timed out. Try again.")
    end
    if message:find("locked") or message:find("sign in") then zwei.fail("Unlock 1Password and try again") end
    zwei.fail("Check access to the item and enable CLI integration in 1Password › Settings › Developer")
  end
  return (r.stdout:gsub("\n$", ""))
end

local function secret(it, what, paste)
  if zwei.headless then zwei.fail("Use the Zwei app to copy a secret") end
  local function problem(message) zwei.toast(message, { kind = "error", icon = "symbol:key" }) end
  zwei.go(function()
    local target
    if paste then
      zwei.hide()
      target = zwei.clip._target()
      if not target then
        return problem("Focus the password field and allow Zwei in Accessibility, or use Copy Password")
      end
    end
    local args = { "item", "get", it.id }
    if what == "one-time code" then
      args[4] = "--otp"
    else
      args[4], args[5], args[6] = "--fields", "label=" .. what, "--reveal"
    end
    if accounts[it] then args[#args + 1] = "--account=" .. accounts[it] end
    if it.vault and it.vault.id then args[#args + 1] = "--vault=" .. it.vault.id end
    local ok, v = pcall(op, args)
    if not ok then return problem(v) end
    if v == "" then return problem("This item has no " .. what) end
    if
      not zwei.clip.copy(v, {
        concealed = true,
        clear = tonumber(zwei.option.get("passwords.clear_after", 30)),
        paste = paste,
        _target = target,
        toast = what,
        icon = "symbol:key",
      })
    then
      problem(
        paste and "Paste cancelled. Check the focused field and clipboard, or use Copy Password."
          or "Could not copy " .. what
      )
    end
  end)
end

local function open_item(it)
  local account = accounts[it]
  if not account then return u.open(ID) end
  zwei.open(zwei.url.build("onepassword://view-item/", { a = account, v = (it.vault or {}).id, i = it.id }))
end

local function join(...)
  local out = {}
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if v and v ~= "" then out[#out + 1] = v end
  end
  return table.concat(out, " · ")
end

local function website(it)
  local first
  for _, link in ipairs(type(it.urls) == "table" and it.urls or {}) do
    local href = type(link) == "table" and link.href
    if type(href) == "string" and href:match("^https?://[^%s/]+") then
      if link.primary then return href end
      first = first or href
    end
  end
  return first
end

return {
  name = "onepassword",
  title = "1Password",
  app = ID,
  cli = "op",
  url = "https://developer.1password.com/docs/cli/get-started/",
  summary = "Items, passwords and codes through the op CLI",
  actions = {
    { "open", "Open 1Password", run = function() u.open(ID) end },
    {
      "get",
      "Get Field",
      needs = "cli:op",
      secret = true,
      returns = "field value",
      params = { { "item", "string", hint = "name or id" }, { "field", "string", default = "password" } },
      run = function(p) return op { "item", "get", p.item, "--fields", "label=" .. p.field, "--reveal" } end,
    },
    {
      "otp",
      "One-Time Code",
      needs = "cli:op",
      secret = true,
      params = { { "item", "string" } },
      returns = "current code",
      run = function(p) return op { "item", "get", p.item, "--otp" } end,
    },
    {
      "read",
      "Read Reference",
      needs = "cli:op",
      secret = true,
      params = { { "ref", "string", "Reference", hint = "op://vault/item/field" } },
      returns = "secret value",
      run = function(p) return op { "read", p.ref } end,
    },
  },
  sources = {
    {
      "items",
      "Items",
      needs = "cli:op",
      params = { { "vault", "string", opt = true } },
      returns = "{id, title, category, vault, urls}",
      ttl = 300,
      run = function(p)
        local me = zwei.json.decode(op { "whoami", "--format", "json" })
        local account = type(me) == "table" and me.account_uuid
        if type(account) ~= "string" or account == "" then account = nil end
        local args = { "item", "list", "--format", "json" }
        if account then args[#args + 1] = "--account=" .. account end
        if p.vault then args[#args + 1] = "--vault=" .. p.vault end
        local rows = zwei.json.decode(op(args))
        if type(rows) ~= "table" then zwei.fail("Could not read items. Check the 1Password CLI version.") end
        for _, row in ipairs(rows) do
          if type(row) ~= "table" or type(row.id) ~= "string" then
            zwei.fail("Could not read the 1Password item list")
          end
          if type(row.vault) ~= "table" then row.vault = nil end
          accounts[row] = account
        end
        return rows
      end,
      item = function(it)
        local user = it.category == "LOGIN"
          and type(it.additional_information) == "string"
          and it.additional_information
        local url = website(it)
        local login = it.category == "LOGIN" or it.category == "PASSWORD"
        local function show() open_item(it) end
        local actions = {
          { "Open in 1Password", key = "cmd+shift+o", icon = "symbol:lock.open", run = show },
        }
        if login then
          actions[#actions + 1] = {
            "Paste Password",
            key = "cmd+enter",
            icon = "symbol:doc.on.clipboard",
            run = function() secret(it, "password", true) end,
          }
        end
        if it.category == "LOGIN" then
          actions[#actions + 1] = {
            "Copy Username",
            key = "cmd+u",
            icon = "symbol:person",
            run = function() secret(it, "username") end,
          }
          actions[#actions + 1] = {
            "Copy One-Time Code",
            key = "cmd+o",
            icon = "symbol:clock",
            run = function() secret(it, "one-time code") end,
          }
          actions[#actions + 1] = {
            "Paste Username",
            key = "cmd+shift+u",
            icon = "symbol:person",
            run = function() secret(it, "username", true) end,
          }
          actions[#actions + 1] = {
            "Paste One-Time Code",
            key = "cmd+shift+enter",
            icon = "symbol:clock",
            run = function() secret(it, "one-time code", true) end,
          }
        end
        if url then
          actions[#actions + 1] =
            { "Open Website", key = "cmd+l", icon = "symbol:safari", run = function() zwei.open(url) end }
        end
        return {
          title = it.title,
          subtitle = join(login and user, (it.vault or {}).name),
          icon = ICONS[it.category] or "symbol:key",
          id = "1password." .. it.id,
          keywords = { url or "", login and user or "" },
          action = login and "Copy Password" or "Open in 1Password",
          run = login and function() secret(it, "password") end or show,
          actions = actions,
        }
      end,
    },
  },
}
