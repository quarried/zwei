local NAME <const> = "example_text_inspector"
local ICON <const> = "symbol:text.magnifyingglass"

local function query(text)
  local words = #zwei.str.extract(text, "words")
  local characters = utf8.len(text)
  local report = string.format("%d words · %d %s", words, characters or #text, characters and "characters" or "bytes")
  return {
    {
      id = "report",
      title = report,
      subtitle = "Copy text counts",
      text = report,
      icon = ICON,
      action = "Copy",
      run = function() zwei.clip.set(report) end,
    },
  }
end

---@type zwei.Package
return {
  name = NAME,
  title = "Text Inspector",
  icon = ICON,
  commands = {
    {
      "Inspect Text",
      icon = ICON,
      view = { title = "Text Inspector", placeholder = "Type or paste text", source = NAME .. ".text" },
    },
  },
  sources = {
    {
      name = NAME .. ".text",
      title = "Text Inspector",
      icon = ICON,
      prefix = "inspect",
      min_query = 1,
      frecency = false,
      query = query,
    },
  },
}
