local K = require "zwei.kit"
local tm = K.textmate

local ICON <const> = "symbol:text.document"

local function projects() return K.items("textmate", "recent") end

return {
  name = "textmate",
  title = "TextMate",
  icon = ICON,
  order = 67,
  needs = "kit:textmate",
  commands = {
    {
      "TextMate: Recent Projects",
      icon = ICON,
      keywords = { "editor", "mate" },
      view = {
        title = "TextMate Projects",
        icon = ICON,
        placeholder = "Search projects",
        items = projects,
        empty = {
          icon = "folder",
          title = "No Recent Projects",
          subtitle = "Folders you open in TextMate appear here.",
        },
      },
    },
    {
      "TextMate: Open Front Finder Folder",
      icon = ICON,
      needs = "kit:finder",
      run = function() tm.open(K.finder.dir()) end,
    },
    {
      "TextMate: Open Finder Selection",
      icon = ICON,
      needs = "kit:finder",
      run = function()
        local s = K.finder.selection()
        if #s == 0 then zwei.fail("Nothing selected in Finder") end
        for _, p in ipairs(s) do
          tm.open(p)
        end
      end,
    },
    {
      "TextMate: New Document from Clipboard",
      icon = ICON,
      keywords = { "paste" },
      run = function()
        local text = zwei.clip.safe_text()
        if not text or text == "" then zwei.fail("Clipboard text is unavailable or protected") end
        tm.new(text)
      end,
    },
    {
      "TextMate: Open File at Line…",
      icon = ICON,
      run = function()
        local spec = zwei.ask("File and line", { placeholder = "~/src/main.lua:42", icon = ICON })
        if not spec or spec == "" then return end
        local path, line = spec:match("^(.-):(%d+)$")
        tm.file(path or spec, tonumber(line) or 1)
      end,
    },
  },
  actions = {
    {
      "New TextMate Document",
      accepts = { "text" },
      icon = "bundle:com.macromates.TextMate",
      run = function(p) tm.new(p.text) end,
    },
  },
}
