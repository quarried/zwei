local M = {}
local icon <const> = "symbol:book"

function M.copy(word)
  local text = zwei._task.call(function(done) _zwei_native.host_async("text.definition", { word = word }, done) end)
  if not text then zwei.fail("No local definition. Open Dictionary to try other sources.") end
  return zwei.clip.copy(text, { toast = "definition" })
end

local function query(text)
  local word = zwei.str.trim(text)
  if word == "" or #word > 512 then return {} end
  return {
    {
      title = word,
      subtitle = "Dictionary",
      icon = icon,
      action = "Open Dictionary",
      preview = zwei.preview.dictionary(word, { title = word, icon = icon }),
      run = function() return zwei.open("dict://" .. zwei.url.encode(word)) end,
      actions = {
        { "Copy Definition", icon = "symbol:doc.on.doc", key = "cmd+c", run = function() return M.copy(word) end },
        {
          "Copy Word",
          icon = "symbol:textformat",
          key = "cmd+shift+c",
          run = function() return zwei.clip.copy(word) end,
        },
      },
    },
  }
end

function M.show(word)
  zwei.push {
    title = "Define Word",
    placeholder = "Enter a word or phrase",
    icon = icon,
    text = word,
    query = query,
    empty = { title = "Enter a word or short phrase", icon = "book" },
  }
end

return M
