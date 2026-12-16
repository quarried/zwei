local NAME <const> = "example_snippet_shelf"
local ICON <const> = "symbol:text.quote"

local function snippets()
  local out = {}
  for title, text in pairs(zwei.opt[NAME].snippets) do
    out[#out + 1] = {
      id = title,
      title = title,
      text = text,
      icon = ICON,
      action = "Copy",
      preview = zwei.preview.text(text),
      run = function() zwei.clip.set(text) end,
      actions = {
        {
          "Paste",
          key = "cmd+enter",
          run = function()
            zwei.hide()
            zwei.clip.paste(text)
          end,
        },
      },
    }
  end
  table.sort(out, function(a, b) return a.title < b.title end)
  return out
end

---@type zwei.Package
return {
  name = NAME,
  title = "Snippet Shelf",
  icon = ICON,
  options = {
    {
      "snippets",
      {
        ["Follow-up"] = "Thanks for the update. What should we check next?",
        ["Meeting agenda"] = "Agenda\n- Decisions\n- Open questions\n- Next steps",
      },
      type = "map",
      title = "Snippets",
    },
  },
  commands = {
    {
      "Browse Snippet Shelf",
      icon = ICON,
      view = { title = "Snippet Shelf", placeholder = "Search snippets", source = NAME .. ".snippets" },
    },
  },
  sources = {
    { name = NAME .. ".snippets", title = "Snippets", icon = ICON, prefix = "snip", items = snippets, ttl = 2 },
  },
}
