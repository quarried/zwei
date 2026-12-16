local u = require("zwei.kit").util

local ID <const> = "com.apple.TextEdit"

local NEW <const> = [[
on run argv
  tell application id "com.apple.TextEdit"
    make new document with properties {text:(item 1 of argv)}
    activate
  end tell
end run]]

local DOCS <const> = [[
var app = Application("com.apple.TextEdit");
if (!app.running()) return [];
return app.documents().map(function (d) { return { name: d.name(), path: d.path() || "" }; });]]

return {
  name = "textedit",
  title = "TextEdit",
  app = ID,
  summary = "New documents and front document text",
  actions = {
    {
      "new",
      "New Document",
      params = { { "text", "string", opt = true } },
      run = function(p) u.osa(NEW, p.text or "") end,
    },
    { "open", "Open File", params = { { "file", "file" } }, run = function(p) u.open(ID, p.file) end },
    {
      "text",
      "Front Document Text",
      returns = "text of the front document",
      run = function()
        if not u.running(ID) then return nil end
        return u.osa(
          'tell application id "com.apple.TextEdit" to if (count of documents) > 0 then return text of front document'
        )
      end,
    },
  },
  sources = {
    {
      "documents",
      "Open Documents",
      returns = "{name, path}",
      ttl = 3,
      run = function() return u.jxa(DOCS) or {} end,
      item = function(d)
        return {
          title = d.name,
          subtitle = d.path ~= "" and zwei.path.short(d.path) or nil,
          file = d.path ~= "" and d.path or nil,
        }
      end,
    },
  },
}
