local u = require("zwei.kit").util

local ID <const> = "com.apple.Notes"

local ADD <const> = [[
on run argv
  tell application id "com.apple.Notes"
    if (item 2 of argv) is "" then
      set f to default folder of default account
    else
      set f to first folder whose name is (item 2 of argv)
    end if
    set n to make new note at f with properties {body:(item 1 of argv)}
    return id of n
  end tell
end run]]

local APPEND <const> = [[
on run argv
  tell application id "com.apple.Notes"
    set n to note id (item 1 of argv)
    set body of n to (body of n) & (item 2 of argv)
  end tell
end run]]

local SHOW <const> = [[
on run argv
  tell application id "com.apple.Notes"
    show note id (item 1 of argv)
    activate
  end tell
end run]]

local READ <const> = [[
on run argv
  tell application id "com.apple.Notes" to return plaintext of note id (item 1 of argv)
end run]]

local LIST <const> = [[
var app = Application("com.apple.Notes");
var q = argv[0], notes = q ? app.notes.whose({ _or: [{ name: { _contains: q } }, { plaintext: { _contains: q } }] })
                           : app.notes;
var names = notes.name(), ids = notes.id(), dates = notes.modificationDate(), folders = notes.container.name();
var out = [];
for (var i = 0; i < names.length; i++) {
  out.push({ title: names[i], id: ids[i], folder: folders[i], modified: dates[i] ? dates[i].getTime() / 1000 : 0 });
}
out.sort(function (a, b) { return b.modified - a.modified; });
return out.slice(0, 300);]]

local FOLDERS <const> = [[
var app = Application("com.apple.Notes");
var out = [];
app.accounts().forEach(function (a) {
  var acct = a.name(), names = a.folders.name(), ids = a.folders.id();
  for (var i = 0; i < names.length; i++) out.push({ name: names[i], id: ids[i], account: acct });
});
return out;]]

local function html(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end

local function body(title, text)
  local out = { "<div><h1>" .. html(title) .. "</h1></div>" }
  for line in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do
    out[#out + 1] = "<div>" .. (line == "" and "<br>" or html(line)) .. "</div>"
  end
  if not text or text == "" then out[#out] = nil end
  return table.concat(out)
end

local function note(n)
  return {
    title = n.title,
    subtitle = n.folder .. " · " .. zwei.time.ago(math.floor(n.modified)),
    icon = "symbol:note.text",
    run = function() u.osa(SHOW, n.id) end,
    preview = function() return { text = u.osa(READ, n.id) } end,
    actions = {
      {
        "Copy Text",
        key = "cmd+c",
        icon = "symbol:doc.on.doc",
        run = function() zwei.clip.set(u.osa(READ, n.id)) end,
      },
    },
  }
end

return {
  name = "notes",
  title = "Notes",
  app = ID,
  summary = "Create, search, read and append to notes",
  actions = {
    {
      "add",
      "New Note",
      params = { { "title", "string" }, { "body", "string", opt = true }, { "folder", "string", opt = true } },
      returns = "note id",
      run = function(p) return u.osa(ADD, body(p.title, p.body), p.folder or "") end,
    },
    {
      "append",
      "Append to Note",
      params = { { "id", "string", "Note ID" }, { "text", "string" } },
      run = function(p) u.osa(APPEND, p.id, "<div>" .. html(p.text) .. "</div>") end,
    },
    { "show", "Show Note", params = { { "id", "string", "Note ID" } }, run = function(p) u.osa(SHOW, p.id) end },
    {
      "read",
      "Read Note",
      params = { { "id", "string", "Note ID" } },
      returns = "plain text",
      run = function(p) return u.osa(READ, p.id) end,
    },
  },
  sources = {
    {
      "notes",
      "Notes",
      returns = "{title, id, folder, modified}",
      ttl = 30,
      run = function() return u.jxa(LIST) or {} end,
      item = note,
    },
    {
      "search",
      "Search Notes",
      params = { { "query", "string" } },
      returns = "{title, id, folder, modified}",
      run = function(p) return u.jxa(LIST, p.query) or {} end,
      item = note,
    },
    {
      "folders",
      "Folders",
      returns = "{name, id, account}",
      ttl = 120,
      run = function() return u.jxa(FOLDERS) or {} end,
      item = function(f) return { title = f.name, subtitle = f.account, icon = "symbol:folder" } end,
    },
  },
}
