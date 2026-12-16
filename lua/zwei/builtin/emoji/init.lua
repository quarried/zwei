local ICON <const> = "symbol:face.smiling"
local SOURCE <const> = "emoji.picker"
local TONES <const> = { "Original", "Light", "Medium Light", "Medium", "Medium Dark", "Dark" }
local function picker() return require "zwei.builtin.emoji.picker" end
local function show()
  zwei.push { title = "Emoji", placeholder = "Search emoji by name or meaning", icon = ICON, source = SOURCE }
end

return {
  name = "emoji",
  title = "Emoji",
  icon = ICON,
  order = 24,
  summary = "Find emoji locally by name, meaning or flag. Type : followed by a name.",
  options = {
    { "action", "Paste", choices = { "Paste", "Copy" }, title = "Return Key", group = "General" },
    { "tone", "Original", choices = TONES, title = "Skin Tone", group = "General" },
    { "recent", 24, min = 0, max = 100, title = "Recent Emoji", group = "General" },
  },
  commands = {
    {
      "Search Emoji",
      icon = ICON,
      alias = "emoji",
      keywords = { "emoticon", "symbols", "smileys", "flags", "picker" },
      run = show,
      drill = show,
      drill_title = "Search Emoji",
      actions = {
        { "Choose Skin Tone…", icon = "symbol:hand.raised", run = function() picker().tone(TONES) end },
        { "Clear Recent Emoji…", icon = "symbol:clock.arrow.circlepath", run = function() picker().clear() end },
      },
    },
  },
  sources = {
    {
      name = SOURCE,
      prefix = ":",
      title = "Emoji",
      icon = ICON,
      frecency = false,
      items = function() return picker().items(TONES) end,
      run = function(item) return picker().use(item) end,
      preview = function(item) return picker().preview(item) end,
    },
  },
  setup = function()
    zwei.option.watch("emoji", function()
      local p = package.loaded["zwei.builtin.emoji.picker"]
      if p then p.trim() end
      zwei.refresh(SOURCE)
    end)
  end,
}
