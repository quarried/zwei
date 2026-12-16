local M = {}
local function email(s) return s:match("^[^%s@,;]+@[^%s@,;]+%.[^%s@,;]+$") end
local function phone(s)
  local digits = s:gsub("%D", "")
  return #digits >= 7 and #digits <= 15 and s:match("^%+?[%d%s%-%(%)%.]+$")
end

function M.parse(S, m)
  local mail = m.spec.id == "email"
  local who = S.to
  local split = who:find(":%s+")
  if split and not S.text and not S.body and not S.subject then
    S[mail and "subject" or "text"] = zwei.str.trim(who:sub(split + 1))
    who = who:sub(1, split - 1)
  end
  local first, rest = who:match("^(%S+)%s+(.+)$")
  if first and email(first) and not S.text and not S.subject and not S.body then
    S[mail and "subject" or "text"], who = rest, first
  elseif not mail and not S.text and not phone(who) then
    local number, text = who:match("^(%+?[%d%s%-%(%)%.]+%d)%s+(.+)$")
    if number and phone(number) then
      S.text, who = text, number
    end
  end
  S.to = zwei.str.trim(who)
  if email(S.to) or not mail and phone(S.to) then
    S.literal = true
  elseif S.to == "" or S.to:find("[@,;:%d]") then
    return false
  end
  return true
end

function M.draft(S, m)
  local mail = m.spec.id == "email"
  local p = zwei.tbl.copy(m.plan.params)
  if not S.literal then
    local ok, contacts = pcall(zwei.kit.run, "contacts", "search", { query = S.to })
    if not ok then return zwei.fail("Check Contacts access and try again · " .. zwei._task.plain(contacts)) end
    local rows = {}
    for _, c in ipairs(contacts) do
      local function add(address)
        rows[#rows + 1] = {
          title = c.name,
          subtitle = address .. (c.org ~= "" and " · " .. c.org or ""),
          id = c.id .. ":" .. address,
          value = address,
          icon = "symbol:person.crop.circle",
        }
      end
      if not mail then
        for _, ph in ipairs(c.phones) do
          add(ph)
        end
      end
      for _, e in ipairs(c.emails) do
        add(e)
      end
    end
    if #rows == 0 then
      return zwei.fail("No matching address. Enter the recipient directly or separate the message with “saying”.")
    end
    if #rows == 1 and rows[1].title:lower() == S.to:lower() then
      p.to = rows[1].value
    else
      local choice = zwei.pick(rows, { title = mail and "Choose Email Address" or "Choose Recipient" })
      if not choice then return false end
      p.to = choice.value
    end
  end
  return zwei.kit.run(m.plan.kit, "compose", p)
end

return M
