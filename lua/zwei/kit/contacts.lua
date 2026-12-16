local u = require("zwei.kit").util

local ID <const> = "com.apple.AddressBook"

local SEARCH <const> = [[
var app = Application("com.apple.AddressBook");
var hits = app.people.whose({ name: { _contains: argv[0] } });
var names = hits.name(), ids = hits.id(), orgs = hits.organization();
var out = [];
for (var i = 0; i < names.length && i < 40; i++) {
  var p = hits[i];
  out.push({ name: names[i], id: ids[i], org: orgs[i] || "", emails: p.emails.value(), phones: p.phones.value() });
}
return out;]]

local ME <const> = [[
var p = Application("com.apple.AddressBook").myCard();
if (!p) return null;
return { name: p.name(), id: p.id(), org: p.organization() || "", emails: p.emails.value(), phones: p.phones.value() };]]

local function search(q) return u.jxa(SEARCH, q) or {} end

local function address(q, field)
  local matches = search(q)
  if #matches == 0 then error("No contact matches " .. q, 0) end
  if #matches > 1 or #matches[1][field] > 1 then error("Choose an address in Search Contacts", 0) end
  return matches[1][field][1] or error("No matching address on this contact", 0)
end

local function show(id) u.open(ID, "addressbook://" .. id) end

return {
  name = "contacts",
  title = "Contacts",
  app = ID,
  summary = "Look up people, emails and numbers",
  actions = {
    { "show", "Show Contact", params = { { "id", "string", "Contact ID" } }, run = function(p) show(p.id) end },
    { "me", "My Card", returns = "{name, id, org, emails, phones}", run = function() return u.jxa(ME) end },
    {
      "email",
      "Email Address",
      params = { { "name", "string" } },
      returns = "unique matching email",
      run = function(p) return address(p.name, "emails") end,
    },
    {
      "phone",
      "Phone Number",
      params = { { "name", "string" } },
      returns = "unique matching phone",
      run = function(p) return address(p.name, "phones") end,
    },
  },
  sources = {
    {
      "search",
      "Search Contacts",
      params = { { "query", "string" } },
      returns = "{name, id, org, emails, phones}",
      run = function(p) return search(p.query) end,
      item = function(c)
        local detail = c.emails[1] or c.phones[1] or c.org
        local acts = {}
        for _, e in ipairs(c.emails) do
          acts[#acts + 1] = {
            "Email " .. e,
            icon = "symbol:envelope",
            run = function() zwei.kit.run("mail", "compose", { to = e }) end,
          }
          acts[#acts + 1] = { "Copy " .. e, icon = "symbol:envelope", run = function() zwei.clip.set(e) end }
        end
        for _, ph in ipairs(c.phones) do
          acts[#acts + 1] = {
            "Message " .. ph,
            icon = "symbol:message",
            run = function() zwei.kit.run("messages", "compose", { to = ph }) end,
          }
          acts[#acts + 1] = { "Copy " .. ph, icon = "symbol:phone", run = function() zwei.clip.set(ph) end }
        end
        return {
          id = c.id,
          title = c.name,
          subtitle = detail,
          icon = "symbol:person.crop.circle",
          run = function() show(c.id) end,
          actions = acts,
        }
      end,
    },
  },
}
