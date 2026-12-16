local u = require("zwei.kit").util

local ID <const> = "com.apple.mail"

local COMPOSE <const> = [[
on run argv
  tell application id "com.apple.mail"
    set m to make new outgoing message with properties {subject:(item 2 of argv), content:(item 3 of argv), visible:((item 4 of argv) is not "true")}
    repeat with r in paragraphs of (item 1 of argv)
      if (r as text) is not "" then
        tell m to make new to recipient at end of to recipients with properties {address:(r as text)}
      end if
    end repeat
    if (item 4 of argv) is "true" then
      send m
    else
      activate
    end if
  end tell
end run]]

local MESSAGES <const> = u.DATE
  .. [[
on run argv
  set n to (item 1 of argv) as integer
  set q to item 2 of argv
  set base to my mkdate("2001 01 01 43200")
  set US to character id 31
  set RS to character id 30
  set out to ""
  tell application id "com.apple.mail"
    if q is "" then
      set c to count of messages of inbox
      if c < n then set n to c
      if n is 0 then return ""
      set found to messages 1 thru n of inbox
    else
      set found to (messages of inbox whose subject contains q or sender contains q)
    end if
    set i to 0
    repeat with m in found
      set i to i + 1
      if i > n then exit repeat
      set out to out & (subject of m) & US & (sender of m) & US & ((date received of m) - base) & US & (message id of m) & US & (read status of m) & RS
    end repeat
  end tell
  return out
end run]]

local function messages(n, q)
  if n < 1 then return {} end
  local base = os.time { year = 2001, month = 1, day = 1, hour = 12 }
  local rows = u.rows(u.osa(MESSAGES, n, q or ""), { "subject", "sender", "date", "id", "read" })
  for _, r in ipairs(rows) do
    r.date = base + math.floor(tonumber(r.date) or 0)
    r.read = r.read == "true"
  end
  return rows
end

local function show(id) u.open(ID, "message://%3C" .. zwei.url.encode(id) .. "%3E") end

local function message(m)
  return {
    id = m.id,
    title = m.subject ~= "" and m.subject or "(no subject)",
    subtitle = m.sender .. " · " .. zwei.time.ago(m.date),
    icon = m.read and "symbol:envelope.open" or "symbol:envelope.badge",
    run = function() show(m.id) end,
    actions = {
      {
        "Copy Link",
        icon = "symbol:link",
        run = function() zwei.clip.set("message://%3C" .. zwei.url.encode(m.id) .. "%3E") end,
      },
    },
  }
end

local RECIPIENTS <const> = { "to", "string", hint = "one or more addresses, comma separated" }

local function recipients(s) return (s:gsub("%s*[,;]%s*", "\n")) end

return {
  name = "mail",
  title = "Mail",
  app = ID,
  summary = "Compose, send, check and browse the inbox",
  actions = {
    {
      "compose",
      "New Message",
      params = { RECIPIENTS, { "subject", "string", opt = true }, { "body", "string", opt = true } },
      run = function(p) u.osa(COMPOSE, recipients(p.to), p.subject or "", p.body or "", "false") end,
    },
    {
      "send",
      "Send Message",
      params = { RECIPIENTS, { "subject", "string" }, { "body", "string" } },
      summary = "Sends immediately without showing a window",
      confirm = function(p)
        return "Send “" .. zwei.str.oneline(p.subject, 60) .. "” to " .. zwei.str.oneline(p.to, 80) .. "?"
      end,
      run = function(p) u.osa(COMPOSE, recipients(p.to), p.subject, p.body, "true") end,
    },
    {
      "unread",
      "Unread Count",
      returns = "number of unread inbox messages",
      run = function() return tonumber(u.osa('tell application id "com.apple.mail" to return unread count of inbox')) end,
    },
    {
      "check",
      "Check for New Mail",
      run = function() u.osa('tell application id "com.apple.mail" to check for new mail') end,
    },
    { "show", "Show Message", params = { { "id", "string", "Message-ID" } }, run = function(p) show(p.id) end },
  },
  sources = {
    {
      "inbox",
      "Inbox",
      params = { { "count", "number", default = 30 } },
      returns = "{subject, sender, date, id, read}",
      ttl = 60,
      run = function(p) return messages(math.floor(p.count)) end,
      item = message,
    },
    {
      "search",
      "Search Inbox",
      params = { { "query", "string" } },
      returns = "{subject, sender, date, id, read}",
      run = function(p) return messages(50, p.query) end,
      item = message,
    },
  },
}
